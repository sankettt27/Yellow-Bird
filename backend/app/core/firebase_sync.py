"""
Firebase Mirror & Sync Service
==============================
Keeps Firebase Auth + Cloud Firestore synchronized with the Admin-managed PostgreSQL
database so the Mobile APK runs 100% directly on Firebase (Spark Free plan) without
calling Render/FastAPI at runtime, while the Admin Web/Desktop Portal continues using
PostgreSQL as before.
"""

import asyncio
import base64
import json
import logging
import time
from typing import Any

from sqlalchemy import event, inspect, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Session, selectinload

from app.core.database import async_session_factory
from app.core.firebase_bridge import (
    firebase_auth_batch_upsert,
    firebase_auth_delete_user,
    firestore_commit_writes,
    firestore_list_collection,
    firestore_merge_fields,
    firestore_query_active_route_trips,
    firestore_upsert_document,
    is_firebase_configured,
    sync_live_bus_to_firebase,
)
from app.models import (
    Bus,
    BusStop,
    CoordinatorAssignment,
    Driver,
    Parent,
    Route,
    RouteStop,
    School,
    Staff,
    Student,
    Trip,
    TripStatus,
    User,
    UserRole,
)

logger = logging.getLogger(__name__)

_sync_task: asyncio.Task | None = None
_sync_requested = False


def _iso(dt: Any) -> str | None:
    if dt is None:
        return None
    return dt.isoformat() if hasattr(dt, "isoformat") else str(dt)


def _user_to_auth_record(u: User) -> dict[str, Any] | None:
    clean_email = (u.email or "").strip()
    if (
        not clean_email
        or not u.password_hash
        or " " in clean_email
        or "@" not in clean_email
        or "." not in clean_email.split("@", 1)[1]
    ):
        return None
    pw_b64 = base64.b64encode(u.password_hash.encode("utf-8")).decode("ascii")
    claims = {"role": u.role.value, "school_id": u.school_id}
    rec: dict[str, Any] = {
        "localId": u.id,
        "email": clean_email,
        "emailVerified": True,
        "displayName": u.full_name,
        "disabled": not bool(u.is_active),
        "passwordHash": pw_b64,
        "customAttributes": json.dumps(claims),
    }
    return rec


def _build_rider_view_doc(
    u: User,
    profile: Student | Staff | None,
    bus_by_id: dict[str, Bus],
    now_ms: int,
) -> dict[str, Any]:
    bus = bus_by_id.get(profile.assigned_bus_id) if profile and profile.assigned_bus_id else None
    explicit_route = getattr(profile, "assigned_route", None) if profile else None
    route = explicit_route or (bus.assigned_route if bus else None)
    stop = profile.pickup_stop if profile else None

    doc: dict[str, Any] = {
        "user_id": u.id,
        "role": u.role.value,
        "full_name": u.full_name,
        "school_id": u.school_id,
        "is_active": bool(u.is_active),
        "updated_at_ms": now_ms,
    }
    if profile is not None:
        class_name = getattr(profile, "class_name", None)
        if class_name:
            doc["class_name"] = class_name
        if bus is not None:
            doc["assigned_bus_id"] = bus.id
            doc["assigned_bus_number"] = bus.bus_number
        elif profile.assigned_bus_id:
            doc["assigned_bus_id"] = profile.assigned_bus_id
        if route is not None:
            doc["assigned_route_id"] = route.id
            doc["assigned_route_name"] = route.name
        elif getattr(profile, "assigned_route_id", None):
            doc["assigned_route_id"] = profile.assigned_route_id
        if stop is not None:
            doc["pickup_stop_id"] = stop.id
            doc["pickup_stop_name"] = stop.name
        elif profile.pickup_stop_id:
            doc["pickup_stop_id"] = profile.pickup_stop_id
    return doc


