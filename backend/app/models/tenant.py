"""
Central Multi-Tenant Registry Models (stored exclusively in the central/registry database).
Maps each isolated school admin tenant to its own PostgreSQL schema or SQLite database file,
and provides a fast global email/user_id -> tenant lookup index for authentication.
"""

from datetime import datetime, timezone

from sqlalchemy import DateTime, String, func
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


class RegistryBase(DeclarativeBase):
    """Separate declarative base so registry tables stay strictly in the central DB."""
    pass


class TenantRegistry(RegistryBase):
    __tablename__ = "tenant_directory"

    school_id: Mapped[str] = mapped_column(String(36), primary_key=True)
    school_name: Mapped[str] = mapped_column(String(255), nullable=False)
    admin_email: Mapped[str] = mapped_column(String(255), nullable=False, index=True)
    schema_name: Mapped[str] = mapped_column(String(64), unique=True, nullable=False, index=True)
    db_location: Mapped[str | None] = mapped_column(String(500), nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        server_default=func.now(),
    )


class TenantUserIndex(RegistryBase):
    __tablename__ = "tenant_user_index"

    user_id: Mapped[str] = mapped_column(String(36), primary_key=True)
    email: Mapped[str] = mapped_column(String(255), unique=True, nullable=False, index=True)
    school_id: Mapped[str] = mapped_column(String(36), nullable=False, index=True)
    schema_name: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    role: Mapped[str] = mapped_column(String(40), nullable=False)
