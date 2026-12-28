"""
GPS Tracking routes — WebSocket endpoints for driver GPS and subscriber connections,
plus REST endpoints for trip management.
"""

from datetime import datetime, timezone
from typing import Optional
import uuid
from fastapi import APIRouter, Depends, HTTPException, Query, WebSocket, WebSocketDisconnect
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import and_, delete, desc, func, or_, select
from sqlalchemy.orm import selectinload

from app.core.database import get_db
from app.core.tenant_db import current_tenant_schema, open_tenant_session, resolve_tenant_for_user_id
from app.core.security import decode_access_token
from app.core.firebase_bridge import (
    firestore_commit_writes,
    firestore_list_collection,
    firestore_merge_fields,
    is_firebase_configured,
    read_rtdb_bus_history,
    read_rtdb_live_buses,
    send_fcm_push,
    sync_bus_status_to_firestore,
    sync_live_bus_to_firebase,
)
from app.models import Trip, Bus, Driver, TripLocation, DeviceToken
from app.models.enums import TripStatus, TripType, BusStatus, DriverStatus, UserRole
from app.schemas import TripCreate, TripResponse, LocationUpdate, PaginatedResponse
from app.api.deps import get_current_user
from app.models.user import User
from app.models.student import Student
from app.models.staff import Staff
from app.models.parent import Parent
from app.models.route import Route, RouteProgress, RouteStop
from app.core.route_locks import find_active_route_conflict
from app.core.routing import haversine_distance
from app.websockets.manager import manager
from app.models.notification import Notification
from app.models.enums import NotificationType

router = APIRouter(prefix="/tracking", tags=["GPS Tracking"])


def _calculate_trip_age_hours(started_at: datetime | None) -> float:
    if not started_at:
        return 999.0
    now = datetime.now(timezone.utc)
    started = started_at if started_at.tzinfo is not None else started_at.replace(tzinfo=timezone.utc)
    return (now - started).total_seconds() / 3600


async def _dispatch_parent_push(
    db: AsyncSession,
    user_ids: list[str],
    title: str,
    body: str,
    event_type: str,
    bus_id: str,
    trip_id: str,
) -> None:
    """Send FCM push notifications to registered parent devices and prune dead tokens."""
    if not user_ids:
        return
    tok_res = await db.execute(
        select(DeviceToken.fcm_token).where(DeviceToken.user_id.in_(set(user_ids)))
    )
    tokens = [row[0] for row in tok_res.all() if row[0]]
    if not tokens:
        return
    stale = await send_fcm_push(
        tokens=tokens,
        title=title,
        body=body,
        data={
            "event_type": event_type,
            "bus_id": bus_id,
            "trip_id": trip_id,
            "route": "/parent/tracking",
        },
    )
    if stale:
        await db.execute(delete(DeviceToken).where(DeviceToken.fcm_token.in_(stale)))
        await db.commit()


async def _emit_rider_trip_alerts(
    db: AsyncSession,
    bus: Bus,
    trip_id: str | None,
    notif_type: NotificationType,
    title: str,
    message: str,
    stop_filter_name: str | None = None,
    route_id: str | None = None,
    route_name: str | None = None,
) -> None:
    """Create PostgreSQL + Firestore `notifications` + FCM push alerts for Students, Staff, and Parents."""
    effective_route_id = route_id or bus.assigned_route_id
    resolved_route_name = route_name
    if effective_route_id and not resolved_route_name:
        route_obj = await db.get(Route, effective_route_id)
        if route_obj:
            resolved_route_name = route_obj.name

    if effective_route_id:
        stu_filter = or_(
            Student.assigned_route_id == effective_route_id,
            and_(
                Student.assigned_bus_id == bus.id,
                Student.assigned_route_id.is_(None),
            ),
        )
        staff_filter = or_(
            Staff.assigned_route_id == effective_route_id,
            and_(
                Staff.assigned_bus_id == bus.id,
                Staff.assigned_route_id.is_(None),
            ),
        )
    else:
        stu_filter = Student.assigned_bus_id == bus.id
        staff_filter = Staff.assigned_bus_id == bus.id

    stu_rows = (
        await db.execute(
            select(Student)
            .where(stu_filter)
            .options(
                selectinload(Student.parent),
                selectinload(Student.pickup_stop),
                selectinload(Student.drop_stop),
            )
        )
    ).scalars().all()
    staff_rows = (
        await db.execute(
            select(Staff)
            .where(staff_filter)
            .options(selectinload(Staff.pickup_stop))
        )
    ).scalars().all()

    normalized_stop = stop_filter_name.strip().lower() if stop_filter_name else None
    recipient_ids: set[str] = set()

    for st in stu_rows:
        if normalized_stop is not None:
            p_name = st.pickup_stop.name.strip().lower() if st.pickup_stop and st.pickup_stop.name else ""
            d_name = st.drop_stop.name.strip().lower() if st.drop_stop and st.drop_stop.name else ""
            if normalized_stop not in (p_name, d_name):
                continue
        if st.user_id:
            recipient_ids.add(st.user_id)
        if st.parent and st.parent.user_id:
            recipient_ids.add(st.parent.user_id)

    for sf in staff_rows:
        if normalized_stop is not None:
            s_name = sf.pickup_stop.name.strip().lower() if sf.pickup_stop and sf.pickup_stop.name else ""
            if s_name != normalized_stop:
                continue
        if sf.user_id:
            recipient_ids.add(sf.user_id)

    if not recipient_ids:
        return

    active_users = (
        await db.execute(
            select(User.id).where(User.id.in_(recipient_ids), User.is_active.is_(True))
        )
    ).scalars().all()
    if not active_users:
        return

    now_dt = datetime.now(timezone.utc)
    now_iso = now_dt.isoformat()
    now_ms = int(now_dt.timestamp() * 1000)

    created_notifs: list[Notification] = []
    fs_upserts: list[tuple[str, str, dict[str, object]]] = []
    push_user_ids: list[str] = []

    for uid in active_users:
        if trip_id:
            dup_query = select(Notification.id).where(
                Notification.user_id == uid,
                Notification.trip_id == trip_id,
                Notification.type == notif_type,
            )
            if notif_type == NotificationType.BUS_NEAR_STOP:
                dup_query = dup_query.where(Notification.title == title)
            if (await db.execute(dup_query)).scalar_one_or_none():
                continue

        nid = str(uuid.uuid4())
        notif = Notification(
            id=nid,
            school_id=bus.school_id,
            user_id=uid,
            trip_id=trip_id,
            title=title,
            message=message,
            type=notif_type,
            is_read=False,
        )
        db.add(notif)
        created_notifs.append(notif)
        push_user_ids.append(uid)
        fs_upserts.append((
            "notifications",
            nid,
            {
                "id": nid,
                "user_id": uid,
                "school_id": bus.school_id,
                "bus_id": bus.id,
                "route_id": effective_route_id,
                "route_name": resolved_route_name,
                "trip_id": trip_id,
                "title": title,
                "message": message,
                "type": notif_type.value,
                "is_read": False,
                "created_at": now_iso,
                "created_at_ms": now_ms,
            },
        ))

    if not created_notifs:
        return

    await db.commit()
    if is_firebase_configured() and fs_upserts:
        try:
            await firestore_commit_writes(upserts=fs_upserts)
        except Exception:
            pass
    try:
        await _dispatch_parent_push(
            db=db,
            user_ids=push_user_ids,
            title=title,
            body=message,
            event_type=notif_type.value.upper(),
            bus_id=bus.id,
            trip_id=trip_id or "",
        )
    except Exception:
        pass