async def sync_all_to_firebase(
    db: AsyncSession,
    include_auth: bool = True,
    tenant_scoped: bool = False,
) -> dict[str, int]:
    """
    Full snapshot mirror from PostgreSQL -> Firebase Auth + Cloud Firestore.
    Safe and idempotent; intended to run at startup and after Admin mutations.
    """
    if not is_firebase_configured():
        return {"skipped": 1}

    now_ms = int(time.time() * 1000)

    schools = (await db.execute(select(School))).scalars().all()
    users = (await db.execute(select(User))).scalars().all()
    routes = (
        await db.execute(
            select(Route).options(
                selectinload(Route.route_stops).selectinload(RouteStop.stop)
            )
        )
    ).scalars().all()
    buses = (
        await db.execute(
            select(Bus).options(
                selectinload(Bus.assigned_route)
                .selectinload(Route.route_stops)
                .selectinload(RouteStop.stop)
            )
        )
    ).scalars().all()
    drivers = (
        await db.execute(select(Driver).options(selectinload(Driver.user)))
    ).scalars().all()
    parents = (
        await db.execute(select(Parent).options(selectinload(Parent.user)))
    ).scalars().all()
    students = (
        await db.execute(
            select(Student).options(
                selectinload(Student.pickup_stop),
                selectinload(Student.drop_stop),
                selectinload(Student.assigned_route),
                selectinload(Student.school),
            )
        )
    ).scalars().all()
    staff_members = (
        await db.execute(
            select(Staff).options(
                selectinload(Staff.pickup_stop),
                selectinload(Staff.assigned_route),
            )
        )
    ).scalars().all()
    completed_trips = (
        await db.execute(
            select(Trip)
            .where(Trip.status == TripStatus.COMPLETED)
            .order_by(Trip.ended_at.desc().nullslast(), Trip.created_at.desc())
        )
    ).scalars().all()

    bus_by_id = {b.id: b for b in buses}
    driver_by_bus_id = {d.assigned_bus_id: d for d in drivers if d.assigned_bus_id}
    parent_by_id = {p.id: p for p in parents}
    last_trip_by_bus: dict[str, Trip] = {}
    for t in completed_trips:
        if t.bus_id not in last_trip_by_bus:
            last_trip_by_bus[t.bus_id] = t

    students_by_bus: dict[str, list[Student]] = {}
    students_by_parent: dict[str, list[Student]] = {}
    student_by_user_id: dict[str, Student] = {}
    for st in students:
        if st.assigned_bus_id:
            students_by_bus.setdefault(st.assigned_bus_id, []).append(st)
        if st.parent_id:
            students_by_parent.setdefault(st.parent_id, []).append(st)
        if st.user_id:
            student_by_user_id[st.user_id] = st
    staff_by_user_id: dict[str, Staff] = {sf.user_id: sf for sf in staff_members if sf.user_id}

    # 1. Sync Firebase Auth users (with bcrypt password hashes)
    auth_records: list[dict[str, Any]] = []
    if include_auth:
        auth_records = [r for u in users if (r := _user_to_auth_record(u)) is not None]
        await firebase_auth_batch_upsert(auth_records)

    # 2. Build Firestore documents batch
    upserts: list[tuple[str, str, dict[str, Any]]] = []

    for s in schools:
        upserts.append((
            "schools",
            s.id,
            {
                "id": s.id,
                "name": s.name,
                "address": s.address,
                "city": s.city,
                "state": s.state,
                "country": s.country,
                "phone": s.phone,
                "email": s.email,
                "logo_url": s.logo_url,
                "latitude": s.latitude,
                "longitude": s.longitude,
                "is_active": bool(s.is_active),
                "updated_at_ms": now_ms,
            },
        ))

    for u in users:
        upserts.append((
            "users",
            u.id,
            {
                "id": u.id,
                "school_id": u.school_id,
                "email": u.email,
                "full_name": u.full_name,
                "phone": u.phone,
                "avatar_url": u.avatar_url,
                "role": u.role.value,
                "is_active": bool(u.is_active),
                "updated_at_ms": now_ms,
            },
        ))

    # Both operators share the portal; only Driver rows identify daily drivers.
    from app.models.enums import BusStatus as _BusStatus

    active_buses_by_school: dict[str, list[dict[str, Any]]] = {}
    for b in sorted(buses, key=lambda item: item.bus_number or ""):
        if b.status in (_BusStatus.ACTIVE, _BusStatus.ON_TRIP):
            active_buses_by_school.setdefault(b.school_id, []).append({
                "id": b.id,
                "school_id": b.school_id,
                "bus_number": b.bus_number,
                "registration_number": b.registration_number,
                "model": b.model,
                "capacity": b.capacity,
                "assigned_route_id": b.assigned_route_id,
                "route_name": b.assigned_route.name if b.assigned_route else None,
                "status": b.status.value,
            })

    active_routes_by_school: dict[str, list[dict[str, Any]]] = {}
    for r in routes:
        if not r.is_active:
            continue
        r_stops = [
            {
                "stop_id": rs.stop.id,
                "name": rs.stop.name,
                "latitude": rs.stop.latitude,
                "longitude": rs.stop.longitude,
                "sequence_order": rs.sequence_order,
                "landmark": rs.stop.landmark,
            }
            for rs in sorted(r.route_stops or [], key=lambda x: x.sequence_order)
            if rs.stop
        ]
        active_routes_by_school.setdefault(r.school_id, []).append({
            "id": r.id,
            "name": r.name,
            "version": r.version or 1,
            "is_active": True,
            "stops": r_stops,
        })

    assignments = (await db.execute(select(CoordinatorAssignment))).scalars().all()
    users_by_id = {u.id: u for u in users}
    operators = [(d.user, d.assigned_bus_id, d) for d in drivers if d.user]
    operators.extend(
        (users_by_id[a.user_id], a.bus_id, None)
        for a in assignments
        if a.user_id in users_by_id
    )
    for operator, bus_id, d in operators:
        bus = bus_by_id.get(bus_id)
        if bus and bus.school_id != operator.school_id:
            bus = None
        route = bus.assigned_route if bus else None
        route_stops_list: list[dict[str, Any]] = []
        if route and route.route_stops:
            for rs in sorted(route.route_stops, key=lambda x: x.sequence_order):
                if rs.stop:
                    route_stops_list.append({
                        "stop_id": rs.stop.id,
                        "name": rs.stop.name,
                        "latitude": rs.stop.latitude,
                        "longitude": rs.stop.longitude,
                        "sequence_order": rs.sequence_order,
                    })

        bus_students = students_by_bus.get(bus.id, []) if bus else []
        conn_students: list[dict[str, Any]] = []
        parent_user_ids: set[str] = set()
        for st in bus_students:
            p = parent_by_id.get(st.parent_id) if st.parent_id else None
            p_user = p.user if p else None
            if p_user:
                parent_user_ids.add(p_user.id)
            conn_students.append({
                "student_id": st.id,
                "student_name": st.full_name,
                "class_name": st.class_name,
                "section": st.section,
                "roll_number": st.roll_number,
                "pickup_stop_name": st.pickup_stop.name if st.pickup_stop else None,
                "drop_stop_name": st.drop_stop.name if st.drop_stop else None,
                "parent_user_id": p_user.id if p_user else None,
                "parent_name": p_user.full_name if p_user else None,
                "parent_phone": p_user.phone if p_user else None,
                "parent_email": p_user.email if p_user else None,
            })

        driver_view = {
            "driver": {
                "id": d.id if d else operator.id,
                "user_id": operator.id,
                "license_number": d.license_number if d else None,
                "license_expiry": _iso(d.license_expiry) if d else None,
                "assigned_bus_id": bus.id if bus else None,
                "status": d.status.value if d else "available",
                "emergency_contact": d.emergency_contact if d else None,
                "user_name": operator.full_name,
                "user_phone": operator.phone,
                "bus_number": bus.bus_number if bus else None,
            },
            "bus": (
                {
                    "id": bus.id,
                    "school_id": bus.school_id,
                    "bus_number": bus.bus_number,
                    "registration_number": bus.registration_number,
                    "model": bus.model,
                    "capacity": bus.capacity,
                    "assigned_route_id": bus.assigned_route_id,
                    "status": bus.status.value,
                }
                if bus
                else None
            ),
            "route": (
                {
                    "id": route.id,
                    "name": route.name,
                    "version": route.version or 1,
                    "is_active": bool(route.is_active),
                    "stops": route_stops_list,
                }
                if route
                else None
            ),
            "connections": {
                "driver_name": operator.full_name,
                "bus_number": bus.bus_number if bus else None,
                "route_name": route.name if route else None,
                "students": conn_students,
            },
            "authorized_buses": active_buses_by_school.get(operator.school_id or "", []),
            "authorized_routes": active_routes_by_school.get(operator.school_id or "", []),
            "parent_user_ids": sorted(parent_user_ids),
            "updated_at_ms": now_ms,
        }
        driver_view["is_active"] = bool(operator.is_active)
        upserts.append(("driver_views" if d else "coordinator_views", operator.id, driver_view))

    # Materialized Parent views
    for p in parents:
        if not p.user:
            continue
        p_children = students_by_parent.get(p.id, [])
        children_payload: list[dict[str, Any]] = []
        for ch in p_children:
            bus = bus_by_id.get(ch.assigned_bus_id) if ch.assigned_bus_id else None
            drv = driver_by_bus_id.get(bus.id) if bus else None
            drv_user = drv.user if drv else None
            route = bus.assigned_route if bus else None
            last_trip = last_trip_by_bus.get(bus.id) if bus else None
            children_payload.append({
                "student_id": ch.id,
                "student_name": ch.full_name,
                "class_name": ch.class_name,
                "section": ch.section,
                "roll_number": ch.roll_number,
                "bus_id": bus.id if bus else None,
                "bus_number": bus.bus_number if bus else None,
                "bus_registration": bus.registration_number if bus else None,
                "bus_status": bus.status.value if bus else None,
                "driver_name": drv_user.full_name if drv_user else None,
                "driver_phone": drv_user.phone if drv_user else None,
                "driver_id": drv.id if drv else None,
                "route_name": route.name if route else None,
                "route_id": route.id if route else None,
                "pickup_stop_name": ch.pickup_stop.name if ch.pickup_stop else None,
                "pickup_stop_lat": ch.pickup_stop.latitude if ch.pickup_stop else None,
                "pickup_stop_lng": ch.pickup_stop.longitude if ch.pickup_stop else None,
                "drop_stop_name": ch.drop_stop.name if ch.drop_stop else None,
                "drop_stop_lat": ch.drop_stop.latitude if ch.drop_stop else None,
                "drop_stop_lng": ch.drop_stop.longitude if ch.drop_stop else None,
                "bus_latitude": bus.current_latitude if bus else None,
                "bus_longitude": bus.current_longitude if bus else None,
                "school_lat": ch.school.latitude if ch.school else None,
                "school_lng": ch.school.longitude if ch.school else None,
                "last_trip_started_at": _iso(last_trip.started_at) if last_trip else None,
                "last_trip_ended_at": _iso(last_trip.ended_at) if last_trip else None,
            })

        upserts.append((
            "parent_views",
            p.user_id,
            {
                "parent_id": p.id,
                "parent_user_id": p.user_id,
                "parent_name": p.user.full_name,
                "children": children_payload,
                "updated_at_ms": now_ms,
            },
        ))

    # Materialized Student & Staff rider views (preserving parent_views compatibility)
    parent_user_ids_seen = {p.user_id for p in parents if p.user}
    for u in users:
        if u.role in (UserRole.STUDENT, UserRole.STAFF):
            profile = student_by_user_id.get(u.id) if u.role == UserRole.STUDENT else staff_by_user_id.get(u.id)
            rider_doc = _build_rider_view_doc(u, profile, bus_by_id, now_ms)
            upserts.append(("rider_views", u.id, rider_doc))
            if u.id not in parent_user_ids_seen:
                upserts.append((
                    "parent_views",
                    u.id,
                    {
                        "parent_id": u.id,
                        "parent_user_id": u.id,
                        "parent_name": u.full_name,
                        "children": [],
                        "updated_at_ms": now_ms,
                    },
                ))

    # Materialized routes/{route_id} and buses/{bus_id} for instant Student, Staff, and Operator reads
    for route in routes:
        ordered_stops: list[dict[str, Any]] = []
        for rs in sorted(route.route_stops or [], key=lambda x: x.sequence_order):
            if rs.stop:
                ordered_stops.append({
                    "stop_id": rs.stop.id,
                    "name": rs.stop.name,
                    "latitude": rs.stop.latitude,
                    "longitude": rs.stop.longitude,
                    "sequence_order": rs.sequence_order,
                    "landmark": rs.stop.landmark,
                })
        upserts.append((
            "routes",
            route.id,
            {
                "id": route.id,
                "school_id": route.school_id,
                "name": route.name,
                "description": route.description,
                "status": route.status.value if hasattr(route.status, "value") else str(route.status),
                "is_active": bool(route.is_active),
                "version": route.version or 1,
                "route_geometry": route.route_geometry,
                "estimated_duration_mins": route.estimated_duration_mins,
                "estimated_distance_km": route.estimated_distance_km,
                "stops": ordered_stops,
                "updated_at_ms": now_ms,
            },
        ))

    for bus in buses:
        route = bus.assigned_route
        drv = driver_by_bus_id.get(bus.id)
        drv_user = drv.user if drv else None
        bus_stops: list[dict[str, Any]] = []
        if route and route.route_stops:
            for rs in sorted(route.route_stops, key=lambda x: x.sequence_order):
                if rs.stop:
                    bus_stops.append({
                        "stop_id": rs.stop.id,
                        "name": rs.stop.name,
                        "latitude": rs.stop.latitude,
                        "longitude": rs.stop.longitude,
                        "sequence_order": rs.sequence_order,
                        "landmark": rs.stop.landmark,
                    })
        upserts.append((
            "buses",
            bus.id,
            {
                "id": bus.id,
                "school_id": bus.school_id,
                "bus_number": bus.bus_number,
                "registration_number": bus.registration_number,
                "model": bus.model,
                "capacity": bus.capacity,
                "assigned_route_id": bus.assigned_route_id,
                "assigned_route_name": route.name if route else None,
                "route_version": route.version if route else 1,
                "driver_name": drv_user.full_name if drv_user else None,
                "status": bus.status.value,
                "stops": bus_stops,
                "updated_at_ms": now_ms,
            },
        ))

    deletes: list[tuple[str, str]] = []
    live_route_ids = {r.id for r in routes}
    live_bus_ids = {b.id for b in buses}
    scoped_school_ids = {s.id for s in schools} | {u.school_id for u in users if u.school_id}
    try:
        for fs_col, live_ids in (("routes", live_route_ids), ("buses", live_bus_ids)):
            for doc in await firestore_list_collection(fs_col):
                did = str(doc.get("_doc_id") or doc.get("id") or "")
                doc_school = str(doc.get("school_id") or "")
                if tenant_scoped and scoped_school_ids and doc_school not in scoped_school_ids:
                    continue
                if did and did not in live_ids:
                    deletes.append((fs_col, did))
    except Exception:
        pass

    await firestore_commit_writes(upserts=upserts, deletes=deletes)
    return {
        "auth_users": len(auth_records),
        "firestore_docs": len(upserts),
    }


