"""
Helpers to enforce route exclusivity when an active trip is currently in progress.

Rule: Multiple buses/drivers may pre-select the same route while idle, but once
any driver has an active (IN_PROGRESS, <12h old) trip on a route, other drivers
cannot select or start another trip on that same route until that trip ends.
"""

from datetime import datetime, timezone
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.firebase_bridge import firestore_query_active_route_trips, is_firebase_configured
from app.models.bus import Bus
from app.models.enums import TripStatus
from app.models.trip import Trip


def _is_trip_fresh(started_at: datetime | None, max_age_hours: float = 12.0) -> bool:
    if not started_at:
        return True
    now = datetime.now(timezone.utc)
    started = started_at if started_at.tzinfo is not None else started_at.replace(tzinfo=timezone.utc)
    return ((now - started).total_seconds() / 3600.0) < max_age_hours


async def find_active_route_conflict(
    db: AsyncSession,
    *,
    route_id: str,
    driver_id: str | None,
    user_id: str | None,
) -> str | None:
    """
    Return the conflicting bus label (e.g. 'Bus 4') if another driver currently
    has an in-progress trip on `route_id`, otherwise return None.
    """
    if not route_id:
        return None

    pg_res = await db.execute(
        select(Trip).where(
            Trip.route_id == route_id,
            Trip.status == TripStatus.IN_PROGRESS,
        )
    )
    for trip in pg_res.scalars().all():
        if driver_id and trip.driver_id == driver_id:
            continue
        if not _is_trip_fresh(trip.started_at):
            continue
        bus = await db.get(Bus, trip.bus_id)
        if bus and bus.bus_number:
            return f"Bus {bus.bus_number}"
        return "another bus"

    if is_firebase_configured():
        fs_trips = await firestore_query_active_route_trips(route_id)
        for t in fs_trips:
            doc_driver_id = str(t.get("driver_id") or "")
            doc_user_id = str(t.get("driver_user_id") or "")
            if (driver_id and doc_driver_id == driver_id) or (user_id and doc_user_id == user_id):
                continue
            bus_num = str(t.get("bus_number") or "").strip()
            if not bus_num and t.get("bus_id"):
                bus = await db.get(Bus, str(t["bus_id"]))
                if bus and bus.bus_number:
                    bus_num = bus.bus_number
            return f"Bus {bus_num}" if bus_num else "another bus"

    return None
