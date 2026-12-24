"""
Users management routes — CRUD for admin user management.
Accessible by SUPER_ADMIN (all users) and SCHOOL_ADMIN (own school users).
"""

import logging
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, func, or_

from app.core.database import get_db
from app.core.security import hash_password
from app.core.tenant_db import check_email_exists_globally
from app.models.user import User
from app.models.driver import Driver
from app.models.bus import Bus
from app.models.coordinator import CoordinatorAssignment
from app.models.parent import Parent
from app.models.staff import Staff
from app.models.student import Student
from app.models.enums import UserRole
from app.schemas import UserCreate, UserUpdate, UserResponse, PaginatedResponse
from app.api.deps import get_current_user, require_school_admin
from app.core.firebase_sync import schedule_firebase_sync, sync_single_user_to_firebase

router = APIRouter(prefix="/users", tags=["Users"])
logger = logging.getLogger(__name__)


@router.get("", response_model=PaginatedResponse)
async def list_users(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    search: str | None = Query(None),
    role: str | None = Query(None),
    is_active: bool | None = Query(None),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """List users with pagination, search, and filters."""
    query = select(User)

    # SCHOOL_ADMIN can only see users of their school
    if current_user.role == UserRole.SCHOOL_ADMIN:
        query = query.where(User.school_id == current_user.school_id)

    if search:
        pattern = f"%{search}%"
        query = query.where(
            or_(
                User.full_name.ilike(pattern),
                User.email.ilike(pattern),
                User.phone.ilike(pattern),
            )
        )

    if role:
        query = query.where(User.role == role)

    if is_active is not None:
        query = query.where(User.is_active == is_active)

    # Count total
    count_query = select(func.count()).select_from(query.subquery())
    total_result = await db.execute(count_query)
    total = total_result.scalar_one()

    # Paginate
    offset = (page - 1) * page_size
    query = query.offset(offset).limit(page_size).order_by(User.created_at.desc())
    result = await db.execute(query)
    users = result.scalars().all()

    import math
    return PaginatedResponse(
        items=[UserResponse.model_validate(u) for u in users],
        total=total,
        page=page,
        page_size=page_size,
        total_pages=math.ceil(total / page_size) if total > 0 else 0,
    )


@router.post("", response_model=UserResponse, status_code=status.HTTP_201_CREATED)
async def create_user(
    data: UserCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Create a new user. School admins can only create users for their own school."""
    # School admins can only create users for their own school
    if current_user.role == UserRole.SCHOOL_ADMIN:
        if data.school_id and data.school_id != current_user.school_id:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="You can only create users for your own school",
            )
        data = data.model_copy(update={"school_id": current_user.school_id})

    if data.role == UserRole.BUS_COORDINATOR:
        bus = await db.get(Bus, data.coordinator_bus_id) if data.coordinator_bus_id else None
        if not bus or (data.school_id and bus.school_id != data.school_id) or (
            current_user.role == UserRole.SCHOOL_ADMIN and bus.school_id != current_user.school_id
        ):
            raise HTTPException(status_code=400, detail="Select a bus belonging to this school")
        data = data.model_copy(update={"school_id": bus.school_id})

    # Check for duplicate email across current tenant and global index
    clean_email = data.email.strip().lower()
    existing = await db.execute(select(User).where(func.lower(User.email) == clean_email))
    if existing.scalar_one_or_none() or await check_email_exists_globally(clean_email):
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="A user with this email already exists",
        )

    user = User(
        email=clean_email,
        password_hash=hash_password(data.password),
        full_name=data.full_name,
        phone=data.phone,
        role=data.role,
        school_id=data.school_id,
        is_active=data.is_active,
    )
    db.add(user)
    try:
        await db.flush()
    except Exception as exc:
        logger.exception("Failed to create user %s with role %s", data.email, data.role)
        if data.role == UserRole.BUS_COORDINATOR:
            raise HTTPException(status_code=500, detail=f"Coordinator database setup failed: {type(exc).__name__}") from exc
        raise

    # Auto-create linked profile
    if data.role == UserRole.BUS_COORDINATOR:
        db.add(CoordinatorAssignment(user_id=user.id, bus_id=data.coordinator_bus_id))
    elif data.role == UserRole.DRIVER:
        db.add(Driver(user_id=user.id))
    elif data.role == UserRole.PARENT:
        db.add(Parent(user_id=user.id))
    elif data.role == UserRole.STUDENT and user.school_id:
        db.add(Student(school_id=user.school_id, user_id=user.id, full_name=user.full_name))
    elif data.role == UserRole.STAFF and user.school_id:
        db.add(Staff(school_id=user.school_id, user_id=user.id, full_name=user.full_name))

    try:
        await db.flush()
    except Exception as exc:
        logger.exception("Failed to create linked profile for %s", data.email)
        if data.role == UserRole.BUS_COORDINATOR:
            raise HTTPException(status_code=500, detail=f"Coordinator assignment setup failed: {type(exc).__name__}") from exc
        raise
    await db.commit()
    await db.refresh(user)
    if data.role in (
        UserRole.BUS_COORDINATOR,
        UserRole.DRIVER,
        UserRole.STUDENT,
        UserRole.STAFF,
        UserRole.PARENT,
    ):
        try:
            # Mirror newly provisioned mobile user into Firebase Auth + Firestore
            # immediately so they can log in right after creation.
            await sync_single_user_to_firebase(db, user)
            schedule_firebase_sync()
        except Exception:
            logger.exception("Immediate Firebase mirror failed for %s (%s)", data.email, data.role)
    return UserResponse.model_validate(user)


@router.get("/{user_id}", response_model=UserResponse)
async def get_user(
    user_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Get a single user by ID."""
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    # School admin scope check
    if current_user.role == UserRole.SCHOOL_ADMIN and user.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    return UserResponse.model_validate(user)


@router.patch("/{user_id}", response_model=UserResponse)
async def update_user(
    user_id: str,
    data: UserUpdate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Update a user's profile or active status."""
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    # School admin scope check
    if current_user.role == UserRole.SCHOOL_ADMIN and user.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    update_data = data.model_dump(exclude_unset=True)
    if "role" in update_data and update_data["role"] is not None:
        next_role = update_data["role"]
        rider_roles = {UserRole.PARENT, UserRole.STUDENT, UserRole.STAFF}
        if next_role != user.role and not (user.role in rider_roles and next_role in rider_roles):
            raise HTTPException(
                status_code=400,
                detail="Role transition is supported only among Student, Staff, and legacy Parent accounts",
            )
    for key, value in update_data.items():
        setattr(user, key, value)

    await db.commit()
    await db.refresh(user)
    if "role" in update_data or "is_active" in update_data:
        try:
            await sync_single_user_to_firebase(db, user)
            schedule_firebase_sync()
        except Exception:
            logger.exception("Immediate Firebase update mirror failed for %s", user.email)
    return UserResponse.model_validate(user)


@router.delete("/{user_id}", status_code=status.HTTP_204_NO_CONTENT)
async def deactivate_user(
    user_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Deactivate a user (soft delete — sets is_active=False)."""
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    # Cannot deactivate yourself
    if user.id == current_user.id:
        raise HTTPException(status_code=400, detail="You cannot deactivate your own account")

    # School admin scope check
    if current_user.role == UserRole.SCHOOL_ADMIN and user.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    user.is_active = False
    await db.commit()
    await db.refresh(user)
    try:
        await sync_single_user_to_firebase(db, user)
        schedule_firebase_sync()
    except Exception:
        logger.exception("Immediate Firebase deactivation mirror failed for %s", user.email)
