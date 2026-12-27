"""
Multi-Tenant Database / Schema Manager.

Provides a dedicated PostgreSQL schema (`tenant_<id>`) or dedicated SQLite `.db` file
for each new School Admin starting from `microsoftsanket72@gmail.com` onward, while
keeping a lightweight central registry (`tenant_directory`, `tenant_user_index`) so
login and Firebase tokens resolve straight to the user's isolated tenant database.
"""

from __future__ import annotations

import logging
import re
from contextlib import asynccontextmanager
from contextvars import ContextVar
from pathlib import Path
from typing import Any, AsyncIterator

from sqlalchemy import event, func, inspect, select, text
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import Session

from app.core.database import Base, async_session_factory, connect_args, db_url, engine
from app.core.firebase_bridge import verify_firebase_id_token
from app.core.security import decode_access_token
from app.models.tenant import RegistryBase, TenantRegistry, TenantUserIndex
from app.models.user import User

logger = logging.getLogger(__name__)

AUTO_ISOLATION_ANCHOR_EMAIL = "microsoftsanket72@gmail.com"
current_tenant_schema: ContextVar[str | None] = ContextVar("current_tenant_schema", default=None)

_SCHEMA_RE = re.compile(r"^[a-z0-9_]{3,64}$")
_initialized_tenants: set[str] = set()
_sqlite_engines: dict[str, AsyncEngine] = {}
_sqlite_session_factories: dict[str, async_sessionmaker[AsyncSession]] = {}
_email_tenant_cache: dict[str, str] = {}
_user_tenant_cache: dict[str, str] = {}
_tenant_hooks_registered = False


def make_tenant_schema_name(school_id: str) -> str:
    clean = re.sub(r"[^a-z0-9]", "", school_id.lower())[:16]
    if not clean:
        clean = "default"
    return f"tenant_{clean}"


def _validate_schema_name(schema_name: str) -> str:
    if not _SCHEMA_RE.match(schema_name):
        raise ValueError(f"Invalid tenant schema identifier: {schema_name!r}")
    return schema_name


def _sqlite_tenant_url(schema_name: str) -> str:
    _validate_schema_name(schema_name)
    raw_db = engine.url.database
    if not raw_db or raw_db == ":memory:":
        base_dir = Path.cwd() / "tenants"
    else:
        p = Path(raw_db).resolve()
        base_dir = p.parent / f"{p.stem}_tenants"
    base_dir.mkdir(parents=True, exist_ok=True)
    db_file = (base_dir / f"{schema_name}.db").resolve()
    return f"sqlite+aiosqlite:///{db_file.as_posix()}"


def _get_sqlite_session_factory(schema_name: str) -> tuple[AsyncEngine, async_sessionmaker[AsyncSession]]:
    _validate_schema_name(schema_name)
    if schema_name not in _sqlite_session_factories:
        url = _sqlite_tenant_url(schema_name)
        eng = create_async_engine(
            url,
            echo=engine.echo,
            future=True,
            connect_args={"check_same_thread": False},
        )
        _sqlite_engines[schema_name] = eng
        _sqlite_session_factories[schema_name] = async_sessionmaker(
            eng,
            class_=AsyncSession,
            expire_on_commit=False,
        )
    return _sqlite_engines[schema_name], _sqlite_session_factories[schema_name]


def reset_tenant_caches() -> None:
    """Clear in-memory schema/lookup caches (used on table resets/tests)."""
    _initialized_tenants.clear()
    _email_tenant_cache.clear()
    _user_tenant_cache.clear()


async def dispose_tenant_engines() -> None:
    """Dispose cached per-tenant SQLite engines cleanly."""
    for eng in _sqlite_engines.values():
        await eng.dispose()
    _sqlite_engines.clear()
    _sqlite_session_factories.clear()
    reset_tenant_caches()


async def ensure_registry_tables() -> None:
    """Create central `tenant_directory` and `tenant_user_index` tables if missing."""
    async with engine.begin() as conn:
        await conn.run_sync(RegistryBase.metadata.create_all)


