"""Review coordinator submissions and publish the accepted itinerary atomically."""
from uuid import UUID, uuid5
from typing import Literal
import httpx
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, StringConstraints, ValidationError
from typing_extensions import Annotated
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from app.api.deps import require_school_admin
from app.api.routes.driver_routes import _calculate_and_store_route
from app.core.database import get_db
from app.core.firebase_bridge import read_coordinator_submissions
from app.core.firebase_sync import schedule_firebase_sync
from app.models import Bus, BusStop, CoordinatorAssignment, Route, RouteReview, RouteStop, RouteStatus, User, UserRole

router = APIRouter(prefix="/route-reviews", tags=["Route review"])
Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=255)]


class Stop(BaseModel):
    name: Name
    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)


class Submission(BaseModel):
    submission_id: UUID
    bus_id: str
    name: Name
    stops: list[Stop] = Field(min_length=1)
    submitted_at: str


def assignments(admin: User):
    query = (select(User, Bus).join(CoordinatorAssignment, CoordinatorAssignment.user_id == User.id)
             .join(Bus, CoordinatorAssignment.bus_id == Bus.id)
             .where(User.role == UserRole.BUS_COORDINATOR, User.is_active.is_(True), User.school_id == Bus.school_id))
    if admin.role == UserRole.SCHOOL_ADMIN:
        query = query.where(Bus.school_id == admin.school_id)
    return query


async def submissions(uid, bus_id):
    try:
        docs = await read_coordinator_submissions(uid)
    except (httpx.HTTPError, RuntimeError) as exc:
        raise HTTPException(503, "Unable to load coordinator submissions from Firebase") from exc
    valid = []
    for doc in docs:
        if doc.get("bus_id") == bus_id:
            try:
                valid.append(Submission.model_validate(doc))
            except ValidationError:
                continue
    return valid


def review_id(uid, submission_id):
    return str(uuid5(UUID(uid), str(submission_id)))


@router.get("")
async def inbox(db: AsyncSession = Depends(get_db), admin: User = Depends(require_school_admin)):
    pending = []
    for coordinator, bus in (await db.execute(assignments(admin))).all():
        for item in await submissions(coordinator.id, bus.id):
            if not await db.get(RouteReview, review_id(coordinator.id, item.submission_id)):
                pending.append({**item.model_dump(), "coordinator_id": coordinator.id,
                                "creator": coordinator.full_name, "bus_number": bus.bus_number})
    return sorted(pending, key=lambda item: item["submitted_at"], reverse=True)


@router.post("/{uid}/{submission_id}/{decision}")
async def review(uid: UUID, submission_id: UUID, decision: Literal["approve", "reject"],
                 db: AsyncSession = Depends(get_db), admin: User = Depends(require_school_admin)):
    row = (await db.execute(assignments(admin).where(User.id == str(uid)).with_for_update())).first()
    if not row:
        raise HTTPException(404, "Coordinator assignment not found")
    coordinator, bus = row
    key = review_id(coordinator.id, submission_id)
    previous = await db.get(RouteReview, key)
    if previous:
        if previous.decision != decision:
            raise HTTPException(409, "This submission has already been reviewed")
        return {"decision": decision, "route_id": previous.route_id}
    item = next((s for s in await submissions(coordinator.id, bus.id) if s.submission_id == submission_id), None)
    if not item:
        raise HTTPException(404, "Submission not found for the assigned bus")
    receipt = RouteReview(id=key, decision=decision, reviewed_by=admin.id)
    db.add(receipt)
    try:
        await db.flush()
    except IntegrityError:
        await db.rollback()
        winner = await db.get(RouteReview, key)
        if winner and winner.decision == decision:
            return {"decision": decision, "route_id": winner.route_id}
        if winner:
            raise HTTPException(409, "This submission has already been reviewed")
        raise
    if decision == "approve":
        route = Route(name=item.name, school_id=bus.school_id, created_by=coordinator.id,
                      status=RouteStatus.ACTIVE, is_active=True, version=1)
        db.add(route)
        await db.flush()
        for sequence, point in enumerate(item.stops, start=1):
            stop = BusStop(**point.model_dump(), school_id=bus.school_id, created_by=coordinator.id)
            db.add(RouteStop(route=route, stop=stop, sequence_order=sequence))
        await db.flush()
        await _calculate_and_store_route(db, route)
        bus.assigned_route_id = route.id
        receipt.route_id = route.id
    await db.commit()
    schedule_firebase_sync()
    return {"decision": decision, "route_id": receipt.route_id}
