import unittest
from unittest.mock import AsyncMock, patch
from fastapi import HTTPException
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.api.routes.drivers import DriverAssignmentSelectRequest, select_driver_assignment
from app.api.routes.tracking import LiveTelemetrySyncPayload, end_trip, start_trip, sync_live_telemetry
from app.core.database import Base
from app.models import Bus, Driver, Route, School, User
from app.models.enums import BusStatus, RouteStatus, UserRole
from app.schemas import TripCreate


class ActiveTripRouteLockTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.engine = create_async_engine("sqlite+aiosqlite://")
        async with self.engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        self.session_factory = async_sessionmaker(self.engine, expire_on_commit=False)

    async def asyncTearDown(self):
        await self.engine.dispose()

    async def _seed(self, db):
        school = School(name="Lock Test School")
        db.add(school)
        await db.flush()

        route1 = Route(
            school_id=school.id,
            name="Route 1",
            status=RouteStatus.ACTIVE,
            is_active=True,
        )
        route2 = Route(
            school_id=school.id,
            name="Route 2",
            status=RouteStatus.ACTIVE,
            is_active=True,
        )
        db.add_all([route1, route2])
        await db.flush()

        bus1 = Bus(
            school_id=school.id,
            bus_number="BUS-1",
            status=BusStatus.ACTIVE,
            assigned_route_id=route1.id,
        )
        bus2 = Bus(
            school_id=school.id,
            bus_number="BUS-2",
            status=BusStatus.ACTIVE,
            assigned_route_id=route2.id,
        )
        db.add_all([bus1, bus2])
        await db.flush()

        user1 = User(
            email="drv1@example.test",
            full_name="Driver One",
            password_hash="-",
            role=UserRole.DRIVER,
            school_id=school.id,
        )
        user2 = User(
            email="drv2@example.test",
            full_name="Driver Two",
            password_hash="-",
            role=UserRole.DRIVER,
            school_id=school.id,
        )
        db.add_all([user1, user2])
        await db.flush()

        drv1 = Driver(user_id=user1.id, assigned_bus_id=bus1.id)
        drv2 = Driver(user_id=user2.id, assigned_bus_id=bus2.id)
        db.add_all([drv1, drv2])
        await db.commit()
        return school, route1, route2, bus1, bus2, user1, user2, drv1, drv2

    async def test_route_locked_only_while_trip_is_in_progress(self):
        async with self.session_factory() as db:
            _, route1, route2, bus1, bus2, user1, user2, drv1, drv2 = await self._seed(db)

            with (
                patch("app.api.routes.drivers.schedule_firebase_sync"),
                patch("app.core.route_locks.is_firebase_configured", return_value=False),
                patch("app.api.routes.tracking.sync_bus_status_to_firestore", AsyncMock()),
                patch("app.api.routes.tracking._emit_rider_trip_alerts", AsyncMock()),
            ):
                # 1. Idle selection: Driver 2 can also select Route 1 before Driver 1 starts a trip.
                ws = await select_driver_assignment(
                    DriverAssignmentSelectRequest(bus_id=bus2.id, route_id=route1.id),
                    db,
                    user2,
                )
                self.assertEqual(ws["bus"]["assigned_route_id"], route1.id)

                # 2. Driver 1 starts a trip on Route 1.
                trip = await start_trip(
                    TripCreate(bus_id=bus1.id, driver_id=drv1.id, route_id=route1.id),
                    db,
                    user1,
                )

                # 3. Driver 2 cannot start a trip on Route 1 while Driver 1's trip is active.
                with self.assertRaises(HTTPException) as start_ctx:
                    await start_trip(
                        TripCreate(bus_id=bus2.id, driver_id=drv2.id, route_id=route1.id),
                        db,
                        user2,
                    )
                self.assertEqual(start_ctx.exception.status_code, 409)

                # 4. Driver 2 cannot select Route 1 either, even when targeting another bus.
                with self.assertRaises(HTTPException) as sel_ctx:
                    await select_driver_assignment(
                        DriverAssignmentSelectRequest(bus_id=bus2.id, route_id=route1.id),
                        db,
                        user2,
                    )
                self.assertEqual(sel_ctx.exception.status_code, 409)

                # 5. Driver 2 can switch to idle Route 2 and start a trip there.
                ws2 = await select_driver_assignment(
                    DriverAssignmentSelectRequest(bus_id=bus2.id, route_id=route2.id),
                    db,
                    user2,
                )
                self.assertEqual(ws2["bus"]["assigned_route_id"], route2.id)

                # 6. Driver 1 ends trip -> Route 1 unlocks immediately for Driver 2.
                await end_trip(trip.id, db, user1)
                ws_unlocked = await select_driver_assignment(
                    DriverAssignmentSelectRequest(bus_id=bus2.id, route_id=route1.id),
                    db,
                    user2,
                )
                self.assertEqual(ws_unlocked["bus"]["assigned_route_id"], route1.id)

    async def test_live_sync_and_firestore_conflict_lock_route(self):
        async with self.session_factory() as db:
            _, route1, route2, bus1, bus2, user1, user2, drv1, _ = await self._seed(db)

            with (
                patch("app.api.routes.drivers.schedule_firebase_sync"),
                patch("app.core.route_locks.is_firebase_configured", return_value=False),
                patch("app.api.routes.tracking.sync_live_bus_to_firebase", AsyncMock()),
                patch("app.api.routes.tracking._emit_rider_trip_alerts", AsyncMock()),
            ):
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id="fs-trip-101",
                        event_type="TRIP_STARTED",
                        status="in_progress",
                        service_state="active",
                        route_id=route1.id,
                        route_name=route1.name,
                    ),
                    db,
                    user1,
                )

                with self.assertRaises(HTTPException) as ctx:
                    await select_driver_assignment(
                        DriverAssignmentSelectRequest(bus_id=bus2.id, route_id=route1.id),
                        db,
                        user2,
                    )
                self.assertEqual(ctx.exception.status_code, 409)

                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id="fs-trip-101",
                        event_type="TRIP_ENDED",
                        status="completed",
                        service_state="stopped",
                    ),
                    db,
                    user1,
                )

                ws = await select_driver_assignment(
                    DriverAssignmentSelectRequest(bus_id=bus2.id, route_id=route1.id),
                    db,
                    user2,
                )
                self.assertEqual(ws["bus"]["assigned_route_id"], route1.id)

            fs_trip = [
                {
                    "id": "only-fs-trip",
                    "route_id": route2.id,
                    "bus_id": bus1.id,
                    "bus_number": "BUS-1",
                    "driver_id": drv1.id,
                    "driver_user_id": user1.id,
                    "status": "in_progress",
                }
            ]
            with (
                patch("app.api.routes.drivers.schedule_firebase_sync"),
                patch("app.core.route_locks.is_firebase_configured", return_value=True),
                patch("app.core.route_locks.firestore_query_active_route_trips", AsyncMock(return_value=fs_trip)),
            ):
                with self.assertRaises(HTTPException) as fs_ctx:
                    await select_driver_assignment(
                        DriverAssignmentSelectRequest(bus_id=bus2.id, route_id=route2.id),
                        db,
                        user2,
                    )
                self.assertEqual(fs_ctx.exception.status_code, 409)

                ws_self = await select_driver_assignment(
                    DriverAssignmentSelectRequest(bus_id=bus1.id, route_id=route2.id),
                    db,
                    user1,
                )
                self.assertEqual(ws_self["bus"]["assigned_route_id"], route2.id)