async def sync_single_user_to_firebase(db: AsyncSession, user: User) -> dict[str, bool]:
    """
    Immediately mirror a single user's Auth account, school doc, Firestore `users/{uid}` profile,
    and role view doc so newly created or logging-in users never fail with 'Profile not synced yet'.
    """
    if not is_firebase_configured() or not user:
        return {"skipped": True}

    now_ms = int(time.time() * 1000)

    # 1. Firebase Auth upsert
    rec = _user_to_auth_record(user)
    auth_ok = await firebase_auth_batch_upsert([rec]) if rec else False

    # 2. School document (if scoped to a school)
    if user.school_id:
        school = await db.get(School, user.school_id)
        if school:
            await firestore_upsert_document(
                "schools",
                school.id,
                {
                    "id": school.id,
                    "name": school.name,
                    "address": school.address,
                    "city": school.city,
                    "state": school.state,
                    "country": school.country,
                    "phone": school.phone,
                    "email": school.email,
                    "logo_url": school.logo_url,
                    "latitude": school.latitude,
                    "longitude": school.longitude,
                    "is_active": bool(school.is_active),
                    "updated_at_ms": now_ms,
                },
            )

    # 3. Core Firestore `users/{uid}` profile (required by mobile signIn)
    user_ok = await firestore_upsert_document(
        "users",
        user.id,
        {
            "id": user.id,
            "school_id": user.school_id,
            "email": user.email,
            "full_name": user.full_name,
            "phone": user.phone,
            "avatar_url": user.avatar_url,
            "role": user.role.value,
            "is_active": bool(user.is_active),
            "updated_at_ms": now_ms,
        },
    )

    # 4. Minimal/hydrated role-specific workspace view
    if user.role in (UserRole.DRIVER, UserRole.BUS_COORDINATOR):
        drv = (
            await db.execute(select(Driver).where(Driver.user_id == user.id))
        ).scalar_one_or_none()
        assign = (
            await db.execute(
                select(CoordinatorAssignment).where(CoordinatorAssignment.user_id == user.id)
            )
        ).scalar_one_or_none()
        assigned_bus_id = drv.assigned_bus_id if drv else (assign.bus_id if assign else None)
        bus = (
            await db.execute(
                select(Bus)
                .options(
                    selectinload(Bus.assigned_route)
                    .selectinload(Route.route_stops)
                    .selectinload(RouteStop.stop)
                )
                .where(Bus.id == assigned_bus_id)
            )
        ).scalar_one_or_none() if assigned_bus_id else None
        if bus and bus.school_id != user.school_id:
            bus = None
        route = bus.assigned_route if bus else None
        route_stops_list = _serialize_route_stops_payload(route)

        from app.models.enums import BusStatus as _BusStatus
        school_buses = (
            await db.execute(
                select(Bus)
                .options(selectinload(Bus.assigned_route))
                .where(
                    Bus.school_id == user.school_id,
                    Bus.status.in_([_BusStatus.ACTIVE, _BusStatus.ON_TRIP]),
                )
            )
        ).scalars().all() if user.school_id else []
        school_routes = (
            await db.execute(
                select(Route)
                .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
                .where(Route.school_id == user.school_id, Route.is_active == True)
            )
        ).scalars().all() if user.school_id else []

        authorized_buses = [
            {
                "id": b.id,
                "school_id": b.school_id,
                "bus_number": b.bus_number,
                "registration_number": b.registration_number,
                "model": b.model,
                "capacity": b.capacity,
                "assigned_route_id": b.assigned_route_id,
                "route_name": b.assigned_route.name if b.assigned_route else None,
                "status": b.status.value,
            }
            for b in sorted(school_buses, key=lambda item: item.bus_number or "")
        ]
        authorized_routes = [
            {
                "id": r.id,
                "name": r.name,
                "version": r.version or 1,
                "is_active": True,
                "route_geometry": r.route_geometry,
                "stops": _serialize_route_stops_payload(r),
            }
            for r in school_routes
        ]

        view_col = "driver_views" if drv else "coordinator_views"
        await firestore_upsert_document(
            view_col,
            user.id,
            {
                "driver": {
                    "id": drv.id if drv else user.id,
                    "user_id": user.id,
                    "license_number": drv.license_number if drv else None,
                    "license_expiry": _iso(drv.license_expiry) if drv else None,
                    "assigned_bus_id": bus.id if bus else None,
                    "status": drv.status.value if drv else "available",
                    "emergency_contact": drv.emergency_contact if drv else None,
                    "user_name": user.full_name,
                    "user_phone": user.phone,
                    "bus_number": bus.bus_number if bus else None,
                },
                "bus": (
                    {
                        "id": bus.id,
                        "school_id": bus.school_id,
                        "bus_number": bus.bus_number,
                        "registration_number": bus.registration_number,
                        "model": bus.model,
                        "capacity": bus.capacity,
                        "assigned_route_id": bus.assigned_route_id,
                        "status": bus.status.value,
                    }
                    if bus
                    else None
                ),
                "route": (
                    {
                        "id": route.id,
                        "name": route.name,
                        "version": route.version or 1,
                        "is_active": bool(route.is_active),
                        "route_geometry": route.route_geometry,
                        "stops": route_stops_list,
                    }
                    if route
                    else None
                ),
                "connections": {
                    "driver_name": user.full_name,
                    "bus_number": bus.bus_number if bus else None,
                    "route_name": route.name if route else None,
                    "students": [],
                },
                "authorized_buses": authorized_buses,
                "authorized_routes": authorized_routes,
                "parent_user_ids": [],
                "is_active": bool(user.is_active),
                "updated_at_ms": now_ms,
            },
        )
    elif user.role in (UserRole.STUDENT, UserRole.STAFF):
        profile: Student | Staff | None
        if user.role == UserRole.STUDENT:
            profile = (
                await db.execute(
                    select(Student)
                    .options(
                        selectinload(Student.pickup_stop),
                        selectinload(Student.assigned_route),
                    )
                    .where(Student.user_id == user.id)
                )
            ).scalar_one_or_none()
        else:
            profile = (
                await db.execute(
                    select(Staff)
                    .options(
                        selectinload(Staff.pickup_stop),
                        selectinload(Staff.assigned_route),
                    )
                    .where(Staff.user_id == user.id)
                )
            ).scalar_one_or_none()

        single_bus_by_id: dict[str, Bus] = {}
        if profile and profile.assigned_bus_id:
            assigned_bus = (
                await db.execute(
                    select(Bus).options(selectinload(Bus.assigned_route)).where(Bus.id == profile.assigned_bus_id)
                )
            ).scalar_one_or_none()
            if assigned_bus:
                single_bus_by_id[assigned_bus.id] = assigned_bus

        await firestore_upsert_document(
            "rider_views",
            user.id,
            _build_rider_view_doc(user, profile, single_bus_by_id, now_ms),
        )
        await firestore_upsert_document(
            "parent_views",
            user.id,
            {
                "parent_id": user.id,
                "parent_user_id": user.id,
                "parent_name": user.full_name,
                "children": [],
                "updated_at_ms": now_ms,
            },
        )
    elif user.role == UserRole.PARENT:
        parent = (
            await db.execute(select(Parent).where(Parent.user_id == user.id))
        ).scalar_one_or_none()
        if parent:
            await firestore_upsert_document(
                "parent_views",
                user.id,
                {
                    "parent_id": parent.id,
                    "parent_user_id": user.id,
                    "parent_name": user.full_name,
                    "children": [],
                    "updated_at_ms": now_ms,
                },
            )

    return {"auth_ok": auth_ok, "user_ok": user_ok}


