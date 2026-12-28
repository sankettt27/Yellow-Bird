"""Coordinator portal data and route submission endpoints for mobile accounts."""
from datetime import datetime, timezone
from uuid import UUID, uuid5

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, StringConstraints
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload
from typing_extensions import Annotated

from app.api.deps import require_role
from app.api.routes.driver_routes import _calculate_and_store_route
from app.core.database import get_db
from app.core.firebase_bridge import firestore_commit_writes
from app.core.firebase_sync import schedule_firebase_sync, sync_route_update_to_firebase
from app.models import (
    Bus,
    BusStop,
    CoordinatorAssignment,
    Route,
    RouteReview,
    RouteStatus,
    RouteStop,
    User,
    UserRole,
)
from app.models.enums import BusStatus
from app.websockets.manager import manager

router = APIRouter(prefix="/coordinators", tags=["Coordinators"])
Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=255)]


class CoordinatorSubmissionStop(BaseModel):
    name: Name
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)


class CoordinatorSubmissionCreate(BaseModel):
    submission_id: UUID
    bus_id: str = Field(min_length=1)
    name: Name
    stops: list[CoordinatorSubmissionStop] = Field(min_length=1)


class CoordinatorEditableStop(BaseModel):
    stop_id: str | None = None
    name: Name
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)
    landmark: str | None = None


class CoordinatorApprovedRouteUpdate(BaseModel):
    name: Name | None = None
    stops: list[CoordinatorEditableStop] = Field(min_length=1)


def _serialize_route_summary(route: Route) -> dict:
    stops = []
    if route.route_stops:
        for link in sorted(route.route_stops, key=lambda item: item.sequence_order):
            if link.stop:
                stops.append({
                    "stop_id": link.stop.id,
                    "name": link.stop.name,
                    "latitude": link.stop.latitude,
                    "longitude": link.stop.longitude,
                    "sequence_order": link.sequence_order,
                    "landmark": link.stop.landmark,
                })
    return {
        "id": route.id,
        "name": route.name,
        "version": route.version or 1,
        "is_active": bool(route.is_active),
        "stops": stops,
    }


@router.get("/me")
async def coordinator_me(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_role(UserRole.BUS_COORDINATOR)),
):
    result = await db.execute(
        select(Bus)
        .options(
            selectinload(Bus.assigned_route)
            .selectinload(Route.route_stops)
            .selectinload(RouteStop.stop)
        )
        .join(CoordinatorAssignment, CoordinatorAssignment.bus_id == Bus.id)
        .where(CoordinatorAssignment.user_id == current_user.id)
    )
    bus = result.scalar_one_or_none()
    if not bus:
        raise HTTPException(status_code=404, detail="No bus assigned to this coordinator")

    route = bus.assigned_route
    route_payload = _serialize_route_summary(route) if route else None

    school_buses = (
        await db.execute(
            select(Bus)
            .options(selectinload(Bus.assigned_route))
            .where(Bus.school_id == current_user.school_id, Bus.status == BusStatus.ACTIVE)
            .order_by(Bus.bus_number.asc())
        )
    ).scalars().all()
    school_routes = (
        await db.execute(
            select(Route)
            .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
            .where(
                Route.school_id == current_user.school_id,
                Route.status == RouteStatus.ACTIVE,
                Route.is_active.is_(True),
            )
            .order_by(Route.created_at.desc())
        )
    ).scalars().all()

    return {
        "driver": {
            "id": current_user.id,
            "user_id": current_user.id,
            "user_name": current_user.full_name,
            "user_phone": current_user.phone,
            "assigned_bus_id": bus.id,
            "status": "available",
        },
        "bus": {
            "id": bus.id,
            "school_id": bus.school_id,
            "bus_number": bus.bus_number,
            "registration_number": bus.registration_number,
            "model": bus.model,
            "capacity": bus.capacity,
            "assigned_route_id": bus.assigned_route_id,
            "status": bus.status.value,
        },
        "route": route_payload,
        "authorized_buses": [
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
            for b in school_buses
        ],
        "authorized_routes": [_serialize_route_summary(r) for r in school_routes],
        "connections": {
            "driver_name": current_user.full_name,
            "bus_number": bus.bus_number,
            "route_name": route.name if route else None,
        },
    }


