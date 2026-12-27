"""
Async SQLAlchemy database engine, session factory, and base model.
Supports both SQLite (dev) and PostgreSQL (production).
"""

import uuid
from datetime import datetime, timezone

from fastapi import Request
from sqlalchemy import DateTime, func
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

from app.core.config import get_settings

settings = get_settings()

import re
import ssl

def build_connect_args(raw_url: str) -> dict:
    """Build async driver connect_args safe for SQLite and multi-schema PostgreSQL."""
    if "sqlite" in raw_url:
        return {"check_same_thread": False}
    if "postgresql" in raw_url:
        # Disable asyncpg & SQLAlchemy prepared-statement caches so pooled connections
        # switching schemas via SET LOCAL search_path (or running behind Neon/PgBouncer)
        # never collide on cached query plans or schema-local ENUM type OIDs.
        ssl_ctx = ssl.create_default_context()
        ssl_ctx.check_hostname = False
        ssl_ctx.verify_mode = ssl.CERT_NONE
        return {
            "ssl": ssl_ctx,
            "statement_cache_size": 0,
            "prepared_statement_cache_size": 0,
            "prepared_statement_name_func": lambda: f"__asyncpg_{uuid.uuid4().hex}__",
        }
    return {}


db_url = settings.DATABASE_URL
if "postgresql" in db_url and "sslmode=" in db_url:
    # Strip invalid 'sslmode' query param for asyncpg
    db_url = re.sub(r"[?&]sslmode=[^&]+", "", db_url)
    if db_url.endswith("?") or db_url.endswith("&"):
        db_url = db_url[:-1]

connect_args = build_connect_args(db_url)

engine_kwargs: dict = {
    "echo": settings.DEBUG,
    "future": True,
    "connect_args": connect_args,
    "pool_pre_ping": True,
}
if "sqlite" not in db_url:
    # Recycle pooled cloud Postgres connections (Neon/Supabase) before idle timeout
    engine_kwargs["pool_recycle"] = 300

engine = create_async_engine(db_url, **engine_kwargs)

async_session_factory = async_sessionmaker(
    engine,
    class_=AsyncSession,
    expire_on_commit=False,
)


class Base(DeclarativeBase):
    """Base model with common columns for all entities."""
    pass


class TimestampMixin:
    """Mixin that adds created_at and updated_at columns."""

    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        server_default=func.now(),
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        default=lambda: datetime.now(timezone.utc),
        onupdate=lambda: datetime.now(timezone.utc),
        server_default=func.now(),
    )


def generate_uuid() -> str:
    return str(uuid.uuid4())


async def get_db(request: Request = None) -> AsyncSession:
    """Dependency that yields an async DB session routed to the caller's isolated tenant DB/schema."""
    from app.core.tenant_db import open_tenant_session, resolve_tenant_from_token

    token = ""
    if request is not None:
        auth_header = request.headers.get("authorization", "")
        if auth_header.lower().startswith("bearer "):
            token = auth_header[7:].strip()
        if not token:
            token = request.query_params.get("token", "").strip()

    schema_name = await resolve_tenant_from_token(token) if token else None
    async with open_tenant_session(schema_name) as session:
        try:
            yield session
            await session.commit()
        except Exception:
            await session.rollback()
            raise


async def create_tables():
    """Create all tables (for development / initial setup)."""
    from app.core.tenant_db import ensure_registry_tables, reset_tenant_caches

    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    await ensure_registry_tables()
    reset_tenant_caches()
