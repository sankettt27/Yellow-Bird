"""Coordinator portal data and route submission endpoints for mobile accounts."""
from datetime import datetime, timezone
from uuid import UUID, uuid5

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, StringConstraints
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload
from typing_extensions import Annotated

from app.api.deps import require_role
from app.core.database import get_db
from app.core.firebase_bridge import firestore_commit_writes
from app.models import Bus, CoordinatorAssignment, Route, RouteReview, RouteStop, User, UserRole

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
    stops = []
    if route and route.route_stops:
        for link in sorted(route.route_stops, key=lambda item: item.sequence_order):
            if link.stop:
                stops.append({
                    "stop_id": link.stop.id,
                    "name": link.stop.name,
                    "latitude": link.stop.latitude,
                    "longitude": link.stop.longitude,
                    "sequence_order": link.sequence_order,
                })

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
        "route": {"id": route.id, "name": route.name, "stops": stops} if route else None,
        "connections": {"driver_name": current_user.full_name, "bus_number": bus.bus_number},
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