def _serialize_route_stops_payload(route: Route | None) -> list[dict[str, Any]]:
    if not route:
        return []
    return [
        {
            "stop_id": rs.stop.id,
            "name": rs.stop.name,
            "latitude": rs.stop.latitude,
            "longitude": rs.stop.longitude,
            "sequence_order": rs.sequence_order,
            "landmark": rs.stop.landmark,
        }
        for rs in sorted(route.route_stops or [], key=lambda x: x.sequence_order)
        if rs.stop
    ]


def _rebuild_active_stop_timeline(
    *,
    stops_payload: list[dict[str, Any]],
    direction_wire: str,
    existing_timeline: list[dict[str, Any]] | None,
) -> tuple[list[dict[str, Any]], str | None, str | None]:
    is_reverse = direction_wire in ("COLLEGE_TO_HOME", "DROP", "EVENING")
    canonical_dir = "COLLEGE_TO_HOME" if is_reverse else "HOME_TO_COLLEGE"
    ordered_stops = list(reversed(stops_payload)) if is_reverse else list(stops_payload)

    by_id: dict[str, dict[str, Any]] = {}
    by_name: dict[str, dict[str, Any]] = {}
    for entry in existing_timeline or []:
        if not isinstance(entry, dict):
            continue
        sid = str(entry.get("stop_id") or "").strip()
        sname = str(entry.get("stop_name") or "").strip().lower()
        if sid:
            by_id[sid] = entry
        if sname and sname not in by_name:
            by_name[sname] = entry

    rebuilt: list[dict[str, Any]] = []
    total = len(ordered_stops)
    for idx, stop in enumerate(ordered_stops):
        sid = str(stop.get("stop_id") or "").strip()
        sname = str(stop.get("name") or "Stop")
        prev = by_id.get(sid) or by_name.get(sname.strip().lower())
        prev_status = str(prev.get("status") or "UPCOMING").upper() if prev else "UPCOMING"
        is_last = idx == total - 1
        if is_last:
            status = prev_status if prev_status in ("AT_STOP", "COVERED") else "DESTINATION"
        else:
            status = "UPCOMING" if prev_status == "DESTINATION" else prev_status
        rebuilt.append(
            {
                "stop_id": sid,
                "stop_name": sname,
                "latitude": stop.get("latitude", 0.0),
                "longitude": stop.get("longitude", 0.0),
                "sequence_order": stop.get("sequence_order", idx + 1),
                "travel_sequence": idx + 1,
                "direction": canonical_dir,
                "status": status,
                "actual_arrival_at": prev.get("actual_arrival_at") if prev else None,
                "actual_departure_at": prev.get("actual_departure_at") if prev else None,
            }
        )

    current_stop_name: str | None = None
    for item in rebuilt:
        if item["status"] in ("AT_STOP", "COVERED"):
            current_stop_name = str(item["stop_name"])
    upcoming_stop_name: str | None = None
    for item in rebuilt:
        if item["status"] in ("ARRIVING", "UPCOMING", "DESTINATION"):
            upcoming_stop_name = str(item["stop_name"])
            break

    return rebuilt, current_stop_name, upcoming_stop_name


