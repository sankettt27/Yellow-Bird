import unittest
from uuid import UUID, uuid4
from unittest.mock import AsyncMock, patch
from fastapi import HTTPException
from sqlalchemy import select
from sqlalchemy.ext.asyncio import create_async_engine, async_sessionmaker
from app.core.database import Base
from app.models import School, Bus, User, Route, RouteStop, Driver, UserRole
from app.api.routes.users import create_user
from app.schemas import UserCreate
from app.api.routes.route_reviews import inbox, review
from app.core.firebase_sync import sync_all_to_firebase


class RouteWorkflow(unittest.IsolatedAsyncioTestCase):
    async def test_collect_review_assign(self):
        engine = create_async_engine("sqlite+aiosqlite://")
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        async with async_sessionmaker(engine, expire_on_commit=False)() as db:
            school = School(name="Test school")
            db.add(school)
            await db.flush()
            bus = Bus(bus_number="A", school_id=school.id)
            admin = User(email="a@example.test", full_name="Admin", password_hash="-", role=UserRole.SCHOOL_ADMIN, school_id=school.id)
            db.add_all([bus, admin])
            await db.flush()
            account = await create_user(UserCreate(email="c@example.test", password="sample-password", full_name="Coordinator",
                                        role=UserRole.BUS_COORDINATOR, coordinator_bus_id=bus.id), db, admin)
            self.assertIsNone((await db.execute(select(Driver))).scalar_one_or_none())
            sid, rejected = uuid4(), uuid4()
            points = [dict(name="Second street", latitude=11, longitude=72), dict(name="First street", latitude=12, longitude=73)]
            docs = [dict(submission_id=str(i), stops=points, bus_id=bus.id, name="School route", submitted_at="2026-01-01") for i in (sid,rejected)]
            with patch('app.api.routes.route_reviews.read_coordinator_submissions', AsyncMock(return_value=docs)), patch(
                'app.api.routes.driver_routes.calculate_road_route', AsyncMock(return_value={})):
                self.assertEqual(len(await inbox(db, admin)), 2)
                self.assertIsNone(bus.assigned_route_id)
                outsider = User(role=UserRole.SCHOOL_ADMIN, school_id=str(uuid4()))
                self.assertEqual(await inbox(db, outsider), [])
                with self.assertRaises(HTTPException):
                    await review(UUID(account.id), sid, "approve", db, outsider)
                await review(UUID(account.id), rejected, "reject", db, admin)
                self.assertIsNone(bus.assigned_route_id)
                result = await review(UUID(account.id), sid, "approve", db, admin)
                self.assertEqual(bus.assigned_route_id, result["route_id"])
                self.assertEqual(await review(UUID(account.id), sid, "approve", db, admin), result)
                route = (await db.execute(select(Route))).scalar_one()
                self.assertEqual(route.created_by, account.id)
                from app.models import BusStop
                names = (await db.execute(select(BusStop.name).join(RouteStop).order_by(RouteStop.sequence_order))).scalars().all()
                self.assertEqual(names, [p["name"] for p in points])
                self.assertEqual(await inbox(db, admin), [])
                driver_user = User(email="d@example.test", full_name="Daily Driver", password_hash="-",
                                   role=UserRole.DRIVER, school_id=school.id)
                db.add(driver_user)
                await db.flush()
                db.add(Driver(user_id=driver_user.id, assigned_bus_id=bus.id))
                await db.flush()
                with patch('app.core.firebase_sync.is_firebase_configured', return_value=True), patch(
                    'app.core.firebase_sync.firebase_auth_batch_upsert', AsyncMock()) as auth, patch(
                    'app.core.firebase_sync.firestore_commit_writes', AsyncMock()) as writes:
                    await sync_all_to_firebase(db)
                    views = {(collection, uid): data for collection, uid, data in writes.await_args.kwargs['upserts']}
                    self.assertEqual(views['coordinator_views', account.id]['bus']['id'], bus.id)
                    self.assertNotIn(('driver_views', account.id), views)
                    self.assertEqual([s['name'] for s in views['driver_views', driver_user.id]['route']['stops']], names)
                    import json
                    claims = {u['localId']: json.loads(u['customAttributes']) for u in auth.await_args.args[0]}
                    self.assertEqual(claims[account.id]['role'], 'bus_coordinator')
                from app.api.routes.tracking import start_trip
                from app.schemas import TripCreate
                daily_driver = (await db.execute(select(Driver))).scalar_one()
                with patch('app.api.routes.tracking.sync_bus_status_to_firestore', AsyncMock()), patch(
                    'app.api.routes.tracking._dispatch_parent_push', AsyncMock()):
                    trip = await start_trip(TripCreate(bus_id=bus.id, driver_id=daily_driver.id, trip_type='MORNING'),
                                            db, driver_user)
                    self.assertEqual(trip.route_id, route.id)
        await engine.dispose()
