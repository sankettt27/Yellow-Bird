"""
Staff management CRUD routes + bulk Excel import.
"""

import logging
import math

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile, status
from fastapi.responses import Response
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.api.deps import require_school_admin
from app.core.database import get_db
from app.core.firebase_sync import schedule_firebase_sync, sync_single_user_to_firebase
from app.core.rider_provisioning import (
    build_rider_template_bytes,
    create_rider_user,
    parse_and_import_rider_workbook,
    serialize_with_user,
    update_rider_user,
)
from app.models.enums import UserRole
from app.models.staff import Staff
from app.models.user import User
from app.schemas import PaginatedResponse, StaffCreate, StaffResponse, StaffUpdate

router = APIRouter(prefix="/staff", tags=["Staff"])
logger = logging.getLogger(__name__)


@router.get("", response_model=PaginatedResponse)
async def list_staff(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    search: str | None = Query(None),
    bus_id: str | None = Query(None),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """List enrolled staff with login email, bus, and stop assignments."""
    query = select(Staff).outerjoin(Staff.user).options(selectinload(Staff.user))

    if current_user.role == UserRole.SCHOOL_ADMIN:
        query = query.where(Staff.school_id == current_user.school_id)

    if search:
        pattern = f"%{search}%"
        query = query.where(
            or_(
                Staff.full_name.ilike(pattern),
                User.email.ilike(pattern),
            )
        )

    if bus_id:
        query = query.where(Staff.assigned_bus_id == bus_id)

    count_query = select(func.count()).select_from(query.subquery())
    total = (await db.execute(count_query)).scalar() or 0

    offset = (page - 1) * page_size
    query = query.offset(offset).limit(page_size).order_by(Staff.created_at.desc())
    staff_rows = (await db.execute(query)).scalars().unique().all()

    return PaginatedResponse(
        items=[serialize_with_user(item, StaffResponse) for item in staff_rows],
        total=total,
        page=page,
        page_size=page_size,
        total_pages=math.ceil(total / page_size) if total > 0 else 0,
    )


@router.post("", response_model=StaffResponse, status_code=status.HTTP_201_CREATED)
async def create_staff(
    data: StaffCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Enroll a new staff member and create their mobile login credentials."""
    school_id = current_user.school_id if current_user.role == UserRole.SCHOOL_ADMIN else (data.school_id or current_user.school_id)
    if not school_id:
        raise HTTPException(status_code=400, detail="school_id is required")

    user = await create_rider_user(
        db,
        school_id=school_id,
        full_name=data.full_name,
        email=data.email,
        password=data.password,
        role=UserRole.STAFF,
    )

    staff = Staff(
        school_id=school_id,
        user_id=user.id,
        full_name=data.full_name.strip(),
        assigned_bus_id=data.assigned_bus_id,
        assigned_route_id=data.assigned_route_id,
        pickup_stop_id=data.pickup_stop_id,
    )
    db.add(staff)
    await db.commit()

    loaded = (
        await db.execute(select(Staff).options(selectinload(Staff.user)).where(Staff.id == staff.id))
    ).scalar_one()

    try:
        await sync_single_user_to_firebase(db, loaded.user)
        schedule_firebase_sync()
    except Exception:
        logger.exception("Immediate Firebase mirror failed for staff %s", loaded.id)

    return serialize_with_user(loaded, StaffResponse)


@router.get("/template")
async def download_staff_template(
    current_user: User = Depends(require_school_admin),
):
    """Download Excel template for Staff bulk import."""
    content = build_rider_template_bytes(include_class=False)
    return Response(
        content=content,
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": "attachment; filename=yellowbird_staff_template.xlsx"},
    )


@router.post("/upload")
async def upload_staff(
    file: UploadFile = File(...),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Bulk upload staff members + login credentials via Excel (.xlsx)."""
    if not (file.filename or "").lower().endswith(".xlsx"):
        raise HTTPException(status_code=400, detail="Only .xlsx files are supported")

    contents = await file.read()
    result = await parse_and_import_rider_workbook(
        db,
        file_bytes=contents,
        school_id=current_user.school_id,
        role=UserRole.STAFF,
        include_class=False,
        create_profile_fn=lambda *, user, full_name, class_name, assigned_bus_id, assigned_route_id=None, pickup_stop_id=None: db.add(
            Staff(
                school_id=user.school_id,
                user_id=user.id,
                full_name=full_name,
                assigned_bus_id=assigned_bus_id,
                assigned_route_id=assigned_route_id,
                pickup_stop_id=pickup_stop_id,
            )
        ),
    )

    created_users = result.pop("created_users", [])
    for u in created_users[:20]:
        try:
            await sync_single_user_to_firebase(db, u)
        except Exception:
            pass
    schedule_firebase_sync()
    return result


@router.patch("/{staff_id}", response_model=StaffResponse)
async def update_staff(
    staff_id: str,
    data: StaffUpdate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    staff = (
        await db.execute(select(Staff).options(selectinload(Staff.user)).where(Staff.id == staff_id))
    ).scalar_one_or_none()
    if not staff:
        raise HTTPException(status_code=404, detail="Staff member not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and staff.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    fields = data.model_dump(exclude_unset=True)
    new_email = fields.pop("email", None)
    new_password = fields.pop("password", None)

    for key, value in fields.items():
        setattr(staff, key, value)

    if new_email is not None or new_password is not None or "full_name" in fields:
        linked_user = await update_rider_user(
            db,
            user=staff.user,
            school_id=staff.school_id,
            full_name=staff.full_name,
            email=new_email,
            password=new_password,
            role=UserRole.STAFF,
        )
        if linked_user is not None:
            staff.user_id = linked_user.id

    await db.commit()
    loaded = (
        await db.execute(select(Staff).options(selectinload(Staff.user)).where(Staff.id == staff.id))
    ).scalar_one()

    if loaded.user is not None:
        try:
            await sync_single_user_to_firebase(db, loaded.user)
            schedule_firebase_sync()
        except Exception:
            logger.exception("Immediate Firebase update mirror failed for staff %s", loaded.id)

    return serialize_with_user(loaded, StaffResponse)


@router.delete("/{staff_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_staff(
    staff_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    staff = (
        await db.execute(select(Staff).options(selectinload(Staff.user)).where(Staff.id == staff_id))
    ).scalar_one_or_none()
    if not staff:
        raise HTTPException(status_code=404, detail="Staff member not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and staff.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    linked_user = staff.user
    await db.delete(staff)
    if linked_user is not None:
        await db.delete(linked_user)
    await db.commit()
    schedule_firebase_sync()