async def sync_route_update_to_firebase(
    db: AsyncSession,
    route_id: str,
) -> dict[str, Any]:
    """
    Fast targeted Firebase sync after a coordinator/admin route edit.
    Updates `routes/{id}`, assigned `buses`, operator views, affected `rider_views`,
    and any live `trips` / `live_buses` docs in parallel without waiting for a
    full-school Firebase Auth + Firestore scan.
    """
    if not is_firebase_configured() or not route_id:
        return {"synced": False, "updated_trips": 0}

    from app.models.enums import BusStatus as _BusStatus

    route = (
        await db.execute(
            select(Route)
            .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
            .where(Route.id == route_id)
        )
    ).scalar_one_or_none()
    if not route:
        return {"synced": False, "updated_trips": 0}

    now_ms = int(time.time() * 1000)
    stops_payload = _serialize_route_stops_payload(route)
    route_version = int(route.version or 1)
    route_status = route.status.value if hasattr(route.status, "value") else str(route.status)

    merge_targets: list[tuple[str, str, dict[str, Any]]] = [
        (
            "routes",
            route.id,
            {
                "id": route.id,
                "school_id": route.school_id,
                "name": route.name,
                "version": route_version,
                "is_active": bool(route.is_active),
                "status": route_status,
                "route_geometry": route.route_geometry,
                "encoded_polyline": route.route_geometry,
                "estimated_duration_mins": route.estimated_duration_mins,
                "estimated_distance_km": route.estimated_distance_km,
                "stops_count": len(stops_payload),
                "stops": stops_payload,
                "updated_at_ms": now_ms,
            },
        ),
    ]

    school_buses = (
        await db.execute(
            select(Bus)
            .options(
                selectinload(Bus.assigned_route)
                .selectinload(Route.route_stops)
                .selectinload(RouteStop.stop)
            )
            .where(
                Bus.school_id == route.school_id,
                Bus.status.in_([_BusStatus.ACTIVE, _BusStatus.ON_TRIP]),
            )
        )
    ).scalars().all()
    school_routes = (
        await db.execute(
            select(Route)
            .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
            .where(Route.school_id == route.school_id, Route.is_active == True)
        )
    ).scalars().all()

    authorized_buses = [
        {
            "id": b.id,
            "school_id": b.school_id,
            "bus_number": b.bus_number,
            "registration_number": b.registration_number,
            "model": b.model,
            "capacity": b.capacity,
            "assigned_route_id": b.assigned_route_id,
            "route_name": b.assigned_route.name if b.assigned_route else None,
            "status": b.status.value if hasattr(b.status, "value") else str(b.status),
        }
        for b in sorted(school_buses, key=lambda item: item.bus_number or "")
    ]
    authorized_routes = [
        {
            "id": r.id,
            "name": r.name,
            "version": int(r.version or 1),
            "is_active": True,
            "route_geometry": r.route_geometry,
            "stops": _serialize_route_stops_payload(r),
        }
        for r in school_routes
    ]

    bus_by_id: dict[str, Bus] = {}
    route_bus_ids: set[str] = set()
    for b in school_buses:
        bus_by_id[b.id] = b
        if b.assigned_route_id == route.id:
            route_bus_ids.add(b.id)
            merge_targets.append(
                (
                    "buses",
                    b.id,
                    {
                        "assigned_route_id": route.id,
                        "route_id": route.id,
                        "route_name": route.name,
                        "route_version": route_version,
                        "route_geometry": route.route_geometry,
                        "stops": stops_payload,
                        "updated_at_ms": now_ms,
                    },
                )
            )

    operator_route_doc = {
        "id": route.id,
        "name": route.name,
        "version": route_version,
        "is_active": bool(route.is_active),
        "route_geometry": route.route_geometry,
        "stops": stops_payload,
    }

    drivers = (
        await db.execute(
            select(Driver)
            .join(User, Driver.user_id == User.id)
            .where(User.school_id == route.school_id, User.is_active == True)
        )
    ).scalars().all()
    for drv in drivers:
        op_patch: dict[str, Any] = {
            "authorized_buses": authorized_buses,
            "authorized_routes": authorized_routes,
            "updated_at_ms": now_ms,
        }
        assigned_b = bus_by_id.get(drv.assigned_bus_id) if drv.assigned_bus_id else None
        if assigned_b and assigned_b.assigned_route_id == route.id:
            op_patch["route"] = operator_route_doc
        merge_targets.append(("driver_views", drv.user_id, op_patch))

    coord_users = (
        await db.execute(
            select(User)
            .where(
                User.school_id == route.school_id,
                User.role == UserRole.BUS_COORDINATOR,
                User.is_active == True,
            )
        )
    ).scalars().all()
    coord_assignments = (
        await db.execute(
            select(CoordinatorAssignment)
            .join(User, CoordinatorAssignment.user_id == User.id)
            .where(User.school_id == route.school_id, User.is_active == True)
        )
    ).scalars().all()
    coord_bus_by_uid = {a.user_id: a.bus_id for a in coord_assignments}
    for cu in coord_users:
        op_patch = {
            "authorized_buses": authorized_buses,
            "authorized_routes": authorized_routes,
            "updated_at_ms": now_ms,
        }
        assigned_bus_id = coord_bus_by_uid.get(cu.id)
        assigned_b = bus_by_id.get(assigned_bus_id) if assigned_bus_id else None
        if assigned_b and assigned_b.assigned_route_id == route.id:
            op_patch["route"] = operator_route_doc
        merge_targets.append(("coordinator_views", cu.id, op_patch))

    # Sync affected Student & Staff rider_views documents.
    single_bus_map = {bid: bus_by_id[bid] for bid in route_bus_ids if bid in bus_by_id}
    rider_upserts: list[tuple[str, str, dict[str, Any]]] = []
    students = (
        await db.execute(
            select(Student)
            .options(
                selectinload(Student.user),
                selectinload(Student.pickup_stop),
                selectinload(Student.assigned_route)
                .selectinload(Route.route_stops)
                .selectinload(RouteStop.stop),
            )
            .join(User, Student.user_id == User.id)
            .where(User.school_id == route.school_id, User.is_active == True)
        )
    ).scalars().all()
    for stu in students:
        if stu.user and (
            stu.assigned_route_id == route.id
            or (stu.assigned_bus_id and stu.assigned_bus_id in route_bus_ids)
        ):
            rider_upserts.append(
                ("rider_views", stu.user_id, _build_rider_view_doc(stu.user, stu, single_bus_map, now_ms))
            )

    staff_rows = (
        await db.execute(
            select(Staff)
            .options(
                selectinload(Staff.user),
                selectinload(Staff.pickup_stop),
                selectinload(Staff.assigned_route)
                .selectinload(Route.route_stops)
                .selectinload(RouteStop.stop),
            )
            .join(User, Staff.user_id == User.id)
            .where(User.school_id == route.school_id, User.is_active == True)
        )
    ).scalars().all()
    for stf in staff_rows:
        if stf.user and (
            stf.assigned_route_id == route.id
            or (stf.assigned_bus_id and stf.assigned_bus_id in route_bus_ids)
        ):
            rider_upserts.append(
                ("rider_views", stf.user_id, _build_rider_view_doc(stf.user, stf, single_bus_map, now_ms))
            )

    # Refresh any live IN_PROGRESS trips on this route so active driver & rider timelines update immediately.
    active_trips = await firestore_query_active_route_trips(route.id)
    live_bus_tasks: list[Any] = []
    updated_trip_ids: set[str] = set()
    for trip_doc in active_trips:
        trip_id = str(trip_doc.get("id") or trip_doc.get("_doc_id") or "").strip()
        if not trip_id:
            continue
        updated_trip_ids.add(trip_id)
        dir_wire = str(trip_doc.get("direction") or trip_doc.get("trip_type") or "HOME_TO_COLLEGE").upper()
        existing_tl = trip_doc.get("stop_timeline") if isinstance(trip_doc.get("stop_timeline"), list) else []
        rebuilt_tl, current_stop_name, upcoming_stop_name = _rebuild_active_stop_timeline(
            stops_payload=stops_payload,
            direction_wire=dir_wire,
            existing_timeline=existing_tl,
        )
        merge_targets.append(
            (
                "trips",
                trip_id,
                {
                    "route_name": route.name,
                    "route_version": route_version,
                    "encoded_polyline": route.route_geometry,
                    "stop_count": len(rebuilt_tl),
                    "stop_timeline": rebuilt_tl,
                    "current_stop_name": current_stop_name,
                    "upcoming_stop_name": upcoming_stop_name,
                    "updated_at_ms": now_ms,
                },
            )
        )
        t_bus_id = str(trip_doc.get("bus_id") or "").strip()
        if t_bus_id:
            live_bus_tasks.append(
                sync_live_bus_to_firebase(
                    t_bus_id,
                    {
                        "bus_id": t_bus_id,
                        "trip_id": trip_id,
                        "route_id": route.id,
                        "route_name": route.name,
                        "route_version": route_version,
                        "current_stop_name": current_stop_name,
                        "upcoming_stop_name": upcoming_stop_name,
                        "updated_at_ms": now_ms,
                        "heartbeat_at_ms": now_ms,
                    },
                )
            )

    # Fallback for PG-recorded IN_PROGRESS trips not yet indexed in Firestore query.
    pg_trips = (
        await db.execute(
            select(Trip).where(Trip.route_id == route.id, Trip.status == TripStatus.IN_PROGRESS)
        )
    ).scalars().all()
    for pg_t in pg_trips:
        if pg_t.id in updated_trip_ids:
            continue
        dir_wire = (
            "COLLEGE_TO_HOME"
            if getattr(pg_t.trip_type, "value", str(pg_t.trip_type)).lower() == "drop"
            else "HOME_TO_COLLEGE"
        )
        rebuilt_tl, current_stop_name, upcoming_stop_name = _rebuild_active_stop_timeline(
            stops_payload=stops_payload,
            direction_wire=dir_wire,
            existing_timeline=None,
        )
        merge_targets.append(
            (
                "trips",
                pg_t.id,
                {
                    "route_name": route.name,
                    "route_version": route_version,
                    "encoded_polyline": route.route_geometry,
                    "stop_count": len(rebuilt_tl),
                    "stop_timeline": rebuilt_tl,
                    "current_stop_name": current_stop_name,
                    "upcoming_stop_name": upcoming_stop_name,
                    "updated_at_ms": now_ms,
                },
            )
        )
        if pg_t.bus_id:
            live_bus_tasks.append(
                sync_live_bus_to_firebase(
                    pg_t.bus_id,
                    {
                        "bus_id": pg_t.bus_id,
                        "trip_id": pg_t.id,
                        "route_id": route.id,
                        "route_name": route.name,
                        "route_version": route_version,
                        "current_stop_name": current_stop_name,
                        "upcoming_stop_name": upcoming_stop_name,
                        "updated_at_ms": now_ms,
                        "heartbeat_at_ms": now_ms,
                    },
                )
            )
        updated_trip_ids.add(pg_t.id)

    async_calls: list[Any] = [firestore_merge_fields(c, d, p) for c, d, p in merge_targets]
    if rider_upserts:
        async_calls.append(firestore_commit_writes(upserts=rider_upserts))
    async_calls.extend(live_bus_tasks)
    if async_calls:
        await asyncio.gather(*async_calls, return_exceptions=True)

    return {
        "synced": True,
        "route_id": route.id,
        "route_version": route_version,
        "updated_trips": len(updated_trip_ids),
        "updated_riders": len(rider_upserts),
    }