@router.post("/submissions", status_code=201)
async def submit_coordinator_route(
    payload: CoordinatorSubmissionCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_role(UserRole.BUS_COORDINATOR)),
):
    result = await db.execute(
        select(Bus)
        .join(CoordinatorAssignment, CoordinatorAssignment.bus_id == Bus.id)
        .where(
            CoordinatorAssignment.user_id == current_user.id,
            Bus.id == payload.bus_id,
            Bus.school_id == current_user.school_id,
        )
    )
    bus = result.scalar_one_or_none()
    if not bus:
        raise HTTPException(
            status_code=403,
            detail="Assigned bus does not match this coordinator account",
        )

    sub_hex = payload.submission_id.hex
    review_key = str(uuid5(UUID(current_user.id), str(payload.submission_id)))
    existing_review = await db.get(RouteReview, review_key)
    if existing_review is not None:
        return {
            "status": "already_submitted",
            "submission_id": sub_hex,
            "bus_id": bus.id,
            "name": payload.name,
            "stop_count": len(payload.stops),
        }

    doc_data = {
        "bus_id": bus.id,
        "name": payload.name,
        "stops": [
            {
                "name": stop.name,
                "latitude": stop.latitude,
                "longitude": stop.longitude,
            }
            for stop in payload.stops
        ],
        "submitted_at": datetime.now(timezone.utc).isoformat(),
    }

    committed = await firestore_commit_writes(
        upserts=[(f"coordinator_views/{current_user.id}/submissions", sub_hex, doc_data)]
    )
    if not committed:
        raise HTTPException(
            status_code=503,
            detail="Unable to store route submission in Firebase",
        )

    return {
        "status": "submitted",
        "submission_id": sub_hex,
        "bus_id": bus.id,
        "name": payload.name,
        "stop_count": len(payload.stops),
    }


@router.put("/routes/{route_id}")
async def update_approved_route(
    route_id: str,
    payload: CoordinatorApprovedRouteUpdate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(require_role(UserRole.BUS_COORDINATOR)),
):
    """
    Directly edit an already Admin-approved route (e.g. shifting stops up/down)
    and propagate updates straight to Driver and Student apps without re-approval.
    """
    assigned_row = (
        await db.execute(
            select(Bus)
            .join(CoordinatorAssignment, CoordinatorAssignment.bus_id == Bus.id)
            .where(
                CoordinatorAssignment.user_id == current_user.id,
                Bus.school_id == current_user.school_id,
            )
        )
    ).scalar_one_or_none()
    if not assigned_row:
        raise HTTPException(status_code=403, detail="No bus assigned to this coordinator account")

    result = await db.execute(
        select(Route)
        .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
        .where(Route.id == route_id, Route.school_id == current_user.school_id)
    )
    route = result.scalar_one_or_none()
    if not route:
        raise HTTPException(status_code=404, detail="Route not found")
    if route.status != RouteStatus.ACTIVE or not route.is_active:
        raise HTTPException(
            status_code=400,
            detail="Only routes already approved by Admin can be edited directly.",
        )

    existing_stops_by_id = {
        rs.stop.id: rs.stop for rs in (route.route_stops or []) if rs.stop is not None
    }

    if payload.name:
        route.name = payload.name.strip()

    await db.execute(delete(RouteStop).where(RouteStop.route_id == route.id))
    db.expire(route, ["route_stops"])
    await db.flush()

    for sequence, point in enumerate(payload.stops, start=1):
        stop = existing_stops_by_id.get(point.stop_id) if point.stop_id else None
        if stop is not None:
            stop.name = point.name.strip()
            stop.latitude = point.latitude
            stop.longitude = point.longitude
            if point.landmark is not None:
                stop.landmark = point.landmark
        else:
            if point.stop_id:
                candidate = await db.get(BusStop, point.stop_id)
                if candidate is not None and candidate.school_id == route.school_id:
                    stop = candidate
                    stop.name = point.name.strip()
                    stop.latitude = point.latitude
                    stop.longitude = point.longitude
                    if point.landmark is not None:
                        stop.landmark = point.landmark
            if stop is None:
                stop = BusStop(
                    name=point.name.strip(),
                    latitude=point.latitude,
                    longitude=point.longitude,
                    landmark=point.landmark,
                    school_id=route.school_id,
                    created_by=current_user.id,
                )
                db.add(stop)
                await db.flush()

        db.add(RouteStop(route_id=route.id, stop_id=stop.id, sequence_order=sequence))

    db.expire(route, ["route_stops"])
    await db.flush()
    route = (
        await db.execute(
            select(Route)
            .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
            .where(Route.id == route.id)
        )
    ).scalar_one()

    await _calculate_and_store_route(db, route)
    route.status = RouteStatus.ACTIVE
    route.is_active = True
    route.version = (route.version or 1) + 1

    await db.commit()
    await db.refresh(route)
    route = (
        await db.execute(
            select(Route)
            .options(selectinload(Route.route_stops).selectinload(RouteStop.stop))
            .where(Route.id == route.id)
        )
    ).scalar_one()

    try:
        await sync_route_update_to_firebase(db, route.id)
    except Exception:
        schedule_firebase_sync()

    route_summary = _serialize_route_summary(route)
    affected_buses = (
        await db.execute(select(Bus).where(Bus.assigned_route_id == route.id))
    ).scalars().all()
    for b in affected_buses:
        try:
            await manager.broadcast_event(
                bus_id=b.id,
                event_type="ROUTE_UPDATED",
                payload={
                    "message": "Bus coordinator updated route stop sequence.",
                    "route_id": route.id,
                    "route_name": route.name,
                    "version": route.version,
                    "stops": route_summary["stops"],
                },
            )
        except Exception:
            pass

    return {
        "status": "updated",
        "requires_admin_approval": False,
        "route": route_summary,
    }
