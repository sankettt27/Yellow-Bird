"""
Smart School Transportation Management System — FastAPI Application
Main entry point with CORS, exception handlers, and router mounting.
"""

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy import text

from app.core.config import get_settings
from app.core.database import create_tables, engine
from app.core.firebase_sync import register_firebase_sync_hooks, schedule_firebase_sync
from app.core.tenant_db import (
    dispose_tenant_engines,
    ensure_tenant_storage,
    list_registered_tenants,
    migrate_anchor_admin_to_tenant,
    register_tenant_session_hooks,
)
from app.api.routes import coordinators, route_reviews, auth, schools, buses, dashboard, tracking, users, drivers, staff, students, routes, parents, driver_routes, notifications, reports, settings as admin_settings

settings = get_settings()

# Logging
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)-8s | %(name)s | %(message)s",
)
logger = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Startup and shutdown events."""
    logger.info("🚀 Starting YellowBird API...")
    # PostgreSQL enum values must be committed before SQLAlchemy can insert them.
    # Run this independently of the hosting provider's migration command so the
    # coordinator role is always available before the first request arrives.
    if engine.dialect.name == "postgresql":
        async with engine.connect() as conn:
            admin_conn = await conn.execution_options(isolation_level="AUTOCOMMIT")
            await admin_conn.execute(text("ALTER TYPE userrole ADD VALUE IF NOT EXISTS 'BUS_COORDINATOR'"))
            await admin_conn.execute(text("ALTER TYPE userrole ADD VALUE IF NOT EXISTS 'STUDENT'"))
            await admin_conn.execute(text("ALTER TYPE userrole ADD VALUE IF NOT EXISTS 'STAFF'"))
    await create_tables()
    if engine.dialect.name == "postgresql":
        async with engine.begin() as conn:
            await conn.execute(text("ALTER TABLE IF EXISTS users ADD COLUMN IF NOT EXISTS session_token VARCHAR(64)"))
            await conn.execute(text("ALTER TABLE IF EXISTS students ADD COLUMN IF NOT EXISTS user_id VARCHAR(36)"))
            await conn.execute(text("ALTER TABLE IF EXISTS students ADD COLUMN IF NOT EXISTS assigned_route_id VARCHAR(36)"))
            await conn.execute(text("ALTER TABLE IF EXISTS staff ADD COLUMN IF NOT EXISTS assigned_route_id VARCHAR(36)"))
    elif engine.dialect.name == "sqlite":
        async with engine.begin() as conn:
            cols = (await conn.execute(text("PRAGMA table_info(students)"))).fetchall()
            if cols and not any(col[1] == "user_id" for col in cols):
                await conn.execute(text("ALTER TABLE students ADD COLUMN user_id VARCHAR(36)"))
            if cols and not any(col[1] == "assigned_route_id" for col in cols):
                await conn.execute(text("ALTER TABLE students ADD COLUMN assigned_route_id VARCHAR(36)"))
            staff_cols = (await conn.execute(text("PRAGMA table_info(staff)"))).fetchall()
            if staff_cols and not any(col[1] == "assigned_route_id" for col in staff_cols):
                await conn.execute(text("ALTER TABLE staff ADD COLUMN assigned_route_id VARCHAR(36)"))
    logger.info("✅ Database tables created / verified")

    # Seed demo data on first run
    from app.seed import seed_demo_data
    await seed_demo_data()

    # Ensure existing anchor admin (`microsoftsanket72@gmail.com`) and all future admins
    # run in their own isolated schema/database, and verify columns on all registered tenants.
    await migrate_anchor_admin_to_tenant()
    for tenant in await list_registered_tenants():
        await ensure_tenant_storage(tenant.schema_name)

    register_tenant_session_hooks()
    register_firebase_sync_hooks()
    schedule_firebase_sync(all_tenants=True)

    yield
    await dispose_tenant_engines()
    logger.info("🛑 Shutting down YellowBird API")


app = FastAPI(
    title=settings.APP_NAME,
    version=settings.APP_VERSION,
    description="Real-Time School Bus Tracking & Fleet Management Platform",
    contact={
        "name": "Sanket Zinjurke",
        "email": "sanketzinjurke83@gmail.com",
    },
    license_info={
        "name": "Proprietary Commercial License — All Rights Reserved to Sanket Zinjurke",
        "url": "https://github.com/sankettt27/Yellow-Bird/blob/main/LICENSE",
    },
    lifespan=lifespan,
    docs_url="/docs",
    redoc_url="/redoc",
)

app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"https?://.*|capacitor://.*|http://localhost.*",
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


# Global Exception Handler
@app.exception_handler(Exception)
async def global_exception_handler(request: Request, exc: Exception):
    logger.error(f"Unhandled error: {exc}", exc_info=True)
    return JSONResponse(
        status_code=500,
        content={"detail": "Internal server error"},
    )


# Mount API Routes
app.include_router(route_reviews.router, prefix=settings.API_PREFIX)
app.include_router(coordinators.router, prefix=settings.API_PREFIX)
app.include_router(auth.router, prefix=settings.API_PREFIX)
app.include_router(schools.router, prefix=settings.API_PREFIX)
app.include_router(buses.router, prefix=settings.API_PREFIX)
app.include_router(dashboard.router, prefix=settings.API_PREFIX)
app.include_router(tracking.router, prefix=settings.API_PREFIX)
app.include_router(users.router, prefix=settings.API_PREFIX)
app.include_router(drivers.router, prefix=settings.API_PREFIX)
app.include_router(staff.router, prefix=settings.API_PREFIX)
app.include_router(students.router, prefix=settings.API_PREFIX)
app.include_router(routes.router, prefix=settings.API_PREFIX)
app.include_router(parents.router, prefix=settings.API_PREFIX)
app.include_router(driver_routes.router, prefix=settings.API_PREFIX)
app.include_router(notifications.router, prefix=settings.API_PREFIX)
app.include_router(reports.router, prefix=settings.API_PREFIX)
app.include_router(admin_settings.router, prefix=settings.API_PREFIX)


@app.get("/health")
async def health_check():
    """Health check endpoint."""
    return {
        "status": "healthy",
        "app": settings.APP_NAME,
        "version": settings.APP_VERSION,
        "schema_mode": "schema_translate_map",
    }