_sync_task: asyncio.Task | None = None
_sync_requested = False
_pending_sync_schemas: set[str | None] = set()
_sync_all_tenants = False
_UNSET = object()


async def _run_sync_background() -> None:
    global _sync_requested, _sync_all_tenants
    from app.core.tenant_db import list_registered_tenants, open_tenant_session

    try:
        while _sync_requested:
            await asyncio.sleep(0.4)
            _sync_requested = False
            sync_all = _sync_all_tenants
            _sync_all_tenants = False
            schemas_to_sync: list[str | None] = list(_pending_sync_schemas)
            _pending_sync_schemas.clear()

            if sync_all or not schemas_to_sync:
                async with open_tenant_session(None) as session:
                    counts = await sync_all_to_firebase(session, tenant_scoped=True)
                    logger.info("Firebase sync completed (central): %s", counts)
                for tenant in await list_registered_tenants():
                    async with open_tenant_session(tenant.schema_name) as session:
                        counts = await sync_all_to_firebase(session, tenant_scoped=True)
                        logger.info("Firebase sync completed (%s): %s", tenant.schema_name, counts)
            else:
                for schema_name in schemas_to_sync:
                    async with open_tenant_session(schema_name) as session:
                        counts = await sync_all_to_firebase(
                            session,
                            tenant_scoped=(schema_name is not None),
                        )
                        logger.info("Firebase sync completed (%s): %s", schema_name or "central", counts)
    except Exception as exc:
        logger.warning("Background Firebase sync error: %s", exc)