async def ensure_tenant_storage(schema_name: str) -> str:
    """Ensure the dedicated PostgreSQL schema or SQLite `.db` file and all app tables exist."""
    schema_name = _validate_schema_name(schema_name)
    if schema_name in _initialized_tenants:
        return f"schema:{schema_name}" if engine.dialect.name == "postgresql" else _sqlite_tenant_url(schema_name)

    if engine.dialect.name == "postgresql":
        async with engine.connect() as conn:
            admin_conn = await conn.execution_options(isolation_level="AUTOCOMMIT")
            await admin_conn.execute(text(f'CREATE SCHEMA IF NOT EXISTS "{schema_name}"'))
            has_local_enum = (
                await admin_conn.execute(
                    text(
                        "SELECT 1 FROM pg_type t "
                        "JOIN pg_namespace n ON n.oid = t.typnamespace "
                        "WHERE n.nspname = :schema AND t.typname = 'userrole'"
                    ),
                    {"schema": schema_name},
                )
            ).scalar_one_or_none()
            if has_local_enum:
                await admin_conn.execute(
                    text(f'ALTER TYPE "{schema_name}".userrole ADD VALUE IF NOT EXISTS \'BUS_COORDINATOR\'')
                )
                await admin_conn.execute(
                    text(f'ALTER TYPE "{schema_name}".userrole ADD VALUE IF NOT EXISTS \'STUDENT\'')
                )
                await admin_conn.execute(
                    text(f'ALTER TYPE "{schema_name}".userrole ADD VALUE IF NOT EXISTS \'STAFF\'')
                )
        async with engine.begin() as conn:
            await conn.execute(text(f'SET LOCAL search_path TO "{schema_name}"'))
            await conn.run_sync(Base.metadata.create_all)
            await conn.execute(text("ALTER TABLE IF EXISTS users ADD COLUMN IF NOT EXISTS session_token VARCHAR(64)"))
            await conn.execute(text("ALTER TABLE IF EXISTS students ADD COLUMN IF NOT EXISTS user_id VARCHAR(36)"))
            await conn.execute(text("ALTER TABLE IF EXISTS students ADD COLUMN IF NOT EXISTS assigned_route_id VARCHAR(36)"))
            await conn.execute(text("ALTER TABLE IF EXISTS staff ADD COLUMN IF NOT EXISTS assigned_route_id VARCHAR(36)"))
        _initialized_tenants.add(schema_name)
        return f"schema:{schema_name}"

    eng, _ = _get_sqlite_session_factory(schema_name)
    async with eng.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
        cols = (await conn.execute(text("PRAGMA table_info(students)"))).fetchall()
        if cols and not any(col[1] == "user_id" for col in cols):
            await conn.execute(text("ALTER TABLE students ADD COLUMN user_id VARCHAR(36)"))
        if cols and not any(col[1] == "assigned_route_id" for col in cols):
            await conn.execute(text("ALTER TABLE students ADD COLUMN assigned_route_id VARCHAR(36)"))
        staff_cols = (await conn.execute(text("PRAGMA table_info(staff)"))).fetchall()
        if staff_cols and not any(col[1] == "assigned_route_id" for col in staff_cols):
            await conn.execute(text("ALTER TABLE staff ADD COLUMN assigned_route_id VARCHAR(36)"))
    _initialized_tenants.add(schema_name)
    return _sqlite_tenant_url(schema_name)


def register_tenant_session_hooks() -> None:
    """Capture User inserts/updates/deletes in tenant sessions so `tenant_user_index` stays synced."""
    global _tenant_hooks_registered
    if _tenant_hooks_registered:
        return
    _tenant_hooks_registered = True

    @event.listens_for(Session, "before_flush")
    def _collect_deleted_tenant_users(session: Session, flush_context, instances) -> None:
        schema_name = session.info.get("tenant_schema")
        if not schema_name:
            return
        upserts: dict[str, dict[str, Any]] = session.info.setdefault("tenant_user_upserts", {})
        deletes: set[str] = session.info.setdefault("tenant_user_deletes", set())
        for obj in session.deleted:
            if isinstance(obj, User) and obj.id:
                deletes.add(obj.id)
                upserts.pop(obj.id, None)

    @event.listens_for(Session, "after_flush")
    def _collect_upserted_tenant_users(session: Session, flush_context) -> None:
        schema_name = session.info.get("tenant_schema")
        if not schema_name:
            return

        upserts: dict[str, dict[str, Any]] = session.info.setdefault("tenant_user_upserts", {})
        deletes: set[str] = session.info.setdefault("tenant_user_deletes", set())

        for obj in list(session.new) + list(session.dirty):
            if isinstance(obj, User) and obj.id and obj.id not in deletes:
                upserts[obj.id] = {
                    "user_id": obj.id,
                    "email": (obj.email or "").strip().lower(),
                    "school_id": obj.school_id or "",
                    "schema_name": schema_name,
                    "role": obj.role.value if hasattr(obj.role, "value") else str(obj.role),
                }


