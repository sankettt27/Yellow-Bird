"""
Student management CRUD routes + login provisioning + bulk Excel import.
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
from app.models.student import Student
from app.models.user import User
from app.schemas import PaginatedResponse, StudentCreate, StudentResponse, StudentUpdate

router = APIRouter(prefix="/students", tags=["Students"])
logger = logging.getLogger(__name__)


@router.get("", response_model=PaginatedResponse)
async def list_students(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    search: str | None = Query(None),
    class_name: str | None = Query(None),
    bus_id: str | None = Query(None),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """List students with pagination, search, login email, bus, and stop info."""
    query = select(Student).outerjoin(Student.user).options(selectinload(Student.user))

    if current_user.role == UserRole.SCHOOL_ADMIN:
        query = query.where(Student.school_id == current_user.school_id)

    if search:
        pattern = f"%{search}%"
        query = query.where(
            or_(
                Student.full_name.ilike(pattern),
                Student.class_name.ilike(pattern),
                User.email.ilike(pattern),
            )
        )

    if class_name:
        query = query.where(Student.class_name == class_name)

    if bus_id:
        query = query.where(Student.assigned_bus_id == bus_id)

    count_query = select(func.count()).select_from(query.subquery())
    total = (await db.execute(count_query)).scalar() or 0

    offset = (page - 1) * page_size
    query = query.offset(offset).limit(page_size).order_by(Student.created_at.desc())
    students = (await db.execute(query)).scalars().unique().all()

    return PaginatedResponse(
        items=[serialize_with_user(s, StudentResponse) for s in students],
        total=total,
        page=page,
        page_size=page_size,
        total_pages=math.ceil(total / page_size) if total > 0 else 0,
    )


@router.post("", response_model=StudentResponse, status_code=status.HTTP_201_CREATED)
async def create_student(
    data: StudentCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Create a new student and optionally/typically provision mobile login credentials."""
    school_id = current_user.school_id if current_user.role == UserRole.SCHOOL_ADMIN else (data.school_id or current_user.school_id)
    if not school_id:
        raise HTTPException(status_code=400, detail="school_id is required")

    fields = data.model_dump()
    email = fields.pop("email", None)
    password = fields.pop("password", None)
    fields["school_id"] = school_id

    linked_user: User | None = None
    if email or password:
        if not email or not password:
            raise HTTPException(status_code=400, detail="Both email and password are required to create login credentials")
        linked_user = await create_rider_user(
            db,
            school_id=school_id,
            full_name=data.full_name,
            email=email,
            password=password,
            role=UserRole.STUDENT,
        )
        fields["user_id"] = linked_user.id

    student = Student(**fields)
    db.add(student)
    await db.commit()

    loaded = (
        await db.execute(select(Student).options(selectinload(Student.user)).where(Student.id == student.id))
    ).scalar_one()

    if loaded.user is not None:
        try:
            await sync_single_user_to_firebase(db, loaded.user)
            schedule_firebase_sync()
        except Exception:
            logger.exception("Immediate Firebase mirror failed for student %s", loaded.id)

    return serialize_with_user(loaded, StudentResponse)


@router.get("/template")
async def download_student_template(
    current_user: User = Depends(require_school_admin),
):
    """Download Excel template for Student bulk import."""
    content = build_rider_template_bytes(include_class=True)
    return Response(
        content=content,
        media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        headers={"Content-Disposition": "attachment; filename=yellowbird_students_template.xlsx"},
    )


@router.post("/upload")
async def upload_students(
    file: UploadFile = File(...),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Bulk upload students + login credentials via Excel file (.xlsx)."""
    if not (file.filename or "").lower().endswith(".xlsx"):
        raise HTTPException(status_code=400, detail="Only .xlsx files are supported")

    contents = await file.read()
    result = await parse_and_import_rider_workbook(
        db,
        file_bytes=contents,
        school_id=current_user.school_id,
        role=UserRole.STUDENT,
        include_class=True,
        create_profile_fn=lambda *, user, full_name, class_name, assigned_bus_id, assigned_route_id=None, pickup_stop_id=None: db.add(
            Student(
                school_id=user.school_id,
                user_id=user.id,
                full_name=full_name,
                class_name=class_name,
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


@router.get("/{student_id}", response_model=StudentResponse)
async def get_student(
    student_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    student = (
        await db.execute(select(Student).options(selectinload(Student.user)).where(Student.id == student_id))
    ).scalar_one_or_none()
    if not student:
        raise HTTPException(status_code=404, detail="Student not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and student.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")
    return serialize_with_user(student, StudentResponse)


@router.patch("/{student_id}", response_model=StudentResponse)
async def update_student(
    student_id: str,
    data: StudentUpdate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    student = (
        await db.execute(select(Student).options(selectinload(Student.user)).where(Student.id == student_id))
    ).scalar_one_or_none()
    if not student:
        raise HTTPException(status_code=404, detail="Student not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and student.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    fields = data.model_dump(exclude_unset=True)
    new_email = fields.pop("email", None)
    new_password = fields.pop("password", None)

    for key, value in fields.items():
        setattr(student, key, value)

    if new_email is not None or new_password is not None or "full_name" in fields:
        linked_user = await update_rider_user(
            db,
            user=student.user,
            school_id=student.school_id,
            full_name=student.full_name,
            email=new_email,
            password=new_password,
            role=UserRole.STUDENT,
        )
        if linked_user is not None:
            student.user_id = linked_user.id

    await db.commit()
    loaded = (
        await db.execute(select(Student).options(selectinload(Student.user)).where(Student.id == student.id))
    ).scalar_one()

    if loaded.user is not None:
        try:
            await sync_single_user_to_firebase(db, loaded.user)
            schedule_firebase_sync()
        except Exception:
            logger.exception("Immediate Firebase update mirror failed for student %s", loaded.id)

    return serialize_with_user(loaded, StudentResponse)


@router.delete("/{student_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_student(
    student_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    student = (
        await db.execute(select(Student).options(selectinload(Student.user)).where(Student.id == student_id))
    ).scalar_one_or_none()
    if not student:
        raise HTTPException(status_code=404, detail="Student not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and student.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    linked_user = student.user
    await db.delete(student)
    await db.flush()
    if linked_user is not None:
        await db.delete(linked_user)
    await db.commit()
    schedule_firebase_sync()
