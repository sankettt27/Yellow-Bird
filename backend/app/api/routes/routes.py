"""
Routes and Bus Stops management CRUD routes.
"""

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, func, or_
from sqlalchemy.orm import selectinload

from app.core.database import get_db
from app.core.firebase_bridge import firestore_commit_writes
from app.core.firebase_sync import schedule_firebase_sync, sync_route_update_to_firebase
from app.core.geocoding import nearby_nashik_landmarks, reverse_geocode, search_nashik_landmarks
from app.models.bus import Bus
from app.models.driver import Driver
from app.models.route import Route, BusStop, RouteStop
from app.models.trip import Trip
from app.models.user import User
from app.models.enums import UserRole, RouteStatus, TripStatus
from app.schemas import (
    AdminRouteWithStopsCreate,
    RouteCreate, RouteUpdate, RouteResponse,
    BusStopCreate, BusStopUpdate, BusStopResponse,
    RouteStopCreate, RouteStopResponse, PaginatedResponse
)
from app.api.deps import get_current_user, require_school_admin
from app.api.routes.driver_routes import _calculate_and_store_route

router = APIRouter(prefix="/routes", tags=["Routes & Bus Stops"])


# ─── Routes CRUD ──────────────────────────────────────────
@router.get("", response_model=PaginatedResponse)
async def list_routes(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    search: str | None = Query(None),
    is_active: bool | None = Query(None),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    query = select(Route)
    if current_user.role == UserRole.SCHOOL_ADMIN:
        query = query.where(Route.school_id == current_user.school_id)

    if search:
        query = query.where(Route.name.ilike(f"%{search}%"))

    if is_active is not None:
        query = query.where(Route.is_active == is_active)

    count_query = select(func.count()).select_from(query.subquery())
    total = (await db.execute(count_query)).scalar() or 0

    offset = (page - 1) * page_size
    query = query.offset(offset).limit(page_size).order_by(Route.created_at.desc())
    result = await db.execute(query)
    routes = result.scalars().all()

    import math
    return PaginatedResponse(
        items=[RouteResponse.model_validate(r) for r in routes],
        total=total,
        page=page,
        page_size=page_size,
        total_pages=math.ceil(total / page_size) if total > 0 else 0,
    )


@router.post("", response_model=RouteResponse, status_code=status.HTTP_201_CREATED)
async def create_route(
    data: RouteCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    if current_user.role == UserRole.SCHOOL_ADMIN:
        data = data.model_copy(update={"school_id": current_user.school_id})

    route = Route(**data.model_dump())
    db.add(route)
    await db.commit()
    await db.refresh(route)
    schedule_firebase_sync()
    return RouteResponse.model_validate(route)


@router.post("/with-stops", response_model=RouteResponse, status_code=status.HTTP_201_CREATED)
async def create_route_with_stops(
    data: AdminRouteWithStopsCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    """Create an active route with ordered manual stops configured in the Admin portal."""
    school_id = (
        current_user.school_id
        if current_user.role == UserRole.SCHOOL_ADMIN
        else (data.school_id or current_user.school_id)
    )
    if not school_id:
        raise HTTPException(status_code=400, detail="School ID is required to create a route")

    route = Route(
        name=data.name.strip(),
        description=data.description,
        estimated_duration_mins=data.estimated_duration_mins,
        estimated_distance_km=data.estimated_distance_km,
        school_id=school_id,
        created_by=current_user.id,
        status=RouteStatus.ACTIVE,
        is_active=True,
        version=1,
    )
    db.add(route)
    await db.flush()

    for sequence, point in enumerate(data.stops, start=1):
        stop = BusStop(
            name=point.name.strip(),
            latitude=point.latitude,
            longitude=point.longitude,
            address=point.address,
            school_id=school_id,
            created_by=current_user.id,
        )
        db.add(stop)
        await db.flush()
        db.add(RouteStop(route=route, stop=stop, sequence_order=sequence))

    await db.flush()
    await _calculate_and_store_route(db, route)
    await db.commit()
    await db.refresh(route)
    schedule_firebase_sync()
    return RouteResponse.model_validate(route)


@router.get("/campus-overview")
async def get_campus_overview(
    school_id: str | None = Query(None),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """
    Live school-wide overview of buses, their current assigned routes, and ordered stops
    for Student, Staff, Operator, and Admin clients.
    """
    target_school_id = current_user.school_id or school_id
    bus_query = (
        select(Bus)
        .options(
            selectinload(Bus.assigned_route)
            .selectinload(Route.route_stops)
            .selectinload(RouteStop.stop),
            selectinload(Bus.assigned_driver).selectinload(Driver.user),
        )
        .order_by(Bus.bus_number.asc())
    )
    route_query = (
        select(Route)
        .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
        .where(Route.is_active.is_(True))
        .order_by(Route.created_at.desc())
    )
    if target_school_id:
        bus_query = bus_query.where(Bus.school_id == target_school_id)
        route_query = route_query.where(Route.school_id == target_school_id)

    buses = (await db.execute(bus_query)).scalars().all()
    routes = (await db.execute(route_query)).scalars().all()

    def _serialize_stops(route: Route | None) -> list[dict]:
        if not route or not route.route_stops:
            return []
        items: list[dict] = []
        for rs in sorted(route.route_stops, key=lambda x: x.sequence_order):
            if rs.stop:
                items.append({
                    "stop_id": rs.stop.id,
                    "name": rs.stop.name,
                    "latitude": rs.stop.latitude,
                    "longitude": rs.stop.longitude,
                    "sequence_order": rs.sequence_order,
                    "landmark": rs.stop.landmark,
                })
        return items

    serialized_buses = []
    for b in buses:
        r = b.assigned_route
        drv_user = b.assigned_driver.user if b.assigned_driver else None
        serialized_buses.append({
            "bus_id": b.id,
            "bus_number": b.bus_number,
            "registration_number": b.registration_number,
            "school_id": b.school_id,
            "status": b.status.value if hasattr(b.status, "value") else str(b.status),
            "assigned_route_id": b.assigned_route_id,
            "assigned_route_name": r.name if r else None,
            "route_version": r.version if r else 1,
            "route_geometry": r.route_geometry if r else None,
            "driver_name": drv_user.full_name if drv_user else None,
            "stops": _serialize_stops(r),
        })

    serialized_routes = [
        {
            "id": r.id,
            "school_id": r.school_id,
            "name": r.name,
            "version": r.version or 1,
            "is_active": bool(r.is_active),
            "route_geometry": r.route_geometry,
            "stops": _serialize_stops(r),
        }
        for r in routes
    ]

    return {
        "school_id": target_school_id,
        "buses": serialized_buses,
        "routes": serialized_routes,
    }


@router.get("/landmarks/search")
async def search_landmarks(
    q: str = Query(..., min_length=1, max_length=120),
    current_user: User = Depends(get_current_user),
):
    """Search landmarks with Nashik City & District priority bounding."""
    return await search_nashik_landmarks(q)


@router.get("/landmarks/reverse")
async def reverse_landmark_lookup(
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
    current_user: User = Depends(get_current_user),
):
    """Suggest the nearest landmark/locality name for manual map coordinates."""
    return await reverse_geocode(lat, lng)


@router.get("/landmarks/nearby")
async def nearby_landmarks_lookup(
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
    current_user: User = Depends(get_current_user),
):
    """Return nearby real Google Places landmarks around manual map coordinates."""
    return await nearby_nashik_landmarks(lat, lng)


@router.patch("/{route_id}", response_model=RouteResponse)
async def update_route(
    route_id: str,
    data: RouteUpdate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    result = await db.execute(select(Route).where(Route.id == route_id))
    route = result.scalar_one_or_none()
    if not route:
        raise HTTPException(status_code=404, detail="Route not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and route.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    for key, value in data.model_dump(exclude_unset=True).items():
        setattr(route, key, value)
    route.version = (route.version or 1) + 1

    await db.commit()
    await db.refresh(route)
    await sync_route_update_to_firebase(db, route.id)
    schedule_firebase_sync()
    try:
        from app.websockets.manager import manager

        affected_buses = (
            await db.execute(select(Bus).where(Bus.assigned_route_id == route.id))
        ).scalars().all()
        for b in affected_buses:
            await manager.broadcast_event(
                bus_id=b.id,
                event_type="ROUTE_UPDATED",
                payload={
                    "message": "Route updated by administrator.",
                    "route_id": route.id,
                    "route_name": route.name,
                    "version": route.version,
                },
            )
    except Exception:
        pass
    return RouteResponse.model_validate(route)


@router.delete("/{route_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_route(
    route_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    result = await db.execute(select(Route).where(Route.id == route_id))
    route = result.scalar_one_or_none()
    if not route:
        raise HTTPException(status_code=404, detail="Route not found")
    if current_user.role == UserRole.SCHOOL_ADMIN and route.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")
    assigned_buses = (await db.execute(select(Bus).where(Bus.assigned_route_id == route_id))).scalars().all()
    for b in assigned_buses:
        b.assigned_route_id = None
    await db.delete(route)
    await db.commit()
    try:
        await firestore_commit_writes(deletes=[("routes", route_id)])
    except Exception:
        pass
    schedule_firebase_sync()


@router.get("/{route_id}/stops", response_model=list[RouteStopResponse])
async def list_route_stops(
    route_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Get all stops for a specific route, ordered by sequence_order."""
    result = await db.execute(
        select(RouteStop)
        .options(selectinload(RouteStop.stop))
        .where(RouteStop.route_id == route_id)
        .order_by(RouteStop.sequence_order.asc())
    )
    return [RouteStopResponse.model_validate(rs) for rs in result.scalars().all()]


# ─── Bus Stops ─────────────────────────────────────────────
@router.get("/stops/all", response_model=list[BusStopResponse])
async def list_all_stops(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    query = select(BusStop)
    if current_user.role == UserRole.SCHOOL_ADMIN:
        query = query.where(BusStop.school_id == current_user.school_id)
    result = await db.execute(query.order_by(BusStop.name.asc()))
    stops = result.scalars().all()
    return [BusStopResponse.model_validate(s) for s in stops]


@router.post("/stops", response_model=BusStopResponse, status_code=status.HTTP_201_CREATED)
async def create_stop(
    data: BusStopCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_school_admin),
):
    if current_user.role == UserRole.SCHOOL_ADMIN:
        data = data.model_copy(update={"school_id": current_user.school_id})

    stop = BusStop(**data.model_dump())
    db.add(stop)
    await db.flush()
    return BusStopResponse.model_validate(stop)
