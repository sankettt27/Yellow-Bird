"""Apply the additive route collection migration before starting an updated API."""
import asyncio
from sqlalchemy import text
from app.core.database import engine
from app.models import CoordinatorAssignment, RouteReview


async def migrate():
    async with engine.begin() as conn:
        if conn.dialect.name == "postgresql":
            await conn.execute(text("ALTER TYPE userrole ADD VALUE IF NOT EXISTS 'BUS_COORDINATOR'"))
        for model in (CoordinatorAssignment, RouteReview):
            await conn.run_sync(lambda sync: model.__table__.create(sync, checkfirst=True))
    await engine.dispose()


if __name__ == "__main__":
    asyncio.run(migrate())