async def flush_session_tenant_index(session: AsyncSession) -> None:
    """Persist pending tenant user index changes recorded during commits on `session`."""
    upserts: dict[str, dict[str, Any]] = session.info.pop("tenant_user_upserts", {})
    deletes: set[str] = session.info.pop("tenant_user_deletes", set())
    if not upserts and not deletes:
        return

    await ensure_registry_tables()
    async with async_session_factory() as reg_db:
        for uid in deletes:
            row = await reg_db.get(TenantUserIndex, uid)
            if row is not None:
                _email_tenant_cache.pop(row.email.lower(), None)
                _user_tenant_cache.pop(uid, None)
                await reg_db.delete(row)

        for uid, data in upserts.items():
            clean_email = data["email"]
            if not clean_email:
                continue
            existing = await reg_db.get(TenantUserIndex, uid)
            if existing is not None:
                old_email = existing.email.lower()
                if old_email != clean_email:
                    _email_tenant_cache.pop(old_email, None)
                existing.email = clean_email
                existing.school_id = data["school_id"]
                existing.schema_name = data["schema_name"]
                existing.role = data["role"]
            else:
                # Ensure no stale index row holds the same email
                dup = (
                    await reg_db.execute(
                        select(TenantUserIndex).where(func.lower(TenantUserIndex.email) == clean_email)
                    )
                ).scalar_one_or_none()
                if dup is not None and dup.user_id != uid:
                    await reg_db.delete(dup)
                    await reg_db.flush()
                reg_db.add(
                    TenantUserIndex(
                        user_id=uid,
                        email=clean_email,
                        school_id=data["school_id"],
                        schema_name=data["schema_name"],
                        role=data["role"],
                    )
                )
            _email_tenant_cache[clean_email] = data["schema_name"]
            _user_tenant_cache[uid] = data["schema_name"]

        await reg_db.commit()


@asynccontextmanager
async def open_tenant_session(schema_name: str | None) -> AsyncIterator[AsyncSession]:
    """Open an `AsyncSession` scoped to `schema_name` (or central/default DB when `None`)."""
    ctx_token = current_tenant_schema.set(schema_name)
    try:
        if not schema_name:
            async with async_session_factory() as session:
                session.info["tenant_schema"] = None
                yield session
                await flush_session_tenant_index(session)
            return

        schema_name = _validate_schema_name(schema_name)
        await ensure_tenant_storage(schema_name)

        if engine.dialect.name == "postgresql":
            # Qualify every query with the tenant schema directly so pooled asyncpg
            # connections never rely on mutable search_path or trigger InvalidCachedStatementError.
            tenant_engine = engine.execution_options(schema_translate_map={None: schema_name})
            async with async_session_factory(bind=tenant_engine) as session:
                session.info["tenant_schema"] = schema_name
                yield session
                await flush_session_tenant_index(session)
            return

        _, factory = _get_sqlite_session_factory(schema_name)
        async with factory() as session:
            session.info["tenant_schema"] = schema_name
            yield session
            await flush_session_tenant_index(session)
    finally:
        current_tenant_schema.reset(ctx_token)


async def resolve_tenant_for_email(email: str) -> str | None:
    clean = (email or "").strip().lower()
    if not clean:
        return None
    cached = _email_tenant_cache.get(clean)
    if cached:
        return cached
    await ensure_registry_tables()
    async with async_session_factory() as reg_db:
        row = (
            await reg_db.execute(
                select(TenantUserIndex.schema_name).where(func.lower(TenantUserIndex.email) == clean)
            )
        ).scalar_one_or_none()
        if row:
            _email_tenant_cache[clean] = row
        return row


async def resolve_tenant_for_user_id(user_id: str) -> str | None:
    uid = (user_id or "").strip()
    if not uid:
        return None
    cached = _user_tenant_cache.get(uid)
    if cached:
        return cached
    await ensure_registry_tables()
    async with async_session_factory() as reg_db:
        row = (
            await reg_db.execute(
                select(TenantUserIndex.schema_name).where(TenantUserIndex.user_id == uid)
            )
        ).scalar_one_or_none()
        if row:
            _user_tenant_cache[uid] = row
        return row


