"""
Shared Student & Staff account provisioning, credential syncing, and Excel bulk import helpers.
"""

import io
import re
from typing import Any

import openpyxl
from fastapi import HTTPException, status
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.security import hash_password
from app.models.bus import Bus
from app.models.enums import UserRole
from app.models.route import BusStop, Route
from app.models.user import User


def normalize_email(raw: str | None) -> str:
    return (raw or "").strip().lower()


def validate_email_and_password(
    email: str | None,
    password: str | None,
    *,
    require_credentials: bool = True,
) -> tuple[str | None, str | None]:
    clean_email = normalize_email(email)
    clean_pw = (password or "").strip()

    if not clean_email and not clean_pw:
        if require_credentials:
            raise HTTPException(status_code=400, detail="Email and password are required")
        return None, None

    if not clean_email or "@" not in clean_email or "." not in clean_email.split("@", 1)[1] or " " in clean_email:
        raise HTTPException(status_code=400, detail="Please enter a valid email address")

    if require_credentials and len(clean_pw) < 6:
        raise HTTPException(status_code=400, detail="Password must be at least 6 characters")
    if clean_pw and len(clean_pw) < 6:
        raise HTTPException(status_code=400, detail="Password must be at least 6 characters")

    return clean_email, clean_pw or None


def _norm_header(value: Any) -> str:
    if value is None:
        return ""
    return re.sub(r"[\s_\-]+", " ", str(value).strip().lower())


def _norm_lookup(value: Any) -> str:
    if value is None:
        return ""
    return re.sub(r"[^a-z0-9]+", "", str(value).strip().lower())


async def create_rider_user(
    db: AsyncSession,
    *,
    school_id: str | None,
    full_name: str,
    email: str,
    password: str,
    role: UserRole,
) -> User:
    clean_email, clean_pw = validate_email_and_password(email, password, require_credentials=True)
    assert clean_email is not None and clean_pw is not None

    existing = (
        await db.execute(select(User).where(User.email.ilike(clean_email)))
    ).scalar_one_or_none()
    if existing:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A user with this email already exists",
        )

    user = User(
        email=clean_email,
        password_hash=hash_password(clean_pw),
        full_name=full_name.strip(),
        role=role,
        school_id=school_id,
        is_active=True,
    )
    db.add(user)
    await db.flush()
    return user


async def update_rider_user(
    db: AsyncSession,
    *,
    user: User | None,
    school_id: str | None,
    full_name: str,
    email: str | None,
    password: str | None,
    role: UserRole,
) -> User | None:
    clean_email, clean_pw = validate_email_and_password(email, password, require_credentials=False)

    if user is None:
        if clean_email and clean_pw:
            return await create_rider_user(
                db,
                school_id=school_id,
                full_name=full_name,
                email=clean_email,
                password=clean_pw,
                role=role,
            )
        if clean_email and not clean_pw:
            raise HTTPException(
                status_code=400,
                detail="Enter a password (min 6 characters) to activate login credentials for this account",
            )
        return None

    user.full_name = full_name.strip()

    if clean_email and clean_email != user.email.lower():
        conflict = (
            await db.execute(select(User).where(User.email.ilike(clean_email), User.id != user.id))
        ).scalar_one_or_none()
        if conflict:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Another user already uses this email",
            )
        user.email = clean_email

    if clean_pw:
        user.password_hash = hash_password(clean_pw)

    await db.flush()
    return user


def serialize_with_user(obj: Any, schema_cls: Any) -> Any:
    payload = schema_cls.model_validate(obj)
    user = getattr(obj, "user", None)
    if user is not None:
        payload = payload.model_copy(
            update={
                "email": user.email,
                "is_active": bool(user.is_active),
            }
        )
    return payload


def build_rider_template_bytes(*, include_class: bool) -> bytes:
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "Students" if include_class else "Staff"

    headers = (
        ["Full Name", "Class", "Assigned Bus", "Assigned Bus Route", "Email", "Password"]
        if include_class
        else ["Full Name", "Assigned Bus", "Assigned Bus Route", "Email", "Password"]
    )
    sample = (
        ["Aarav Sharma", "Grade 8", "BUS-01", "Route 1", "aarav@school.edu.in", "Student@123"]
        if include_class
        else ["Priya Kulkarni", "BUS-01", "Route 1", "priya.staff@school.edu.in", "Staff@123"]
    )

    ws.append(headers)
    ws.append(sample)

    for col in ws.columns:
        width = max(len(str(cell.value or "")) for cell in col) + 4
        ws.column_dimensions[col[0].column_letter].width = max(width, 18)

    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