def schedule_firebase_sync(schema_name: Any = _UNSET, *, all_tenants: bool = False) -> None:
    """Schedule a debounced non-blocking PostgreSQL -> Firebase mirror sync."""
    if not is_firebase_configured():
        return
    global _sync_task, _sync_requested, _sync_all_tenants
    from app.core.tenant_db import current_tenant_schema

    _sync_requested = True
    if all_tenants:
        _sync_all_tenants = True
    else:
        resolved = current_tenant_schema.get() if schema_name is _UNSET else schema_name
        _pending_sync_schemas.add(resolved)
    try:
        loop = asyncio.get_running_loop()
    except RuntimeError:
        return
    if _sync_task is None or _sync_task.done():
        _sync_task = loop.create_task(_run_sync_background())


_SYNC_MODELS = (CoordinatorAssignment, School, User, Driver, Parent, Bus, Route, RouteStop, BusStop, Staff, Student)
_IGNORED_USER_ATTRS = {"last_login", "session_token", "updated_at"}
_hooks_registered = False


def _is_meaningful_user_change(user_obj: User) -> bool:
    state = inspect(user_obj)
    for attr in state.attrs:
        if attr.key in _IGNORED_USER_ATTRS:
            continue
        if attr.history.has_changes():
            return True
    return False