async def resolve_tenant_from_token(token: str | None) -> str | None:
    raw = (token or "").strip()
    if not raw:
        return None
    payload = decode_access_token(raw)
    if payload is not None:
        tenant = payload.get("tenant")
        if isinstance(tenant, str) and tenant.strip() and _SCHEMA_RE.match(tenant.strip()):
            return tenant.strip()
        sub = payload.get("sub")
        if isinstance(sub, str) and sub.strip():
            return await resolve_tenant_for_user_id(sub.strip())
        return None

    uid = await verify_firebase_id_token(raw)
    if uid:
        return await resolve_tenant_for_user_id(uid)
    return None


async def check_email_exists_globally(email: str) -> bool:
    clean = (email or "").strip().lower()
    if not clean:
        return False
    if await resolve_tenant_for_email(clean):
        return True
    async with async_session_factory() as reg_db:
        legacy_user = (
            await reg_db.execute(select(User.id).where(func.lower(User.email) == clean))
        ).scalar_one_or_none()
        return legacy_user is not None


async def provision_tenant_for_school(
    *,
    school_id: str,
    school_name: str,
    admin_email: str,
    schema_name: str | None = None,
) -> str:
    """Create isolated DB/schema for a new school admin and register it in `tenant_directory`."""
    schema = schema_name or make_tenant_schema_name(school_id)
    db_location = await ensure_tenant_storage(schema)
    await ensure_registry_tables()
    async with async_session_factory() as reg_db:
        existing = await reg_db.get(TenantRegistry, school_id)
        if existing is None:
            reg_db.add(
                TenantRegistry(
                    school_id=school_id,
                    school_name=school_name,
                    admin_email=admin_email.strip().lower(),
                    schema_name=schema,
                    db_location=db_location,
                )
            )
            await reg_db.commit()
    return schema


async def list_registered_tenants() -> list[TenantRegistry]:
    await ensure_registry_tables()
    async with async_session_factory() as reg_db:
        return list((await reg_db.execute(select(TenantRegistry))).scalars().all())


async def get_tenant_by_school_id(school_id: str) -> TenantRegistry | None:
    if not school_id:
        return None
    await ensure_registry_tables()
    async with async_session_factory() as reg_db:
        return await reg_db.get(TenantRegistry, school_id)