async def parse_and_import_rider_workbook(
    db: AsyncSession,
    *,
    file_bytes: bytes,
    school_id: str | None,
    role: UserRole,
    include_class: bool,
    create_profile_fn: Any,
) -> dict[str, Any]:
    workbook = openpyxl.load_workbook(io.BytesIO(file_bytes), data_only=True)
    sheet = workbook.active
    header_row = [cell.value for cell in sheet[1]]
    normalized_headers = [_norm_header(h) for h in header_row]

    def find_col(aliases: tuple[str, ...]) -> int | None:
        for alias in aliases:
            if alias in normalized_headers:
                return normalized_headers.index(alias)
        return None

    name_col = find_col(("full name", "student name", "staff name", "name"))
    class_col = find_col(("class", "class name", "grade")) if include_class else None
    bus_col = find_col(("assigned bus", "bus", "bus number", "bus no"))
    route_col = find_col(("assigned bus route", "bus route", "assigned route", "route", "route name"))
    stop_col = find_col(("assigned bus stop", "bus stop", "stop", "stop name", "pickup stop"))
    email_col = find_col(("email", "mail", "login email", "email id"))
    password_col = find_col(("password", "pass"))

    missing = []
    if name_col is None:
        missing.append("Full Name")
    if email_col is None:
        missing.append("Email")
    if password_col is None:
        missing.append("Password")
    if missing:
        raise HTTPException(
            status_code=400,
            detail=f"Missing required column(s): {', '.join(missing)}",
        )

    buses = (
        await db.execute(select(Bus).where(Bus.school_id == school_id))
    ).scalars().all()
    bus_lookup: dict[str, str] = {}
    for b in buses:
        if b.bus_number:
            bus_lookup[b.bus_number.strip().lower()] = b.id
            bus_lookup[_norm_lookup(b.bus_number)] = b.id

    stops = (
        await db.execute(select(BusStop).where(BusStop.school_id == school_id))
    ).scalars().all()
    stop_lookup: dict[str, str] = {}
    for st in stops:
        if st.name:
            stop_lookup[st.name.strip().lower()] = st.id
            stop_lookup[_norm_lookup(st.name)] = st.id

    routes = (
        await db.execute(select(Route).where(Route.school_id == school_id))
    ).scalars().all()
    route_lookup: dict[str, str] = {}
    for rt in routes:
        if rt.name:
            route_lookup[rt.name.strip().lower()] = rt.id
            route_lookup[_norm_lookup(rt.name)] = rt.id

    existing_emails = {
        row[0].strip().lower()
        for row in (await db.execute(select(User.email))).all()
        if row[0]
    }
    seen_emails: set[str] = set()
    added_count = 0
    skipped_count = 0
    errors: list[str] = []
    warnings: list[str] = []
    created_users: list[User] = []

    for row_idx, row in enumerate(sheet.iter_rows(min_row=2, values_only=True), start=2):
        if all(cell is None or str(cell).strip() == "" for cell in row):
            continue

        def val(idx: int | None) -> str:
            if idx is None or idx >= len(row) or row[idx] is None:
                return ""
            return str(row[idx]).strip()

        full_name = val(name_col)
        class_name = val(class_col) or None
        bus_raw = val(bus_col)
        route_raw = val(route_col)
        stop_raw = val(stop_col)
        email = normalize_email(val(email_col))
        password = val(password_col)

        if not full_name:
            skipped_count += 1
            errors.append(f"Row {row_idx}: Missing Full Name")
            continue

        if not email or "@" not in email or "." not in email.split("@", 1)[1] or " " in email:
            skipped_count += 1
            errors.append(f"Row {row_idx} ({full_name}): Invalid or missing Email")
            continue

        if len(password) < 6:
            skipped_count += 1
            errors.append(f"Row {row_idx} ({email}): Password must be at least 6 characters")
            continue

        if email in seen_emails or email in existing_emails:
            skipped_count += 1
            errors.append(f"Row {row_idx} ({email}): Email already exists")
            continue

        assigned_bus_id = None
        if bus_raw:
            assigned_bus_id = bus_lookup.get(bus_raw.lower()) or bus_lookup.get(_norm_lookup(bus_raw))
            if not assigned_bus_id:
                warnings.append(f"Row {row_idx} ({full_name}): Bus '{bus_raw}' not found — left unassigned")

        assigned_route_id = None
        if route_raw:
            assigned_route_id = route_lookup.get(route_raw.lower()) or route_lookup.get(_norm_lookup(route_raw))
            if not assigned_route_id:
                warnings.append(f"Row {row_idx} ({full_name}): Route '{route_raw}' not found — left unassigned")

        pickup_stop_id = None
        if stop_raw:
            pickup_stop_id = stop_lookup.get(stop_raw.lower()) or stop_lookup.get(_norm_lookup(stop_raw))
            if not pickup_stop_id:
                warnings.append(f"Row {row_idx} ({full_name}): Stop '{stop_raw}' not found — left unassigned")

        try:
            async with db.begin_nested():
                user = User(
                    email=email,
                    password_hash=hash_password(password),
                    full_name=full_name,
                    role=role,
                    school_id=school_id,
                    is_active=True,
                )
                db.add(user)
                await db.flush()
                create_profile_fn(
                    user=user,
                    full_name=full_name,
                    class_name=class_name,
                    assigned_bus_id=assigned_bus_id,
                    assigned_route_id=assigned_route_id,
                    pickup_stop_id=pickup_stop_id,
                )
                await db.flush()
                seen_emails.add(email)
                existing_emails.add(email)
                created_users.append(user)
                added_count += 1
        except Exception as exc:
            skipped_count += 1
            errors.append(f"Row {row_idx} ({email}): {type(exc).__name__}")

    await db.commit()

    label = "students" if role == UserRole.STUDENT else "staff members"
    return {
        "message": f"Successfully imported {added_count} {label}. Skipped {skipped_count}.",
        "added": added_count,
        "skipped": skipped_count,
        "errors": errors[:20],
        "warnings": warnings[:20],
        "created_users": created_users,
    }