async def _delete_firebase_users(user_ids: list[str]) -> None:
    deletes: list[tuple[str, str]] = []
    for uid in user_ids:
        await firebase_auth_delete_user(uid)
        deletes.extend([("users", uid), ("driver_views", uid), ("coordinator_views", uid), ("parent_views", uid), ("rider_views", uid)])
    if deletes:
        await firestore_commit_writes(deletes=deletes)


def register_firebase_sync_hooks() -> None:
    """Register automatic SQLAlchemy session hooks so Admin changes mirror to Firebase."""
    global _hooks_registered
    if _hooks_registered:
        return
    _hooks_registered = True

    @event.listens_for(Session, "before_flush")
    def _mark_sync_needed(session: Session, flush_context, instances) -> None:
        if not is_firebase_configured():
            return

        needs_sync = any(isinstance(obj, _SYNC_MODELS) for obj in session.new)
        deleted_users: list[str] = []

        for obj in session.deleted:
            if isinstance(obj, _SYNC_MODELS):
                needs_sync = True
            if isinstance(obj, User):
                deleted_users.append(obj.id)

        if not needs_sync:
            for obj in session.dirty:
                if isinstance(obj, User):
                    if _is_meaningful_user_change(obj):
                        needs_sync = True
                        break
                elif isinstance(obj, _SYNC_MODELS):
                    needs_sync = True
                    break

        if needs_sync:
            session.info["needs_firebase_sync"] = True
        if deleted_users:
            session.info.setdefault("deleted_firebase_users", []).extend(deleted_users)

    @event.listens_for(Session, "after_commit")
    def _trigger_sync_after_commit(session: Session) -> None:
        needs_sync = session.info.pop("needs_firebase_sync", False)
        deleted_users = session.info.pop("deleted_firebase_users", [])
        if deleted_users and is_firebase_configured():
            try:
                loop = asyncio.get_running_loop()
                loop.create_task(_delete_firebase_users(deleted_users))
            except RuntimeError:
                pass
        if needs_sync:
            schedule_firebase_sync(schema_name=session.info.get("tenant_schema"))