async def migrate_anchor_admin_to_tenant(
    anchor_email: str = AUTO_ISOLATION_ANCHOR_EMAIL,
) -> str | None:
    """
    Idempotently move `microsoftsanket72@gmail.com`'s school (and all of its users,
    buses, routes, stops, drivers, students, staff, trips, etc.) out of the legacy
    shared DB into its own dedicated tenant schema/DB if it hasn't been moved yet.
    """
    clean_anchor = anchor_email.strip().lower()
    if not clean_anchor:
        return None

    await ensure_registry_tables()
    already = await resolve_tenant_for_email(clean_anchor)
    if already:
        await ensure_tenant_storage(already)
        return already

    async with async_session_factory() as src_db:
        anchor_user = (
            await src_db.execute(
                select(User).where(func.lower(User.email) == clean_anchor)
            )
        ).scalar_one_or_none()
        if anchor_user is None or not anchor_user.school_id:
            return None

        school_id = anchor_user.school_id
        from app.models import (
            Bus,
            BusStop,
            CoordinatorAssignment,
            DeviceToken,
            Driver,
            Notification,
            Parent,
            PasswordResetToken,
            Route,
            RouteProgress,
            RouteReview,
            RouteStop,
            School,
            Staff,
            Student,
            Trip,
            TripLocation,
        )

        school = await src_db.get(School, school_id)
        if school is None:
            return None

        schema_name = make_tenant_schema_name(school_id)
        db_location = await ensure_tenant_storage(schema_name)

        def _row_dict(obj: Any, cols: list[str]) -> dict[str, Any]:
            return {c: getattr(obj, c) for c in cols}

        def _table_cols(model: Any) -> list[str]:
            return [c.key for c in inspect(model).mapper.column_attrs]

        school_users = (
            await src_db.execute(select(User).where(User.school_id == school_id))
        ).scalars().all()
        user_ids = [u.id for u in school_users]

        school_routes = (
            await src_db.execute(select(Route).where(Route.school_id == school_id))
        ).scalars().all()
        route_ids = [r.id for r in school_routes]

        school_stops = (
            await src_db.execute(select(BusStop).where(BusStop.school_id == school_id))
        ).scalars().all()

        route_stops = (
            await src_db.execute(select(RouteStop).where(RouteStop.route_id.in_(route_ids)))
        ).scalars().all() if route_ids else []

        school_buses = (
            await src_db.execute(select(Bus).where(Bus.school_id == school_id))
        ).scalars().all()
        bus_ids = [b.id for b in school_buses]

        drivers = (
            await src_db.execute(select(Driver).where(Driver.user_id.in_(user_ids)))
        ).scalars().all() if user_ids else []

        parents = (
            await src_db.execute(select(Parent).where(Parent.user_id.in_(user_ids)))
        ).scalars().all() if user_ids else []

        staff_rows = (
            await src_db.execute(select(Staff).where(Staff.school_id == school_id))
        ).scalars().all()

        student_rows = (
            await src_db.execute(select(Student).where(Student.school_id == school_id))
        ).scalars().all()

        coord_assigns = (
            await src_db.execute(
                select(CoordinatorAssignment).where(CoordinatorAssignment.user_id.in_(user_ids))
            )
        ).scalars().all() if user_ids else []

        reviews = (
            await src_db.execute(
                select(RouteReview).where(
                    (RouteReview.reviewed_by.in_(user_ids))
                    | (RouteReview.route_id.in_(route_ids))
                )
            )
        ).scalars().all() if (user_ids or route_ids) else []

        trips = (
            await src_db.execute(
                select(Trip).where(
                    (Trip.bus_id.in_(bus_ids)) | (Trip.route_id.in_(route_ids))
                )
            )
        ).scalars().all() if (bus_ids or route_ids) else []
        trip_ids = [t.id for t in trips]

        route_progress = (
            await src_db.execute(select(RouteProgress).where(RouteProgress.trip_id.in_(trip_ids)))
        ).scalars().all() if trip_ids else []

        trip_locations = (
            await src_db.execute(select(TripLocation).where(TripLocation.trip_id.in_(trip_ids)))
        ).scalars().all() if trip_ids else []

        notifications = (
            await src_db.execute(select(Notification).where(Notification.school_id == school_id))
        ).scalars().all()

        reset_tokens = (
            await src_db.execute(
                select(PasswordResetToken).where(PasswordResetToken.user_id.in_(user_ids))
            )
        ).scalars().all() if user_ids else []

        device_tokens = (
            await src_db.execute(select(DeviceToken).where(DeviceToken.user_id.in_(user_ids)))
        ).scalars().all() if user_ids else []

        groups: list[tuple[Any, list[Any]]] = [
            (School, [school]),
            (User, school_users),
            (Route, school_routes),
            (BusStop, school_stops),
            (RouteStop, route_stops),
            (Bus, school_buses),
            (Driver, drivers),
            (Parent, parents),
            (Staff, staff_rows),
            (Student, student_rows),
            (CoordinatorAssignment, coord_assigns),
            (RouteReview, reviews),
            (Trip, trips),
            (RouteProgress, route_progress),
            (TripLocation, trip_locations),
            (Notification, notifications),
            (PasswordResetToken, reset_tokens),
            (DeviceToken, device_tokens),
        ]

        user_id_set = set(user_ids)
        route_id_set = set(route_ids)
        stop_id_set = {s.id for s in school_stops}
        bus_id_set = set(bus_ids)
        driver_id_set = {d.id for d in drivers}
        parent_id_set = {p.id for p in parents}
        valid_trip_id_set: set[str] = set()

        def _sanitize_tenant_row(model: Any, data: dict[str, Any]) -> bool:
            if model in (Route, BusStop):
                if data.get("created_by") not in user_id_set:
                    data["created_by"] = None
            elif model is RouteStop:
                if data.get("route_id") not in route_id_set or data.get("stop_id") not in stop_id_set:
                    return False
            elif model is Bus:
                if data.get("assigned_route_id") not in route_id_set:
                    data["assigned_route_id"] = None
            elif model is Driver:
                if data.get("user_id") not in user_id_set:
                    return False
                if data.get("assigned_bus_id") not in bus_id_set:
                    data["assigned_bus_id"] = None
            elif model is Parent:
                if data.get("user_id") not in user_id_set:
                    return False
            elif model is Staff:
                if data.get("user_id") not in user_id_set:
                    return False
                if data.get("pickup_stop_id") not in stop_id_set:
                    data["pickup_stop_id"] = None
                if data.get("assigned_bus_id") not in bus_id_set:
                    data["assigned_bus_id"] = None
                if data.get("assigned_route_id") not in route_id_set:
                    data["assigned_route_id"] = None
            elif model is Student:
                if data.get("user_id") not in user_id_set:
                    data["user_id"] = None
                if data.get("parent_id") not in parent_id_set:
                    data["parent_id"] = None
                if data.get("pickup_stop_id") not in stop_id_set:
                    data["pickup_stop_id"] = None
                if data.get("drop_stop_id") not in stop_id_set:
                    data["drop_stop_id"] = None
                if data.get("assigned_bus_id") not in bus_id_set:
                    data["assigned_bus_id"] = None
                if data.get("assigned_route_id") not in route_id_set:
                    data["assigned_route_id"] = None
            elif model is CoordinatorAssignment:
                if data.get("user_id") not in user_id_set:
                    return False
                if data.get("bus_id") not in bus_id_set:
                    data["bus_id"] = None
            elif model is RouteReview:
                if data.get("route_id") not in route_id_set:
                    data["route_id"] = None
                if data.get("reviewed_by") not in user_id_set:
                    data["reviewed_by"] = None
                if data.get("route_id") is None and data.get("reviewed_by") is None:
                    return False
            elif model is Trip:
                if data.get("bus_id") not in bus_id_set or data.get("driver_id") not in driver_id_set:
                    return False
                if data.get("route_id") not in route_id_set:
                    data["route_id"] = None
                valid_trip_id_set.add(data["id"])
            elif model is RouteProgress:
                if data.get("trip_id") not in valid_trip_id_set or data.get("route_id") not in route_id_set:
                    return False
            elif model is TripLocation:
                if data.get("trip_id") not in valid_trip_id_set:
                    return False
            elif model is Notification:
                if data.get("user_id") not in user_id_set:
                    return False
                if data.get("trip_id") not in valid_trip_id_set:
                    data["trip_id"] = None
            elif model in (PasswordResetToken, DeviceToken):
                if data.get("user_id") not in user_id_set:
                    return False
            return True

        # Copy all rows into the dedicated tenant DB/schema in topological FK order
        async with open_tenant_session(schema_name) as dst_db:
            already_copied = await dst_db.get(School, school_id)
            if already_copied is None:
                for model, rows in groups:
                    if not rows:
                        continue
                    cols = _table_cols(model)
                    added = False
                    for row in rows:
                        data = _row_dict(row, cols)
                        if not _sanitize_tenant_row(model, data):
                            continue
                        dst_db.add(model(**data))
                        added = True
                    if added:
                        # Flush parent tables before adding child rows so PostgreSQL
                        # preserves topological FK order across unlinked ORM models.
                        await dst_db.flush()
                await dst_db.commit()

        # Register directory & user index in central DB before cleaning old shared rows
        existing_reg = await src_db.get(TenantRegistry, school_id)
        if existing_reg is None:
            src_db.add(
                TenantRegistry(
                    school_id=school_id,
                    school_name=school.name,
                    admin_email=clean_anchor,
                    schema_name=schema_name,
                    db_location=db_location,
                )
            )
        for u in school_users:
            clean_u_email = (u.email or "").strip().lower()
            idx_row = await src_db.get(TenantUserIndex, u.id)
            if idx_row is None:
                src_db.add(
                    TenantUserIndex(
                        user_id=u.id,
                        email=clean_u_email,
                        school_id=school_id,
                        schema_name=schema_name,
                        role=u.role.value if hasattr(u.role, "value") else str(u.role),
                    )
                )
            _email_tenant_cache[clean_u_email] = schema_name
            _user_tenant_cache[u.id] = schema_name

        # Remove migrated school rows from the old shared DB in strict reverse FK order
        for _, rows in reversed(groups):
            if not rows:
                continue
            for row in rows:
                await src_db.delete(row)
            await src_db.flush()

        await src_db.commit()
        logger.info(
            "Migrated admin %s (school=%s) and %d users to isolated tenant DB %s",
            clean_anchor,
            school_id,
            len(school_users),
            schema_name,
        )
        return schema_name
