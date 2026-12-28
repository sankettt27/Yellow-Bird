import unittest
from datetime import datetime, timezone
from unittest.mock import AsyncMock, patch

from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.api.routes.tracking import (
    LiveTelemetrySyncPayload,
    get_active_trips,
    get_all_active_locations,
    get_trip,
    sync_live_telemetry,
)
from app.core.database import Base
from app.models import Bus, Driver, Route, School, User
from app.models.enums import BusStatus, RouteStatus, UserRole


class TrackingLiveSyncTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.engine = create_async_engine("sqlite+aiosqlite://")
        async with self.engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        self.session_factory = async_sessionmaker(self.engine, expire_on_commit=False)

    async def asyncTearDown(self):
        await self.engine.dispose()

    async def test_live_sync_mirrors_firestore_trips_and_active_feed(self):
        async with self.session_factory() as db:
            school = School(name="Sapkal Knowledge Hub")
            db.add(school)
            await db.flush()

            driver_user = User(
                email="driver@skh.test",
                full_name="Driver One",
                password_hash="-",
                role=UserRole.DRIVER,
                school_id=school.id,
            )
            student_user = User(
                email="student@skh.test",
                full_name="Student One",
                password_hash="-",
                role=UserRole.STUDENT,
                school_id=school.id,
            )
            db.add_all([driver_user, student_user])
            await db.flush()

            route = Route(
                school_id=school.id,
                name="Ashok Nagar Route",
                status=RouteStatus.ACTIVE,
                is_active=True,
            )
            db.add(route)
            await db.flush()

            bus = Bus(
                school_id=school.id,
                bus_number="Bus 4",
                status=BusStatus.ACTIVE,
                assigned_route_id=route.id,
            )
            db.add(bus)
            await db.flush()

            driver = Driver(user_id=driver_user.id, assigned_bus_id=bus.id)
            db.add(driver)
            await db.commit()

            now_ms = int(datetime.now(timezone.utc).timestamp() * 1000)

            with (
                patch(
                    "app.api.routes.tracking.sync_live_bus_to_firebase",
                    new=AsyncMock(),
                ),
                patch(
                    "app.api.routes.tracking.firestore_merge_fields",
                    new=AsyncMock(return_value=True),
                ) as merge_mock,
                patch(
                    "app.api.routes.tracking.firestore_list_collection",
                    new=AsyncMock(return_value=[]),
                ),
                patch(
                    "app.api.routes.tracking.read_rtdb_live_buses",
                    new=AsyncMock(
                        return_value={
                            bus.id: {
                                "bus_id": bus.id,
                                "latitude": 19.95,
                                "longitude": 73.60,
                                "speed": "bad-speed-value",
                                "updated_at_ms": "9999999999999999",
                            }
                        }
                    ),
                ),
            ):
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus.id,
                        trip_id="trip-sync-1",
                        event_type="TRIP_STARTED",
                        latitude=19.95,
                        longitude=73.60,
                        speed=12.0,
                        status="in_progress",
                        service_state="active",
                        route_id=route.id,
                        route_name=route.name,
                        direction="HOME_TO_COLLEGE",
                        upcoming_stop_name="Gate 1",
                        timestamp_ms=now_ms,
                    ),
                    db=db,
                    current_user=driver_user,
                )

                self.assertEqual(merge_mock.await_count, 1)
                col, doc_id, fields = merge_mock.await_args.args
                self.assertEqual(col, "trips")
                self.assertEqual(doc_id, "trip-sync-1")
                self.assertEqual(fields["status"], "in_progress")
                self.assertEqual(fields["school_id"], school.id)

                active_items = await get_active_trips(db=db, current_user=student_user)
                self.assertEqual(len(active_items), 1)
                self.assertEqual(active_items[0].id, "trip-sync-1")
                self.assertEqual(active_items[0].bus_number, "Bus 4")
                self.assertEqual(active_items[0].route_name, "Ashok Nagar Route")
                self.assertEqual(active_items[0].school_id, school.id)

                locations = await get_all_active_locations(db=db)
                self.assertIn(bus.id, locations)
                self.assertEqual(locations[bus.id]["speed"], 0.0)

                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus.id,
                        trip_id="trip-sync-1",
                        event_type="TRIP_ENDED",
                        status="completed",
                        service_state="stopped",
                        timestamp_ms=now_ms + 5000,
                    ),
                    db=db,
                    current_user=driver_user,
                )
                end_col, end_id, end_fields = merge_mock.await_args.args
                self.assertEqual(end_col, "trips")
                self.assertEqual(end_id, "trip-sync-1")
                self.assertEqual(end_fields["status"], "completed")

    async def test_live_sync_records_trip_locations_and_rtdb_history_replay_fallback(self):
        async with self.session_factory() as db:
            school = School(name="Sapkal Replay Test")
            db.add(school)
            await db.flush()

            driver_user = User(
                email="replay_drv@skh.test",
                full_name="Replay Driver",
                password_hash="-",
                role=UserRole.DRIVER,
                school_id=school.id,
            )
            admin_user = User(
                email="replay_admin@skh.test",
                full_name="Replay Admin",
                password_hash="-",
                role=UserRole.SCHOOL_ADMIN,
                school_id=school.id,
            )
            db.add_all([driver_user, admin_user])
            await db.flush()

            route = Route(
                school_id=school.id,
                name="College Route",
                status=RouteStatus.ACTIVE,
                is_active=True,
            )
            db.add(route)
            await db.flush()

            bus = Bus(
                school_id=school.id,
                bus_number="BUS 1",
                status=BusStatus.ACTIVE,
                assigned_route_id=route.id,
            )
            db.add(bus)
            await db.flush()

            driver = Driver(user_id=driver_user.id, assigned_bus_id=bus.id)
            db.add(driver)
            await db.commit()

            base_ms = int(datetime.now(timezone.utc).timestamp() * 1000)

            with (
                patch("app.api.routes.tracking.sync_live_bus_to_firebase", new=AsyncMock()),
                patch("app.api.routes.tracking.firestore_merge_fields", new=AsyncMock(return_value=True)),
                patch("app.api.routes.tracking._emit_rider_trip_alerts", new=AsyncMock()),
                patch("app.api.routes.tracking.is_firebase_configured", return_value=False),
            ):
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus.id,
                        trip_id="trip-replay-1",
                        event_type="TRIP_STARTED",
                        latitude=19.9975,
                        longitude=73.7898,
                        speed=0.0,
                        status="in_progress",
                        service_state="active",
                        timestamp_ms=base_ms,
                    ),
                    db=db,
                    current_user=driver_user,
                )
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus.id,
                        trip_id="trip-replay-1",
                        event_type="LOCATION_UPDATE",
                        latitude=19.9985,
                        longitude=73.7920,
                        speed=28.0,
                        status="in_progress",
                        service_state="active",
                        timestamp_ms=base_ms + 5000,
                    ),
                    db=db,
                    current_user=driver_user,
                )
                # Duplicate fix (< 1.5s & < 5m) must be skipped cleanly
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus.id,
                        trip_id="trip-replay-1",
                        event_type="LOCATION_UPDATE",
                        latitude=19.9985,
                        longitude=73.7920,
                        speed=28.0,
                        status="in_progress",
                        service_state="active",
                        timestamp_ms=base_ms + 5500,
                    ),
                    db=db,
                    current_user=driver_user,
                )
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus.id,
                        trip_id="trip-replay-1",
                        event_type="TRIP_ENDED",
                        status="completed",
                        service_state="stopped",
                        timestamp_ms=base_ms + 15000,
                    ),
                    db=db,
                    current_user=driver_user,
                )

                trip_detail = await get_trip("trip-replay-1", db=db, current_user=admin_user)
                self.assertEqual(trip_detail["location_count"], 2)
                self.assertGreater(trip_detail["distance_km"], 0.1)
                self.assertEqual(trip_detail["avg_speed_kmh"], 28.0)

            # Verify RTDB bus_history backfill when trip has zero PG locations
            from app.models import Trip
            from app.models.enums import TripStatus

            rtdb_trip = Trip(
                id="trip-rtdb-only",
                bus_id=bus.id,
                driver_id=driver.id,
                route_id=route.id,
                status=TripStatus.COMPLETED,
                started_at=datetime.fromtimestamp((base_ms - 10_000) / 1000.0, tz=timezone.utc),
                ended_at=datetime.fromtimestamp((base_ms + 20_000) / 1000.0, tz=timezone.utc),
            )
            db.add(rtdb_trip)
            await db.commit()

            rtdb_mock_points = [
                {
                    "id": f"rtdb-{base_ms}",
                    "trip_id": "trip-rtdb-only",
                    "latitude": 19.9355,
                    "longitude": 73.5750,
                    "speed": 22.0,
                    "heading": 90.0,
                    "accuracy": 8.0,
                    "ts_ms": base_ms,
                    "recorded_dt": datetime.fromtimestamp(base_ms / 1000.0, tz=timezone.utc),
                    "recorded_at": datetime.fromtimestamp(base_ms / 1000.0, tz=timezone.utc).isoformat(),
                },
                {
                    "id": f"rtdb-{base_ms + 6000}",
                    "trip_id": "trip-rtdb-only",
                    "latitude": 19.9380,
                    "longitude": 73.5795,
                    "speed": 30.0,
                    "heading": 95.0,
                    "accuracy": 6.0,
                    "ts_ms": base_ms + 6000,
                    "recorded_dt": datetime.fromtimestamp((base_ms + 6000) / 1000.0, tz=timezone.utc),
                    "recorded_at": datetime.fromtimestamp((base_ms + 6000) / 1000.0, tz=timezone.utc).isoformat(),
                },
            ]
            with (
                patch("app.api.routes.tracking.is_firebase_configured", return_value=True),
                patch("app.api.routes.tracking.read_rtdb_bus_history", AsyncMock(return_value=rtdb_mock_points)),
            ):
                backfilled = await get_trip("trip-rtdb-only", db=db, current_user=admin_user)
                self.assertEqual(backfilled["location_count"], 2)
                self.assertGreater(backfilled["distance_km"], 0.4)
                self.assertEqual(backfilled["avg_speed_kmh"], 26.0)


if __name__ == "__main__":
    unittest.main()
