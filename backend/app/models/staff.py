"""
Staff model — represents an enrolled staff rider linked to a User login, school, bus, and stop.
"""

from sqlalchemy import String, ForeignKey
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.core.database import Base, TimestampMixin, generate_uuid


class Staff(Base, TimestampMixin):
    __tablename__ = "staff"

    id: Mapped[str] = mapped_column(String(36), primary_key=True, default=generate_uuid)
    school_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("schools.id", ondelete="CASCADE"), nullable=False, index=True
    )
    user_id: Mapped[str] = mapped_column(
        String(36), ForeignKey("users.id", ondelete="CASCADE"), unique=True, nullable=False, index=True
    )
    full_name: Mapped[str] = mapped_column(String(255), nullable=False)
    pickup_stop_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("bus_stops.id", ondelete="SET NULL"), nullable=True
    )
    assigned_bus_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("buses.id", ondelete="SET NULL"), nullable=True
    )
    assigned_route_id: Mapped[str | None] = mapped_column(
        String(36), ForeignKey("routes.id", ondelete="SET NULL"), nullable=True
    )

    school = relationship("School", back_populates="staff_members")
    user = relationship("User", back_populates="staff_profile")
    pickup_stop = relationship("BusStop", foreign_keys=[pickup_stop_id])
    assigned_bus = relationship("Bus", foreign_keys=[assigned_bus_id])
    assigned_route = relationship("Route", foreign_keys=[assigned_route_id])

    def __repr__(self) -> str:
        return f"<Staff(id={self.id}, name={self.full_name})>"
