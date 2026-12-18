"""Assignment and durable review receipt for mobile route collection."""
from datetime import datetime
from sqlalchemy import DateTime, ForeignKey, String, func
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base


class CoordinatorAssignment(Base):
    __tablename__ = "coordinator_assignments"
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    bus_id: Mapped[str | None] = mapped_column(ForeignKey("buses.id", ondelete="SET NULL"))


class RouteReview(Base):
    __tablename__ = "route_reviews"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    route_id: Mapped[str | None] = mapped_column(ForeignKey("routes.id", ondelete="SET NULL"))
    reviewed_by: Mapped[str | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    decision: Mapped[str] = mapped_column(String(12))
    reviewed_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
