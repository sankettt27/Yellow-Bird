"""
Driver management CRUD routes + interconnection endpoints.
"""

import math
from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, func, or_
from sqlalchemy.orm import selectinload

from app.core.database import get_db
from app.core.tenant_db import check_email_exists_globally
from app.core.firebase_sync import schedule_firebase_sync, sync_single_user_to_firebase
from app.core.route_locks import find_active_route_conflict
from app.models.driver import Driver
from app.models.user import User
from app.models.student import Student
from app.models.parent import Parent
from app.models.bus import Bus
from app.models.route import Route, RouteStop
from app.models.trip import Trip
from app.models.enums import BusStatus, DriverStatus, TripStatus, UserRole
from app.schemas import (
    DriverCreate, DriverUpdate, DriverResponse, PaginatedResponse,
    DriverRegistrationRequest, DriverConnectionsResponse, DriverStudentInfo,
)
from app.api.deps import get_current_user, require_school_admin
from app.core.security import hash_password

router = APIRouter(prefix="/drivers", tags=["Drivers"])


@router.post("", response_model=DriverResponse)
async def create_driver(
    data: DriverRegistrationRequest,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Register a new driver. Creates a User and links a Driver profile."""
    clean_email = data.email.strip().lower()
    if not clean_email or "@" not in clean_email or " " in clean_email:
        raise HTTPException(status_code=400, detail="Please enter a valid driver email")

    # Check if email exists (case-insensitive across current tenant and all other tenants)
    result = await db.execute(select(User).where(func.lower(User.email) == clean_email))
    if result.scalar_one_or_none() or await check_email_exists_globally(clean_email):
        raise HTTPException(status_code=400, detail="Email already registered")

    if data.assigned_bus_id:
        bus = await db.get(Bus, data.assigned_bus_id)
        if not bus or bus.school_id != current_user.school_id:
            raise HTTPException(status_code=400, detail="Selected bus does not belong to this school")

    # Create User
    new_user = User(
        email=clean_email,
        password_hash=hash_password(data.password),
        full_name=data.full_name.strip(),
        phone=data.phone,
        role=UserRole.DRIVER,
        school_id=current_user.school_id,
        is_active=True
    )
    db.add(new_user)
    await db.flush()

    # Create Driver profile
    new_driver = Driver(
        user_id=new_user.id,
        license_number=data.license_number,
        license_expiry=data.license_expiry,
        assigned_bus_id=data.assigned_bus_id,
        emergency_contact=data.emergency_contact
    )
    db.add(new_driver)
    await db.commit()
    await db.refresh(new_driver)

    try:
        await sync_single_user_to_firebase(db, new_user)
        schedule_firebase_sync()
    except Exception:
        pass

    # Load relationship for response
    result = await db.execute(
        select(Driver).options(selectinload(Driver.user)).where(Driver.id == new_driver.id)
    )
    return DriverResponse.model_validate(result.scalar_one())


@router.get("", response_model=PaginatedResponse)
async def list_drivers(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    search: str | None = Query(None),
    status_filter: str | None = Query(None, alias="status"),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """List drivers with search and pagination."""
    query = select(Driver).join(Driver.user).options(selectinload(Driver.user))

    if current_user.role == UserRole.SCHOOL_ADMIN:
        query = query.where(User.school_id == current_user.school_id)

    if search:
        pattern = f"%{search}%"
        query = query.where(
            or_(
                User.full_name.ilike(pattern),
                User.phone.ilike(pattern),
                User.email.ilike(pattern),
                Driver.license_number.ilike(pattern),
            )
        )

    if status_filter:
        query = query.where(Driver.status == status_filter)

    count_query = select(func.count()).select_from(query.subquery())
    total = (await db.execute(count_query)).scalar() or 0

    offset = (page - 1) * page_size
    query = query.offset(offset).limit(page_size).order_by(Driver.created_at.desc())
    result = await db.execute(query)
    drivers = result.scalars().all()

    return PaginatedResponse(
        items=[DriverResponse.model_validate(d) for d in drivers],
        total=total,
        page=page,
        page_size=page_size,
        total_pages=math.ceil(total / page_size) if total > 0 else 0,
    )


@router.get("/me", response_model=DriverResponse)
async def get_my_driver_profile(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Get the driver profile for the currently authenticated user."""
    if current_user.role != UserRole.DRIVER:
        raise HTTPException(status_code=403, detail="Not a driver")

    result = await db.execute(
        select(Driver).options(selectinload(Driver.user)).where(Driver.user_id == current_user.id)
    )
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver profile not found")
    return DriverResponse.model_validate(driver)


@router.patch("/me", response_model=DriverResponse)
async def update_my_driver_profile(
    data: DriverUpdate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Update driver-specific profile fields (license_number, emergency_contact, etc.)."""
    if current_user.role != UserRole.DRIVER:
        raise HTTPException(status_code=403, detail="Not a driver")

    result = await db.execute(
        select(Driver).options(selectinload(Driver.user)).where(Driver.user_id == current_user.id)
    )
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver profile not found")

    update_data = data.model_dump(exclude_unset=True)
    for key, value in update_data.items():
        if key in ("license_number", "license_expiry", "emergency_contact"):
            setattr(driver, key, value)

    await db.commit()
    await db.refresh(driver)
    return DriverResponse.model_validate(driver)


@router.get("/me/connections", response_model=DriverConnectionsResponse)
async def get_my_connections(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """
    Full interconnection view for a driver:
    Driver → Bus → Students → Parents + Stops
    """
    if current_user.role != UserRole.DRIVER:
        raise HTTPException(status_code=403, detail="Not a driver")

    # Get driver with bus and route
    result = await db.execute(
        select(Driver)
        .options(
            selectinload(Driver.user),
            selectinload(Driver.assigned_bus).selectinload(Bus.assigned_route),
        )
        .where(Driver.user_id == current_user.id)
    )
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver profile not found")

    bus = driver.assigned_bus
    route = bus.assigned_route if bus else None

    # Get students on this bus with parents and stops
    students_info = []
    if bus:
        result = await db.execute(
            select(Student)
            .options(
                selectinload(Student.parent).selectinload(Parent.user),
                selectinload(Student.pickup_stop),
                selectinload(Student.drop_stop),
            )
            .where(Student.assigned_bus_id == bus.id)
        )
        students = result.scalars().all()

        for s in students:
            parent = s.parent
            parent_user = parent.user if parent else None
            students_info.append(DriverStudentInfo(
                student_id=s.id,
                student_name=s.full_name,
                class_name=s.class_name,
                section=s.section,
                roll_number=s.roll_number,
                pickup_stop_name=s.pickup_stop.name if s.pickup_stop else None,
                drop_stop_name=s.drop_stop.name if s.drop_stop else None,
                parent_name=parent_user.full_name if parent_user else None,
                parent_phone=parent_user.phone if parent_user else None,
                parent_email=parent_user.email if parent_user else None,
            ))

    return DriverConnectionsResponse(
        driver_name=current_user.full_name,
        bus_number=bus.bus_number if bus else None,
        route_name=route.name if route else None,
        students=students_info,
    )


class DriverAssignmentSelectRequest(BaseModel):
    bus_id: str | None = None
    route_id: str | None = None


async def _build_driver_workspace_payload(db: AsyncSession, current_user: User) -> dict:
    result = await db.execute(
        select(Driver)
        .options(
            selectinload(Driver.user),
            selectinload(Driver.assigned_bus)
            .selectinload(Bus.assigned_route)
            .selectinload(Route.route_stops)
            .selectinload(RouteStop.stop),
        )
        .where(Driver.user_id == current_user.id)
    )
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver profile not found")

    bus = driver.assigned_bus
    if bus and bus.school_id != current_user.school_id:
        bus = None
    route = bus.assigned_route if bus else None

    active_buses_res = await db.execute(
        select(Bus)
        .options(selectinload(Bus.assigned_route))
        .where(
            Bus.school_id == current_user.school_id,
            or_(
                Bus.status == BusStatus.ACTIVE,
                Bus.id == (bus.id if bus else ""),
            ),
        )
        .order_by(Bus.bus_number.asc())
    )
    authorized_buses = []
    for b in active_buses_res.scalars().all():
        if b.status != BusStatus.ACTIVE and not (bus and b.id == bus.id and b.status == BusStatus.ON_TRIP):
            continue
        authorized_buses.append({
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

    route_stops = []
    if route and route.route_stops:
        for link in sorted(route.route_stops, key=lambda item: item.sequence_order):
            if link.stop:
                route_stops.append({
                    "stop_id": link.stop.id,
                    "name": link.stop.name,
                    "latitude": link.stop.latitude,
                    "longitude": link.stop.longitude,
                    "sequence_order": link.sequence_order,
                    "landmark": link.stop.landmark,
                })

    school_routes_res = await db.execute(
        select(Route)
        .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
        .where(Route.school_id == current_user.school_id, Route.is_active.is_(True))
        .order_by(Route.created_at.desc())
    )
    authorized_routes = []
    for r in school_routes_res.scalars().all():
        r_stops = [
            {
                "stop_id": link.stop.id,
                "name": link.stop.name,
                "latitude": link.stop.latitude,
                "longitude": link.stop.longitude,
                "sequence_order": link.sequence_order,
                "landmark": link.stop.landmark,
            }
            for link in sorted(r.route_stops or [], key=lambda item: item.sequence_order)
            if link.stop
        ]
        authorized_routes.append({
            "id": r.id,
            "name": r.name,
            "version": r.version or 1,
            "is_active": bool(r.is_active),
            "stops": r_stops,
        })

    conn_students = []
    parent_user_ids: set[str] = set()
    if bus:
        st_res = await db.execute(
            select(Student)
            .options(
                selectinload(Student.parent).selectinload(Parent.user),
                selectinload(Student.pickup_stop),
                selectinload(Student.drop_stop),
            )
            .where(Student.assigned_bus_id == bus.id)
        )
        for st in st_res.scalars().all():
            p_user = st.parent.user if st.parent else None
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

    return {
        "driver": {
            "id": driver.id,
            "user_id": current_user.id,
            "license_number": driver.license_number,
            "assigned_bus_id": bus.id if bus else None,
            "status": driver.status.value,
            "emergency_contact": driver.emergency_contact,
            "user_name": current_user.full_name,
            "user_phone": current_user.phone,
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
                "route_name": route.name if route else None,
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
                "stops": route_stops,
            }
            if route
            else None
        ),
        "authorized_buses": authorized_buses,
        "authorized_routes": authorized_routes,
        "connections": {
            "driver_name": current_user.full_name,
            "bus_number": bus.bus_number if bus else None,
            "route_name": route.name if route else None,
            "students": conn_students,
        },
        "parent_user_ids": sorted(parent_user_ids),
    }


@router.get("/workspace")
async def get_driver_workspace(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Live PostgreSQL workspace payload for Driver APK (mirrors driver_views/{uid})."""
    if current_user.role != UserRole.DRIVER:
        raise HTTPException(status_code=403, detail="Not a driver")
    return await _build_driver_workspace_payload(db, current_user)


@router.post("/select-assignment")
async def select_driver_assignment(
    payload: DriverAssignmentSelectRequest,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Simultaneously update driver's selected active bus and/or selected route in PostgreSQL & Firebase."""
    if current_user.role != UserRole.DRIVER:
        raise HTTPException(status_code=403, detail="Only drivers can select active bus/route")
    if not payload.bus_id and not payload.route_id:
        raise HTTPException(status_code=400, detail="Select an active bus or route")

    drv_res = await db.execute(select(Driver).where(Driver.user_id == current_user.id))
    driver = drv_res.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver profile not found")

    # Block bus switch while this driver already has an in-progress trip.
    my_trip_res = await db.execute(
        select(Trip).where(Trip.driver_id == driver.id, Trip.status == TripStatus.IN_PROGRESS).limit(1)
    )
    my_active_trip = my_trip_res.scalar_one_or_none()

    target_bus: Bus | None = None
    if payload.bus_id:
        if my_active_trip and my_active_trip.bus_id != payload.bus_id:
            raise HTTPException(status_code=409, detail="End the current active trip before switching buses")
        target_bus = await db.get(Bus, payload.bus_id)
        if not target_bus or target_bus.school_id != current_user.school_id:
            raise HTTPException(status_code=404, detail="Active bus not found in this school")
        if target_bus.status != BusStatus.ACTIVE and not (my_active_trip and my_active_trip.bus_id == target_bus.id):
            raise HTTPException(status_code=400, detail="Only active buses can be selected")

        other_trip_res = await db.execute(
            select(Trip)
            .where(
                Trip.bus_id == target_bus.id,
                Trip.driver_id != driver.id,
                Trip.status == TripStatus.IN_PROGRESS,
            )
            .limit(1)
        )
        if other_trip_res.scalar_one_or_none():
            raise HTTPException(status_code=409, detail="This bus is currently on an active trip with another driver")

        previous_drivers_res = await db.execute(
            select(Driver).where(Driver.assigned_bus_id == target_bus.id, Driver.id != driver.id)
        )
        for prev_drv in previous_drivers_res.scalars().all():
            prev_drv.assigned_bus_id = None

        driver.assigned_bus_id = target_bus.id
        if driver.status == DriverStatus.OFFLINE:
            driver.status = DriverStatus.AVAILABLE
    elif driver.assigned_bus_id:
        target_bus = await db.get(Bus, driver.assigned_bus_id)

    if payload.route_id:
        if not target_bus:
            raise HTTPException(status_code=400, detail="Select an active bus first")
        if my_active_trip and my_active_trip.route_id and my_active_trip.route_id != payload.route_id:
            raise HTTPException(status_code=409, detail="End the current active trip before switching routes")
        route = await db.get(Route, payload.route_id)
        if not route or not route.is_active or route.school_id != current_user.school_id:
            raise HTTPException(status_code=400, detail="Selected route is unavailable or inactive")
        conflict = await find_active_route_conflict(
            db,
            route_id=route.id,
            driver_id=driver.id,
            user_id=current_user.id,
        )
        if conflict:
            raise HTTPException(
                status_code=409,
                detail=f"This route is currently on an active trip with another driver ({conflict})",
            )
        target_bus.assigned_route_id = route.id

    await db.commit()
    schedule_firebase_sync()
    return await _build_driver_workspace_payload(db, current_user)


@router.get("/{driver_id}", response_model=DriverResponse)
async def get_driver(
    driver_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    result = await db.execute(
        select(Driver).options(selectinload(Driver.user)).where(Driver.id == driver_id)
    )
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver not found")
    return DriverResponse.model_validate(driver)


@router.get("/{driver_id}/connections", response_model=DriverConnectionsResponse)
async def get_driver_connections(
    driver_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Admin view: see all students/parents connected to a specific driver."""
    result = await db.execute(
        select(Driver)
        .options(
            selectinload(Driver.user),
            selectinload(Driver.assigned_bus).selectinload(Bus.assigned_route),
        )
        .where(Driver.id == driver_id)
    )
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver not found")

    bus = driver.assigned_bus
    route = bus.assigned_route if bus else None

    students_info = []
    if bus:
        result = await db.execute(
            select(Student)
            .options(
                selectinload(Student.parent).selectinload(Parent.user),
                selectinload(Student.pickup_stop),
                selectinload(Student.drop_stop),
            )
            .where(Student.assigned_bus_id == bus.id)
        )
        students = result.scalars().all()

        for s in students:
            parent = s.parent
            parent_user = parent.user if parent else None
            students_info.append(DriverStudentInfo(
                student_id=s.id,
                student_name=s.full_name,
                class_name=s.class_name,
                section=s.section,
                roll_number=s.roll_number,
                pickup_stop_name=s.pickup_stop.name if s.pickup_stop else None,
                drop_stop_name=s.drop_stop.name if s.drop_stop else None,
                parent_name=parent_user.full_name if parent_user else None,
                parent_phone=parent_user.phone if parent_user else None,
                parent_email=parent_user.email if parent_user else None,
            ))

    return DriverConnectionsResponse(
        driver_name=driver.user.full_name,
        bus_number=bus.bus_number if bus else None,
        route_name=route.name if route else None,
        students=students_info,
    )


@router.patch("/{driver_id}", response_model=DriverResponse)
async def update_driver(
    driver_id: str,
    data: DriverUpdate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    result = await db.execute(
        select(Driver).options(selectinload(Driver.user)).where(Driver.id == driver_id)
    )
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and driver.user and driver.user.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    update_data = data.model_dump(exclude_unset=True)
    for key, value in update_data.items():
        setattr(driver, key, value)

    await db.commit()
    await db.refresh(driver)
    if driver.user:
        try:
            await sync_single_user_to_firebase(db, driver.user)
            schedule_firebase_sync()
        except Exception:
            pass
    return DriverResponse.model_validate(driver)


@router.delete("/{driver_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_driver(
    driver_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Delete a driver profile and its linked user login account."""
    result = await db.execute(
        select(Driver).options(selectinload(Driver.user)).where(Driver.id == driver_id)
    )
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(status_code=404, detail="Driver not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and driver.user and driver.user.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    linked_user = driver.user
    await db.delete(driver)
    await db.flush()
    if linked_user is not None:
        await db.delete(linked_user)
    await db.commit()
    schedule_firebase_sync()