_second_stop_alerted_trips: set[tuple[str, str, str]] = set()


def _is_home_to_college_trip(direction: str | None, trip: Trip | None) -> bool:
    """Return True when the active trip runs in the Home-to-College (pickup) direction."""
    if direction and direction.strip():
        return direction.strip().upper() == "HOME_TO_COLLEGE"
    if trip is not None:
        return trip.trip_type != TripType.DROP
    return False


def _has_covered_second_stop(
    ordered_stop_names: list[str],
    current_stop_name: str | None,
    upcoming_stop_name: str | None,
) -> bool:
    """Return True once a route has at least 2 stops and the bus has reached/covered stop #2."""
    norm_stops = [s.strip().lower() for s in ordered_stop_names if s and s.strip()]
    if len(norm_stops) < 2:
        return False

    curr = (current_stop_name or "").strip().lower()
    up = (upcoming_stop_name or "").strip().lower()
    if not curr and not up:
        return False
    # Ignore trip start or approaching/departing stop #1 before stop #2 is reached.
    if not curr and up == norm_stops[0]:
        return False
    if curr == norm_stops[0] and up == norm_stops[1]:
        return False

    if curr and curr in norm_stops[1:]:
        return True
    if up and up in norm_stops[2:]:
        return True
    return False


async def _maybe_emit_second_stop_route_alert(
    db: AsyncSession,
    *,
    bus: Bus,
    trip_id: str | None,
    trip: Trip | None,
    route_id: str | None,
    route_name: str | None,
    direction: str | None,
    current_stop_name: str | None,
    upcoming_stop_name: str | None,
) -> None:
    """Alert all Students and Staff on the assigned route once stop #2 is covered on Home-to-College."""
    if not trip_id or not route_id:
        return
    if not _is_home_to_college_trip(direction, trip):
        return
    if not current_stop_name and not upcoming_stop_name:
        return

    cache_key = (current_tenant_schema.get() or "public", bus.school_id, trip_id)
    if cache_key in _second_stop_alerted_trips:
        return

    stops_rows = (
        await db.execute(
            select(RouteStop)
            .options(selectinload(RouteStop.stop))
            .where(RouteStop.route_id == route_id)
            .order_by(RouteStop.sequence_order.asc())
        )
    ).scalars().all()
    ordered_names = [rs.stop.name for rs in stops_rows if rs.stop and rs.stop.name]
    if not _has_covered_second_stop(ordered_names, current_stop_name, upcoming_stop_name):
        return

    second_stop_name = ordered_names[1]
    resolved_route_name = route_name
    if not resolved_route_name:
        route_row = await db.get(Route, route_id)
        if route_row:
            resolved_route_name = route_row.name

    await _emit_rider_trip_alerts(
        db=db,
        bus=bus,
        trip_id=trip_id,
        notif_type=NotificationType.BUS_NEAR_STOP,
        title=f"Bus {bus.bus_number} covered {second_stop_name}",
        message=(
            f"Bus {bus.bus_number} has covered 2nd stop ({second_stop_name}) on {resolved_route_name}."
            if resolved_route_name
            else f"Bus {bus.bus_number} has covered 2nd stop ({second_stop_name}) on your route."
        ),
        route_id=route_id,
        route_name=resolved_route_name,
    )
    _second_stop_alerted_trips.add(cache_key)


# ─── REST: Trip Lifecycle ────────────────────────────────────

