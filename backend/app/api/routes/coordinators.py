"""Coordinator portal data fallback for mobile accounts."""
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.api.deps import require_role
from app.core.database import get_db
from app.models import Bus, CoordinatorAssignment, Route, RouteStop, User, UserRole

router = APIRouter(prefix="/coordinators", tags=["Coordinators"])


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