@router.post("/trips/start", response_model=TripResponse)
async def start_trip(
    data: TripCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Start a new trip — sets bus and driver to ON_TRIP status.
    If driver already has an active trip, returns the existing one.
    Auto-completes stale trips older than 12 hours."""

    driver = await db.get(Driver, data.driver_id)
    bus = await db.get(Bus, data.bus_id)
    if not driver or not bus or driver.assigned_bus_id != bus.id:
        raise HTTPException(400, "Select the driver assigned to this bus")
    if current_user.role == UserRole.DRIVER:
        if driver.user_id != current_user.id or bus.school_id != current_user.school_id:
            raise HTTPException(403, "Bus is not assigned to this driver")
    elif current_user.role != UserRole.SUPER_ADMIN and not (
        current_user.role == UserRole.SCHOOL_ADMIN and current_user.school_id == bus.school_id
    ):
        raise HTTPException(403, "Trip start is restricted to the assigned driver or school admin")

    # ─── Guard: check for existing active trip for this driver ─────────────
    existing_result = await db.execute(
        select(Trip)
        .where(
            Trip.driver_id == data.driver_id,
            Trip.status == TripStatus.IN_PROGRESS,
        )
        .order_by(Trip.started_at.desc())
    )
    existing_trips = existing_result.scalars().all()

    if existing_trips:
        # If multiple duplicate active trips exist from past runs, auto-complete older ones
        for extra in existing_trips[1:]:
            extra.status = TripStatus.COMPLETED
            extra.ended_at = datetime.now(timezone.utc)

        latest_trip = existing_trips[0]
        age_hours = _calculate_trip_age_hours(latest_trip.started_at)
        if age_hours < 12:
            # Active trip is fresh — return it (prevents duplicates)
            await db.commit()
            return TripResponse.model_validate(latest_trip)
        else:
            # Stale trip (>12h) — auto-complete it before starting a new one
            latest_trip.status = TripStatus.COMPLETED
            latest_trip.ended_at = datetime.now(timezone.utc)
            await db.flush()
    # ──────────────────────────────────────────────────────────────────────

    effective_route_id = data.route_id or bus.assigned_route_id
    if data.route_id:
        route_obj = await db.get(Route, data.route_id)
        if not route_obj or not route_obj.is_active or route_obj.school_id != bus.school_id:
            raise HTTPException(400, "Selected route is unavailable or inactive")
    if effective_route_id:
        conflict = await find_active_route_conflict(
            db,
            route_id=effective_route_id,
            driver_id=driver.id,
            user_id=driver.user_id,
        )
        if conflict:
            raise HTTPException(
                409,
                f"This route is already on an active trip with another driver ({conflict})",
            )
        bus.assigned_route_id = effective_route_id

    # Create trip
    trip = Trip(
        bus_id=data.bus_id,
        driver_id=data.driver_id,
        route_id=effective_route_id,
        trip_type=data.trip_type,
        status=TripStatus.IN_PROGRESS,
        started_at=datetime.now(timezone.utc),
    )
    db.add(trip)

    await db.flush()
    bus.status = BusStatus.ON_TRIP
    driver.status = DriverStatus.ON_TRIP

    # Initialize Route Progress if bus has an assigned route
    if effective_route_id:
        progress = RouteProgress(
            trip_id=trip.id,
            route_id=effective_route_id,
            current_stop_index=0,
            completed_stops=[],
            status="in_progress"
        )
        db.add(progress)

    await db.flush()

    # ─── Create DB notifications for all parents of students on this bus ─────
    parent_user_ids: list[str] = []
    if bus:
        students_result = await db.execute(
            select(Student)
            .where(Student.assigned_bus_id == data.bus_id)
            .options(selectinload(Student.parent).selectinload(Parent.user))
        )
        students = students_result.scalars().all()

        bus_number = bus.bus_number
        driver_name = current_user.full_name or "Your driver"

        for student in students:
            if student.parent and student.parent.user_id:
                parent_user_ids.append(student.parent.user_id)
                notif = Notification(
                    school_id=bus.school_id,
                    user_id=student.parent.user_id,
                    trip_id=trip.id,
                    title=f"🚌 Bus {bus_number} has started!",
                    message=(
                        f"The bus for {student.full_name} has started its trip. "
                        f"Driver: {driver_name}. You will be notified when it is near."
                    ),
                    type=NotificationType.TRIP_STARTED,
                    is_read=False,
                )
                db.add(notif)
    # ─────────────────────────────────────────────────────────────────────────

    # Broadcast trip started to any listening parents
    await manager.broadcast_event(
        bus_id=data.bus_id,
        event_type="TRIP_STARTED",
        payload={
            "trip_id": trip.id,
            "bus_number": bus.bus_number if bus else "Unknown",
            "driver_name": current_user.full_name,
            "message": f"Bus {bus.bus_number if bus else ''} has started its trip!"
        }
    )

    await db.commit()
    started_route_name: str | None = None
    if effective_route_id:
        r_obj = await db.get(Route, effective_route_id)
        if r_obj:
            started_route_name = r_obj.name
    await _emit_rider_trip_alerts(
        db=db,
        bus=bus,
        trip_id=trip.id,
        notif_type=NotificationType.TRIP_STARTED,
        title=f"Bus {bus.bus_number} started",
        message=(
            f"Driver {current_user.full_name or 'assigned'} has started the trip on {started_route_name}."
            if started_route_name
            else f"Driver {current_user.full_name or 'assigned'} has started the trip."
        ),
        route_id=effective_route_id,
        route_name=started_route_name,
    )
    await sync_bus_status_to_firestore(
        bus_id=data.bus_id,
        status="in_progress",
        trip_id=trip.id,
        event_type="TRIP_STARTED",
        message=f"Bus {bus.bus_number if bus else ''} has started its trip!",
    )
    if bus:
        await _dispatch_parent_push(
            db=db,
            user_ids=parent_user_ids,
            title=f"Bus {bus.bus_number} started",
            body=f"Driver {current_user.full_name or 'assigned'} has started the trip. Tap to track live.",
            event_type="TRIP_STARTED",
            bus_id=data.bus_id,
            trip_id=trip.id,
        )
    return TripResponse.model_validate(trip)


@router.post("/trips/{trip_id}/end", response_model=TripResponse)
async def end_trip(
    trip_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """End an active trip — resets bus and driver status."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(status_code=404, detail="Trip not found")

    trip.status = TripStatus.COMPLETED
    trip.ended_at = datetime.now(timezone.utc)
    await _backfill_trip_locations_from_rtdb(db, trip)

    # Reset bus status
    bus_result = await db.execute(select(Bus).where(Bus.id == trip.bus_id))
    bus = bus_result.scalar_one_or_none()
    if bus:
        bus.status = BusStatus.ACTIVE
        bus.current_speed = 0.0

    # Reset driver status
    driver_result = await db.execute(select(Driver).where(Driver.id == trip.driver_id))
    driver = driver_result.scalar_one_or_none()
    if driver:
        driver.status = DriverStatus.AVAILABLE

    # Clear live location cache so admin/parent don't see stale data
    manager.clear_location(trip.bus_id)

    await db.flush()

    # ─── Create DB notifications for all parents of students on this bus ─────
    parent_user_ids: list[str] = []
    if bus:
        students_result = await db.execute(
            select(Student)
            .where(Student.assigned_bus_id == trip.bus_id)
            .options(selectinload(Student.parent))
        )
        students = students_result.scalars().all()

        for student in students:
            if student.parent and student.parent.user_id:
                parent_user_ids.append(student.parent.user_id)
                notif = Notification(
                    school_id=bus.school_id,
                    user_id=student.parent.user_id,
                    trip_id=trip.id,
                    title=f"🏁 Bus {bus.bus_number} trip completed",
                    message=(
                        f"The bus for {student.full_name} has completed its trip. "
                        "Your child should be home soon!"
                    ),
                    type=NotificationType.TRIP_ENDED,
                    is_read=False,
                )
                db.add(notif)
    # ─────────────────────────────────────────────────────────────────────────

    # Broadcast trip ended to any listening parents
    await manager.broadcast_event(
        bus_id=trip.bus_id,
        event_type="TRIP_ENDED",
        payload={
            "trip_id": trip.id,
            "message": "The bus trip has been completed."
        }
    )

    await db.commit()
    if bus:
        await _emit_rider_trip_alerts(
            db=db,
            bus=bus,
            trip_id=trip.id,
            notif_type=NotificationType.TRIP_ENDED,
            title=f"Bus {bus.bus_number} trip completed",
            message="The bus trip has ended.",
            route_id=trip.route_id or bus.assigned_route_id,
        )
    await sync_bus_status_to_firestore(
        bus_id=trip.bus_id,
        status="completed",
        trip_id=trip.id,
        event_type="TRIP_ENDED",
        message="The bus trip has been completed.",
    )
    if bus:
        await _dispatch_parent_push(
            db=db,
            user_ids=parent_user_ids,
            title=f"Bus {bus.bus_number} trip completed",
            body="The school bus trip has been completed.",
            event_type="TRIP_ENDED",
            bus_id=trip.bus_id,
            trip_id=trip.id,
        )
    return TripResponse.model_validate(trip)


@router.get("/trips/my-active")
async def get_my_active_trip(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Get the current driver's active (in-progress) trip, if any.
    Called by driver frontend on app startup to restore trip state."""
    # Find driver profile for this user
    driver_result = await db.execute(
        select(Driver).where(Driver.user_id == current_user.id)
    )
    driver = driver_result.scalar_one_or_none()
    if not driver:
        return None

    result = await db.execute(
        select(Trip)
        .where(
            Trip.driver_id == driver.id,
            Trip.status == TripStatus.IN_PROGRESS,
        )
        .order_by(Trip.started_at.desc())
    )
    active_trips = result.scalars().all()
    if not active_trips:
        return None

    # Clean up duplicate active trips from past tests
    if len(active_trips) > 1:
        for extra in active_trips[1:]:
            extra.status = TripStatus.COMPLETED
            extra.ended_at = datetime.now(timezone.utc)
        await db.commit()

    latest_trip = active_trips[0]
    # Check age: if older than 12h, it's stale and should be completed
    age_hours = _calculate_trip_age_hours(latest_trip.started_at)
    if age_hours >= 12:
        latest_trip.status = TripStatus.COMPLETED
        latest_trip.ended_at = datetime.now(timezone.utc)
        await db.commit()
        return None

    return TripResponse.model_validate(latest_trip)


class ActiveTripFeedItem(TripResponse):
    bus_number: str | None = None
    school_id: str | None = None
    driver_user_id: str | None = None
    route_name: str | None = None
    direction: str | None = None
    upcoming_stop_name: str | None = None
    latitude: float | None = None
    longitude: float | None = None
    speed_kmh: float = 0.0


@router.get("/trips/active", response_model=list[ActiveTripFeedItem])
async def get_active_trips(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """
    Get all currently active (in-progress, <12h old) trips for the caller's school,
    combining PostgreSQL `Trip` records with live Firebase `live_buses` snapshots so
    Student/Staff portals always reflect newly started trips even if one channel lags.
    """
    query = (
        select(Trip)
        .join(Bus, Trip.bus_id == Bus.id)
        .options(
            selectinload(Trip.bus),
            selectinload(Trip.route),
            selectinload(Trip.driver),
        )
        .where(Trip.status == TripStatus.IN_PROGRESS)
    )
    if current_user.role != UserRole.SUPER_ADMIN and current_user.school_id:
        query = query.where(Bus.school_id == current_user.school_id)

    result = await db.execute(query.order_by(Trip.started_at.desc().nullslast()))
    trips = result.scalars().all()

    items_by_bus: dict[str, ActiveTripFeedItem] = {}
    for t in trips:
        if _calculate_trip_age_hours(t.started_at) >= 12.0:
            continue
        direction = (
            "COLLEGE_TO_HOME"
            if t.trip_type in (TripType.DROP, TripType.EVENING)
            else "HOME_TO_COLLEGE"
        )
        items_by_bus[t.bus_id] = ActiveTripFeedItem(
            id=t.id,
            bus_id=t.bus_id,
            driver_id=t.driver_id,
            route_id=t.route_id,
            status=t.status,
            trip_type=t.trip_type,
            started_at=t.started_at,
            ended_at=t.ended_at,
            distance_km=t.distance_km,
            avg_speed_kmh=t.avg_speed_kmh,
            created_at=t.created_at,
            bus_number=t.bus.bus_number if t.bus else None,
            school_id=t.bus.school_id if t.bus else current_user.school_id,
            driver_user_id=t.driver.user_id if t.driver else None,
            route_name=t.route.name if t.route else None,
            direction=direction,
            latitude=t.bus.current_latitude if t.bus else None,
            longitude=t.bus.current_longitude if t.bus else None,
            speed_kmh=float(t.bus.current_speed or 0.0) if t.bus else 0.0,
        )

    # Supplement with Firestore `live_buses` in case a client started a trip before DB mirror finished.
    fs_docs = await firestore_list_collection("live_buses", page_size=200)
    stale_cutoff_ms = int(datetime.now(timezone.utc).timestamp() * 1000) - (12 * 3600 * 1000)
    for raw in fs_docs:
        bus_id = str(raw.get("bus_id") or raw.get("_doc_id") or "").strip()
        if not bus_id:
            continue
        doc_school_id = raw.get("school_id")
        if (
            current_user.role != UserRole.SUPER_ADMIN
            and current_user.school_id
            and doc_school_id
            and doc_school_id != current_user.school_id
        ):
            continue
        status_val = str(raw.get("status") or "").lower()
        event_val = str(raw.get("event_type") or "").upper()
        svc_val = str(raw.get("service_state") or "").lower()
        is_ended_doc = status_val == "completed" or event_val == "TRIP_ENDED" or svc_val == "stopped"
        if is_ended_doc or (status_val != "in_progress" and svc_val != "active"):
            continue
        try:
            upd_ms = int(raw.get("updated_at_ms") or raw.get("heartbeat_at_ms") or 0)
        except (TypeError, ValueError):
            upd_ms = 0
        if upd_ms and upd_ms < stale_cutoff_ms:
            continue
        if bus_id in items_by_bus:
            existing = items_by_bus[bus_id]
            existing.upcoming_stop_name = raw.get("upcoming_stop_name") or existing.upcoming_stop_name
            if isinstance(raw.get("latitude"), (int, float)) and isinstance(raw.get("longitude"), (int, float)):
                existing.latitude = float(raw["latitude"])
                existing.longitude = float(raw["longitude"])
            continue
        trip_id = str(raw.get("trip_id") or bus_id)
        started_dt = (
            datetime.fromtimestamp(upd_ms / 1000.0, tz=timezone.utc)
            if upd_ms > 0
            else datetime.now(timezone.utc)
        )
        raw_dir = str(raw.get("direction") or "").upper()
        trip_type = TripType.DROP if raw_dir == "COLLEGE_TO_HOME" else TripType.PICKUP
        items_by_bus[bus_id] = ActiveTripFeedItem(
            id=trip_id,
            bus_id=bus_id,
            driver_id=str(raw.get("driver_id") or ""),
            route_id=raw.get("route_id"),
            status=TripStatus.IN_PROGRESS,
            trip_type=trip_type,
            started_at=started_dt,
            ended_at=None,
            distance_km=0.0,
            avg_speed_kmh=0.0,
            created_at=started_dt,
            bus_number=raw.get("bus_number") or "Bus",
            school_id=doc_school_id or current_user.school_id,
            driver_user_id=raw.get("driver_user_id"),
            route_name=raw.get("route_name"),
            direction=raw_dir or "HOME_TO_COLLEGE",
            upcoming_stop_name=raw.get("upcoming_stop_name"),
            latitude=float(raw["latitude"]) if isinstance(raw.get("latitude"), (int, float)) else None,
            longitude=float(raw["longitude"]) if isinstance(raw.get("longitude"), (int, float)) else None,
            speed_kmh=float(raw.get("speed") or 0.0) if isinstance(raw.get("speed"), (int, float)) else 0.0,
        )

    return list(items_by_bus.values())


def _utc_dt(dt: datetime) -> datetime:
    return dt if dt.tzinfo is not None else dt.replace(tzinfo=timezone.utc)


def _recompute_trip_stats(trip: Trip, locations: list[TripLocation]) -> None:
    """Compute distance_km and positive-speed avg_speed_kmh across ordered locations."""
    if not locations:
        return
    ordered = sorted(locations, key=lambda item: _utc_dt(item.recorded_at))
    total_km = 0.0
    for i in range(1, len(ordered)):
        seg_km = haversine_distance(
            ordered[i - 1].latitude,
            ordered[i - 1].longitude,
            ordered[i].latitude,
            ordered[i].longitude,
        )
        if 0.0 < seg_km < 5.0:
            total_km += seg_km
    moving = [float(loc.speed) for loc in ordered if (loc.speed or 0.0) > 0.0]
    trip.distance_km = round(total_km, 3)
    trip.avg_speed_kmh = round(sum(moving) / len(moving), 1) if moving else 0.0


async def _ensure_live_sync_trip(
    db: AsyncSession,
    *,
    trip_id: str,
    bus: Bus,
    effective_route_id: str | None,
    direction: str | None,
    now_dt: datetime,
    current_user: User,
) -> Trip | None:
    if not trip_id or len(trip_id) > 36:
        return None
    pg_trip = await db.get(Trip, trip_id)
    if pg_trip is not None:
        return pg_trip

    drv = None
    if current_user.role == UserRole.DRIVER:
        drv = (
            await db.execute(select(Driver).where(Driver.user_id == current_user.id))
        ).scalar_one_or_none()
    if not drv:
        drv = (
            await db.execute(select(Driver).where(Driver.assigned_bus_id == bus.id))
        ).scalar_one_or_none()
    if not drv:
        return None

    stale_active = (
        await db.execute(
            select(Trip).where(
                Trip.driver_id == drv.id,
                Trip.status == TripStatus.IN_PROGRESS,
            )
        )
    ).scalars().all()
    for old_t in stale_active:
        old_t.status = TripStatus.COMPLETED
        old_t.ended_at = now_dt

    dir_upper = (direction or "").strip().upper()
    new_trip = Trip(
        id=trip_id,
        bus_id=bus.id,
        driver_id=drv.id,
        route_id=effective_route_id,
        trip_type=TripType.DROP if dir_upper == "COLLEGE_TO_HOME" else TripType.PICKUP,
        status=TripStatus.IN_PROGRESS,
        started_at=now_dt,
    )
    db.add(new_trip)
    await db.flush()
    return new_trip


async def _record_live_sync_location(
    db: AsyncSession,
    *,
    pg_trip: Trip,
    latitude: float,
    longitude: float,
    speed: float,
    heading: float,
    accuracy: float,
    recorded_dt: datetime,
) -> bool:
    if pg_trip.status != TripStatus.IN_PROGRESS:
        return False

    last_loc = (
        await db.execute(
            select(TripLocation)
            .where(TripLocation.trip_id == pg_trip.id)
            .order_by(desc(TripLocation.recorded_at))
            .limit(1)
        )
    ).scalar_one_or_none()

    delta_km = 0.0
    if last_loc is not None:
        delta_km = haversine_distance(
            last_loc.latitude,
            last_loc.longitude,
            latitude,
            longitude,
        )
        dt_sec = abs((recorded_dt - _utc_dt(last_loc.recorded_at)).total_seconds())
        if dt_sec < 1.5 and delta_km < 0.005:
            return False

    if 0.0 < delta_km < 5.0:
        pg_trip.distance_km = round(float(pg_trip.distance_km or 0.0) + delta_km, 3)

    loc_row = TripLocation(
        trip_id=pg_trip.id,
        latitude=latitude,
        longitude=longitude,
        speed=max(0.0, speed),
        heading=heading,
        accuracy=accuracy,
        recorded_at=recorded_dt,
    )
    db.add(loc_row)
    await db.flush()

    avg_res = await db.execute(
        select(func.avg(TripLocation.speed)).where(
            TripLocation.trip_id == pg_trip.id,
            TripLocation.speed > 0.0,
        )
    )
    avg_spd = avg_res.scalar()
    if avg_spd is not None:
        pg_trip.avg_speed_kmh = round(float(avg_spd), 1)
    return True


async def _backfill_trip_locations_from_rtdb(
    db: AsyncSession,
    trip: Trip,
) -> list[TripLocation]:
    """Import any missing background/offline RTDB GPS history points into PostgreSQL."""
    existing = (
        await db.execute(
            select(TripLocation)
            .where(TripLocation.trip_id == trip.id)
            .order_by(TripLocation.recorded_at.asc())
        )
    ).scalars().all()
    if not trip.bus_id or not is_firebase_configured():
        return list(existing)

    start_ms = (
        int(_utc_dt(trip.started_at).timestamp() * 1000) - 60_000
        if trip.started_at
        else None
    )
    end_ref = trip.ended_at or datetime.now(timezone.utc)
    end_ms = int(_utc_dt(end_ref).timestamp() * 1000) + 60_000

    rtdb_points = await read_rtdb_bus_history(
        trip.bus_id,
        trip_id=trip.id,
        start_ms=start_ms,
        end_ms=end_ms,
    )
    if not rtdb_points:
        return list(existing)

    existing_ts_ms = {
        int(_utc_dt(loc.recorded_at).timestamp() * 1000) for loc in existing
    }
    added = False
    for pt in rtdb_points:
        pt_ms = int(pt.get("ts_ms") or 0)
        if pt_ms and any(abs(pt_ms - e_ms) < 1500 for e_ms in existing_ts_ms):
            continue
        loc = TripLocation(
            trip_id=trip.id,
            latitude=float(pt["latitude"]),
            longitude=float(pt["longitude"]),
            speed=max(0.0, float(pt.get("speed") or 0.0)),
            heading=float(pt.get("heading") or 0.0),
            accuracy=float(pt.get("accuracy") or 0.0),
            recorded_at=pt["recorded_dt"],
        )
        db.add(loc)
        existing.append(loc)
        if pt_ms:
            existing_ts_ms.add(pt_ms)
        added = True

    if added:
        existing.sort(key=lambda item: _utc_dt(item.recorded_at))
        _recompute_trip_stats(trip, existing)
        await db.flush()
    return list(existing)


class LiveTelemetrySyncPayload(BaseModel):
    bus_id: str = Field(..., min_length=1)
    trip_id: str | None = None
    event_type: str = "LOCATION_UPDATE"
    latitude: float = 0.0
    longitude: float = 0.0
    speed: float = 0.0
    heading: float = 0.0
    accuracy: float = 0.0
    status: str | None = None
    gps_status: str | None = None
    service_state: str | None = None
    route_id: str | None = None
    route_name: str | None = None
    direction: str | None = None
    current_stop_name: str | None = None
    upcoming_stop_name: str | None = None
    timestamp_ms: int | None = None


@router.post("/live-sync")
async def sync_live_telemetry(
    payload: LiveTelemetrySyncPayload,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """
    Sync Driver APK trip lifecycle & GPS updates across PostgreSQL, WebSocket manager,
    Firebase RTDB, and Firestore `live_buses/{bus_id}` so Admin Live Tracking always sees active buses.
    """
    bus = await db.get(Bus, payload.bus_id)
    if not bus:
        raise HTTPException(status_code=404, detail="Bus not found")

    if current_user.role == UserRole.DRIVER:
        drv_res = await db.execute(select(Driver).where(Driver.user_id == current_user.id))
        drv = drv_res.scalar_one_or_none()
        if not drv or drv.assigned_bus_id != bus.id or bus.school_id != current_user.school_id:
            raise HTTPException(status_code=403, detail="Bus is not assigned to this driver")
    elif current_user.role != UserRole.SUPER_ADMIN and bus.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Access denied")

    now_dt = datetime.now(timezone.utc)
    now_ms = payload.timestamp_ms or int(now_dt.timestamp() * 1000)
    is_ended = (
        payload.event_type == "TRIP_ENDED"
        or payload.status == "completed"
        or payload.service_state == "stopped"
    )
    has_coords = not (payload.latitude == 0.0 and payload.longitude == 0.0)

    if is_ended:
        bus.status = BusStatus.ACTIVE
        bus.current_speed = 0.0
        pg_trip = None
        if payload.trip_id and len(payload.trip_id) <= 36:
            pg_trip = await db.get(Trip, payload.trip_id)
            if pg_trip:
                if pg_trip.status == TripStatus.IN_PROGRESS:
                    pg_trip.status = TripStatus.COMPLETED
                    pg_trip.ended_at = now_dt
                await _backfill_trip_locations_from_rtdb(db, pg_trip)
        ended_route_id = payload.route_id or (pg_trip.route_id if pg_trip else None) or bus.assigned_route_id
        await db.commit()
        manager.clear_location(bus.id)
        await manager.broadcast_event(
            bus_id=bus.id,
            event_type="TRIP_ENDED",
            payload={"trip_id": payload.trip_id, "message": "The bus trip has been completed."},
        )
        await sync_live_bus_to_firebase(
            bus.id,
            {
                "bus_id": bus.id,
                "bus_number": bus.bus_number,
                "school_id": bus.school_id,
                "trip_id": payload.trip_id or "",
                "status": "completed",
                "event_type": "TRIP_ENDED",
                "service_state": "stopped",
                "speed": 0.0,
                "updated_at_ms": now_ms,
                "heartbeat_at_ms": int(now_dt.timestamp() * 1000),
            },
        )
        if payload.trip_id:
            await firestore_merge_fields(
                "trips",
                payload.trip_id,
                {
                    "id": payload.trip_id,
                    "bus_id": bus.id,
                    "school_id": bus.school_id,
                    "status": "completed",
                    "ended_at": now_dt.isoformat(),
                    "updated_at_ms": now_ms,
                },
            )
        await _emit_rider_trip_alerts(
            db=db,
            bus=bus,
            trip_id=payload.trip_id,
            notif_type=NotificationType.TRIP_ENDED,
            title=f"Bus {bus.bus_number} trip ended",
            message=f"{payload.route_name or 'Bus'} trip has been completed.",
            route_id=ended_route_id,
            route_name=payload.route_name,
        )
        return {"ok": True, "status": "completed"}

    if has_coords:
        bus.current_latitude = payload.latitude
        bus.current_longitude = payload.longitude
    bus.current_speed = max(0.0, payload.speed)
    bus.status = BusStatus.ON_TRIP
    pg_trip = (
        await db.get(Trip, payload.trip_id)
        if payload.trip_id and len(payload.trip_id) <= 36
        else None
    )
    effective_route_id = (
        payload.route_id
        or (pg_trip.route_id if pg_trip and pg_trip.route_id else None)
        or bus.assigned_route_id
    )
    if (
        not pg_trip
        and payload.trip_id
        and len(payload.trip_id) <= 36
        and (payload.event_type == "TRIP_STARTED" or (payload.event_type == "LOCATION_UPDATE" and has_coords))
    ):
        pg_trip = await _ensure_live_sync_trip(
            db,
            trip_id=payload.trip_id,
            bus=bus,
            effective_route_id=effective_route_id,
            direction=payload.direction,
            now_dt=now_dt,
            current_user=current_user,
        )
    if pg_trip and has_coords:
        recorded_dt = (
            datetime.fromtimestamp(payload.timestamp_ms / 1000.0, tz=timezone.utc)
            if payload.timestamp_ms and payload.timestamp_ms > 0
            else now_dt
        )
        await _record_live_sync_location(
            db,
            pg_trip=pg_trip,
            latitude=payload.latitude,
            longitude=payload.longitude,
            speed=payload.speed,
            heading=payload.heading,
            accuracy=payload.accuracy,
            recorded_dt=recorded_dt,
        )
    await db.commit()

    if has_coords:
        broadcast_data = {
            "bus_id": bus.id,
            "driver_id": current_user.id,
            "latitude": payload.latitude,
            "longitude": payload.longitude,
            "speed": max(0.0, payload.speed),
            "heading": payload.heading,
            "accuracy": payload.accuracy,
            "timestamp": datetime.fromtimestamp(now_ms / 1000.0, tz=timezone.utc).isoformat(),
        }
        await manager.broadcast_location(bus.id, broadcast_data)

    fb_packet: dict[str, object] = {
        "bus_id": bus.id,
        "bus_number": bus.bus_number,
        "school_id": bus.school_id,
        "driver_user_id": current_user.id,
        "status": "in_progress",
        "event_type": payload.event_type or "LOCATION_UPDATE",
        "gps_status": payload.gps_status or ("active" if has_coords else "acquiring"),
        "service_state": payload.service_state or "active",
        "location_enabled": True,
        "background_service": True,
        "internet_online": True,
        "speed": max(0.0, payload.speed),
        "heading": payload.heading,
        "accuracy": payload.accuracy,
        "updated_at_ms": now_ms,
        "heartbeat_at_ms": int(now_dt.timestamp() * 1000),
    }
    if payload.trip_id:
        fb_packet["trip_id"] = payload.trip_id
    if effective_route_id:
        fb_packet["route_id"] = effective_route_id
    if payload.route_name:
        fb_packet["route_name"] = payload.route_name
    if payload.direction:
        fb_packet["direction"] = payload.direction
    if payload.current_stop_name is not None:
        fb_packet["current_stop_name"] = payload.current_stop_name
    if payload.upcoming_stop_name is not None:
        fb_packet["upcoming_stop_name"] = payload.upcoming_stop_name
    if has_coords:
        fb_packet["latitude"] = payload.latitude
        fb_packet["longitude"] = payload.longitude

    await sync_live_bus_to_firebase(bus.id, fb_packet)
    if payload.trip_id and (
        payload.event_type == "TRIP_STARTED" or payload.upcoming_stop_name is not None
    ):
        resolved_route_name = payload.route_name
        if effective_route_id and not resolved_route_name:
            route_row = await db.get(Route, effective_route_id)
            if route_row:
                resolved_route_name = route_row.name
        dir_wire = (payload.direction or "HOME_TO_COLLEGE").upper()
        trip_fs_patch: dict[str, object] = {
            "id": payload.trip_id,
            "bus_id": bus.id,
            "bus_number": bus.bus_number,
            "driver_user_id": current_user.id,
            "school_id": bus.school_id,
            "status": "in_progress",
            "ended_at": None,
            "updated_at_ms": now_ms,
            "speed_kmh": max(0.0, payload.speed),
        }
        if effective_route_id:
            trip_fs_patch["route_id"] = effective_route_id
        if resolved_route_name:
            trip_fs_patch["route_name"] = resolved_route_name
        if payload.direction:
            trip_fs_patch["direction"] = dir_wire
            trip_fs_patch["trip_type"] = "drop" if dir_wire == "COLLEGE_TO_HOME" else "pickup"
        if payload.event_type == "TRIP_STARTED":
            trip_fs_patch["started_at"] = now_dt.isoformat()
            trip_fs_patch["created_at"] = now_dt.isoformat()
            if has_coords:
                trip_fs_patch["initial_latitude"] = payload.latitude
                trip_fs_patch["initial_longitude"] = payload.longitude
        if payload.current_stop_name is not None:
            trip_fs_patch["current_stop_name"] = payload.current_stop_name
        if payload.upcoming_stop_name is not None:
            trip_fs_patch["upcoming_stop_name"] = payload.upcoming_stop_name
        await firestore_merge_fields("trips", payload.trip_id, trip_fs_patch)
    if payload.event_type == "TRIP_STARTED":
        await _emit_rider_trip_alerts(
            db=db,
            bus=bus,
            trip_id=payload.trip_id,
            notif_type=NotificationType.TRIP_STARTED,
            title=f"Bus {bus.bus_number} started",
            message=f"{payload.route_name or 'Your route'} trip has started.",
            route_id=effective_route_id,
            route_name=payload.route_name,
        )
    elif payload.upcoming_stop_name:
        await _emit_rider_trip_alerts(
            db=db,
            bus=bus,
            trip_id=payload.trip_id,
            notif_type=NotificationType.BUS_NEAR_STOP,
            title=f"Bus {bus.bus_number} approaching {payload.upcoming_stop_name}",
            message=f"Bus {bus.bus_number} is next heading to {payload.upcoming_stop_name}.",
            stop_filter_name=payload.upcoming_stop_name,
            route_id=effective_route_id,
            route_name=payload.route_name,
        )
    await _maybe_emit_second_stop_route_alert(
        db=db,
        bus=bus,
        trip_id=payload.trip_id,
        trip=pg_trip,
        route_id=effective_route_id,
        route_name=payload.route_name,
        direction=payload.direction,
        current_stop_name=payload.current_stop_name,
        upcoming_stop_name=payload.upcoming_stop_name,
    )
    return {"ok": True, "status": "in_progress"}


@router.get("/locations/active")
async def get_all_active_locations(db: AsyncSession = Depends(get_db)):
    """
    Get the latest GPS coordinates for all actively tracked buses.
    Merges in-memory WebSocket cache with Firebase RTDB & Firestore `live_buses`
    and filters out deleted or inactive/maintenance buses.
    """
    bus_rows = (await db.execute(select(Bus.id, Bus.status))).all()
    live_eligible_ids = {
        row[0]
        for row in bus_rows
        if row[1] not in (BusStatus.INACTIVE, BusStatus.MAINTENANCE)
    }

    merged: dict[str, dict] = {
        bus_id: dict(loc)
        for bus_id, loc in manager.get_all_active_locations().items()
        if bus_id in live_eligible_ids
    }
    ts_by_bus: dict[str, int] = {}
    ended_buses: set[str] = set()
    stale_cutoff_ms = int(datetime.now(timezone.utc).timestamp() * 1000) - (12 * 3600 * 1000)

    def _safe_int(val: object) -> int:
        try:
            return int(float(val)) if val is not None else 0
        except (TypeError, ValueError):
            return 0

    def _safe_float(val: object) -> float:
        try:
            return float(val) if val is not None else 0.0
        except (TypeError, ValueError):
            return 0.0

    def _absorb_firebase_map(entries: list[tuple[str, dict]]) -> None:
        for bus_id, raw in entries:
            if not bus_id or not isinstance(raw, dict):
                continue
            status_val = str(raw.get("status") or "").lower()
            event_val = str(raw.get("event_type") or "").upper()
            svc_val = str(raw.get("service_state") or "").lower()
            upd_ms = _safe_int(raw.get("updated_at_ms") or raw.get("heartbeat_at_ms") or 0)
            if status_val == "completed" or event_val == "TRIP_ENDED" or svc_val == "stopped":
                if upd_ms >= ts_by_bus.get(bus_id, 0):
                    ended_buses.add(bus_id)
                continue
            if upd_ms and upd_ms < stale_cutoff_ms:
                continue
            lat = raw.get("latitude")
            lng = raw.get("longitude")
            if not isinstance(lat, (int, float)) or not isinstance(lng, (int, float)):
                continue
            if lat == 0 and lng == 0:
                continue
            if upd_ms >= ts_by_bus.get(bus_id, 0):
                ts_by_bus[bus_id] = upd_ms
                ended_buses.discard(bus_id)
                safe_ms = upd_ms if 0 < upd_ms < 4102444800000 else int(datetime.now(timezone.utc).timestamp() * 1000)
                merged[bus_id] = {
                    "bus_id": bus_id,
                    "driver_id": str(raw.get("driver_id") or raw.get("driver_user_id") or ""),
                    "latitude": float(lat),
                    "longitude": float(lng),
                    "speed": _safe_float(raw.get("speed")),
                    "heading": _safe_float(raw.get("heading")),
                    "accuracy": _safe_float(raw.get("accuracy")),
                    "timestamp": datetime.fromtimestamp(safe_ms / 1000.0, tz=timezone.utc).isoformat(),
                }

    rtdb_map = await read_rtdb_live_buses()
    fs_docs = await firestore_list_collection("live_buses", page_size=200)
    _absorb_firebase_map(list(rtdb_map.items()))
    _absorb_firebase_map([
        (str(doc.get("bus_id") or doc.get("_doc_id") or ""), doc) for doc in fs_docs
    ])

    for bus_id in list(merged.keys()):
        if bus_id not in live_eligible_ids:
            merged.pop(bus_id, None)

    for bus_id in ended_buses:
        if bus_id not in manager.get_all_active_locations():
            merged.pop(bus_id, None)

    return merged


# ─── REST: Trip History & Reporting ─────────────────────────

class TripDetailResponse(TripResponse):
    bus_number: str | None = None
    driver_name: str | None = None
    location_count: int = 0


class TripLocationResponse(LocationUpdate):
    id: str
    trip_id: str
    recorded_at: datetime

    model_config = {"from_attributes": True}


@router.get("/trips", response_model=PaginatedResponse)
async def list_trips(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    status: Optional[str] = Query(None),
    bus_id: Optional[str] = Query(None),
    driver_id: Optional[str] = Query(None),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """List all trips with optional filters. Returns paginated results."""
    query = (
        select(Trip)
        .options(
            selectinload(Trip.bus),
            selectinload(Trip.driver).selectinload(Driver.user),
        )
        .order_by(desc(Trip.created_at))
    )

    if status:
        try:
            query = query.where(Trip.status == TripStatus(status))
        except ValueError:
            pass
    if bus_id:
        query = query.where(Trip.bus_id == bus_id)
    if driver_id:
        query = query.where(Trip.driver_id == driver_id)

    # Count total
    count_q = select(func.count()).select_from(query.subquery())
    total = (await db.execute(count_q)).scalar_one()

    # Paginate
    offset = (page - 1) * page_size
    result = await db.execute(query.offset(offset).limit(page_size))
    trips = result.scalars().all()

    import math
    items = []
    for t in trips:
        item = TripResponse.model_validate(t).model_dump()
        item["bus_number"] = t.bus.bus_number if t.bus else None
        item["driver_name"] = t.driver.user.full_name if t.driver and t.driver.user else None
        items.append(item)

    return PaginatedResponse(
        items=items,
        total=total,
        page=page,
        page_size=page_size,
        total_pages=math.ceil(total / page_size) if total > 0 else 0,
    )


@router.get("/trips/{trip_id}")
async def get_trip(
    trip_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Get a single trip with its full GPS location path."""
    result = await db.execute(
        select(Trip)
        .options(
            selectinload(Trip.bus),
            selectinload(Trip.driver).selectinload(Driver.user),
            selectinload(Trip.locations),
        )
        .where(Trip.id == trip_id)
    )
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(status_code=404, detail="Trip not found")

    locations = list(trip.locations)
    needs_commit = False
    if len(locations) < 2:
        prev_len = len(locations)
        locations = await _backfill_trip_locations_from_rtdb(db, trip)
        needs_commit = len(locations) > prev_len

    data = TripResponse.model_validate(trip).model_dump()
    data["bus_number"] = trip.bus.bus_number if trip.bus else None
    data["driver_name"] = trip.driver.user.full_name if trip.driver and trip.driver.user else None
    data["location_count"] = len(locations)
    data["locations"] = [
        {
            "id": loc.id,
            "trip_id": loc.trip_id,
            "latitude": loc.latitude,
            "longitude": loc.longitude,
            "speed": loc.speed,
            "heading": loc.heading,
            "accuracy": loc.accuracy,
            "recorded_at": loc.recorded_at.isoformat(),
        }
        for loc in sorted(locations, key=lambda item: _utc_dt(item.recorded_at))
    ]
    if needs_commit:
        await db.commit()
    return data


# ─── REST: Parent Bus Tracking ───────────────────────────────

@router.get("/parent-view")
async def get_parent_bus_tracking(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """
    Returns live GPS positions of buses carrying the parent's children.
    Chain: Parent → Children → assigned_bus → live lat/lng + driver info.
    """
    if current_user.role != UserRole.PARENT:
        raise HTTPException(status_code=403, detail="Not a parent account")

    # Get parent
    result = await db.execute(
        select(Parent).where(Parent.user_id == current_user.id)
    )
    parent = result.scalar_one_or_none()
    if not parent:
        raise HTTPException(status_code=404, detail="Parent profile not found")

    # Get children's buses with driver info
    result = await db.execute(
        select(Student)
        .options(
            selectinload(Student.assigned_bus)
            .selectinload(Bus.assigned_driver)
            .selectinload(Driver.user),
            selectinload(Student.assigned_bus)
            .selectinload(Bus.assigned_route),
        )
        .where(Student.parent_id == parent.id)
    )
    children = result.scalars().all()

    # Deduplicate buses (multiple children may share same bus)
    seen_bus_ids = set()
    buses = []
    for child in children:
        bus = child.assigned_bus
        if not bus or bus.id in seen_bus_ids:
            continue
        seen_bus_ids.add(bus.id)

        driver = bus.assigned_driver
        driver_user = driver.user if driver else None
        route = bus.assigned_route

        buses.append({
            "bus_id": bus.id,
            "bus_number": bus.bus_number,
            "bus_status": bus.status.value if bus.status else None,
            "latitude": bus.current_latitude,
            "longitude": bus.current_longitude,
            "speed": bus.current_speed,
            "driver_name": driver_user.full_name if driver_user else None,
            "driver_phone": driver_user.phone if driver_user else None,
            "route_name": route.name if route else None,
            "children_on_bus": [
                c.full_name for c in children if c.assigned_bus_id == bus.id
            ],
        })

    return {"buses": buses}


# ─── WebSocket: Driver GPS Transmitter ───────────────────────

@router.websocket("/ws/driver/{bus_id}")
async def driver_gps_websocket(websocket: WebSocket, bus_id: str):
    """
    WebSocket endpoint for drivers to send GPS coordinates.
    The driver connects after starting a trip and sends location updates every 3 seconds.

    Expected message format (JSON):
    {
        "latitude": float,
        "longitude": float,
        "speed": float,
        "heading": float,
        "accuracy": float,
        "trip_id": string (optional)
    }
    """
    # Authenticate via query param token
    token = websocket.query_params.get("token", "")
    payload = decode_access_token(token)
    if not payload:
        await websocket.close(code=4001, reason="Invalid token")
        return

    driver_user_id = payload.get("sub", "")
    tenant_schema = payload.get("tenant")
    if not tenant_schema and driver_user_id:
        tenant_schema = await resolve_tenant_for_user_id(driver_user_id)
    await manager.connect_driver(websocket, driver_user_id)

    try:
        while True:
            data = await websocket.receive_json()

            # Validate the location data
            location = LocationUpdate(**data)

            # Build broadcast payload
            broadcast_data = {
                "bus_id": bus_id,
                "driver_id": driver_user_id,
                "latitude": location.latitude,
                "longitude": location.longitude,
                "speed": location.speed,
                "heading": location.heading,
                "accuracy": location.accuracy,
                "timestamp": datetime.now(timezone.utc).isoformat(),
            }

            # Persist location and handle route progress (non-blocking in DB)
            if location.trip_id:
                async with open_tenant_session(tenant_schema) as db_session:
                    # 1. Update bus position
                    bus_result = await db_session.execute(select(Bus).where(Bus.id == bus_id))
                    bus = bus_result.scalar_one_or_none()
                    if bus:
                        bus.current_latitude = location.latitude
                        bus.current_longitude = location.longitude
                        bus.current_speed = location.speed

                    # 2. Persist location history
                    trip_loc = TripLocation(
                        trip_id=location.trip_id,
                        latitude=location.latitude,
                        longitude=location.longitude,
                        speed=location.speed,
                        heading=location.heading,
                        accuracy=location.accuracy,
                        recorded_at=datetime.now(timezone.utc),
                    )
                    db_session.add(trip_loc)

                    # 3. Check route progress (auto-complete stop if within 100m)
                    progress_result = await db_session.execute(
                        select(RouteProgress).where(
                            RouteProgress.trip_id == location.trip_id,
                            RouteProgress.status == "in_progress"
                        )
                    )
                    progress = progress_result.scalar_one_or_none()

                    if progress:
                        # Get ordered route stops
                        stops_result = await db_session.execute(
                            select(RouteStop)
                            .options(selectinload(RouteStop.stop))
                            .where(RouteStop.route_id == progress.route_id)
                            .order_by(RouteStop.sequence_order)
                        )
                        ordered_stops = stops_result.scalars().all()
                        
                        if progress.current_stop_index < len(ordered_stops):
                            next_stop_link = ordered_stops[progress.current_stop_index]
                            
                            # Calculate distance (Haversine)
                            dist_km = haversine_distance(
                                location.latitude, location.longitude,
                                next_stop_link.stop.latitude, next_stop_link.stop.longitude
                            )
                            
                            # Include in broadcast
                            broadcast_data["route_progress"] = {
                                "next_stop_name": next_stop_link.stop.name,
                                "stops_remaining": len(ordered_stops) - progress.current_stop_index,
                                "distance_to_next_km": round(dist_km, 2)
                            }

                            # Auto-complete stop if within 100 meters (0.1 km)
                            if dist_km <= 0.1:
                                completed_list = list(progress.completed_stops or [])
                                completed_list.append({
                                    "stop_id": next_stop_link.stop_id,
                                    "stop_name": next_stop_link.stop.name,
                                    "completed_at": datetime.now(timezone.utc).isoformat(),
                                })
                                progress.completed_stops = completed_list
                                progress.current_stop_index += 1
                                
                                if progress.current_stop_index >= len(ordered_stops):
                                    progress.status = "completed"
                                
                                # We could broadcast a specific STOP_REACHED event here if we wanted

                    await db_session.commit()
                    if bus and progress and progress.current_stop_index >= 2 and len(ordered_stops) >= 2:
                        trip_row = await db_session.get(Trip, location.trip_id)
                        await _maybe_emit_second_stop_route_alert(
                            db=db_session,
                            bus=bus,
                            trip_id=location.trip_id,
                            trip=trip_row,
                            route_id=progress.route_id,
                            route_name=None,
                            direction=None,
                            current_stop_name=ordered_stops[1].stop.name if ordered_stops[1].stop else None,
                            upcoming_stop_name=(
                                ordered_stops[2].stop.name
                                if len(ordered_stops) > 2 and ordered_stops[2].stop
                                else None
                            ),
                        )

            # Broadcast to all subscribers watching this bus (with route_progress if added)
            await manager.broadcast_location(bus_id, broadcast_data)

            # Also send the route progress back to the driver so the dashboard can update
            if "route_progress" in broadcast_data:
                await websocket.send_json({"route_progress": broadcast_data["route_progress"]})

    except WebSocketDisconnect:
        manager.disconnect_driver(driver_user_id)
    except Exception:
        manager.disconnect_driver(driver_user_id)


# ─── WebSocket: Subscriber (Admin/Parent) ────────────────────

@router.websocket("/ws/track_all")
async def websocket_track_all(websocket: WebSocket):
    """
    WebSocket endpoint for admins/map to receive location updates for all active buses.
    """
    await manager.connect_global_subscriber(websocket)
    try:
        while True:
            # We don't expect the subscriber to send data, but we must await to keep connection open
            await websocket.receive_text()
    except WebSocketDisconnect:
        manager.disconnect_global_subscriber(websocket)
    except Exception as e:
        manager.disconnect_global_subscriber(websocket)

@router.websocket("/ws/track/{bus_id}")
async def track_bus_websocket(websocket: WebSocket, bus_id: str):
    """
    WebSocket endpoint for subscribers (admins, parents) to receive
    real-time location updates for a specific bus.
    """
    await manager.connect_subscriber(websocket, bus_id)
    try:
        while True:
            # Keep connection alive — client can send ping or commands
            await websocket.receive_text()
    except WebSocketDisconnect:
        manager.disconnect_subscriber(websocket, bus_id)
    except Exception:
        manager.disconnect_subscriber(websocket, bus_id)
