import unittest
from unittest.mock import AsyncMock, patch

from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.api.routes.coordinators import (
    CoordinatorApprovedRouteUpdate,
    update_approved_route,
)
from app.core.database import Base
from app.core.firebase_sync import sync_route_update_to_firebase
from app.models import (
    Bus,
    BusStop,
    CoordinatorAssignment,
    Driver,
    Route,
    RouteStop,
    School,
    Staff,
    Student,
    Trip,
    User,
)
from app.models.enums import BusStatus, RouteStatus, TripStatus, TripType, UserRole


class RouteUpdatePropagationTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.engine = create_async_engine("sqlite+aiosqlite://")
        async with self.engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        self.session_factory = async_sessionmaker(self.engine, expire_on_commit=False)

    async def asyncTearDown(self):
        await self.engine.dispose()

    async def test_coordinator_route_update_triggers_fast_targeted_sync(self):
        async with self.session_factory() as db:
            school = School(
                name="Sapkal Knowledge Hub",
                latitude=19.9355,
                longitude=73.5750,
            )
            db.add(school)
            await db.flush()

            coord_user = User(
                email="coord@skh.test",
                full_name="Coordinator One",
                password_hash="-",
                role=UserRole.BUS_COORDINATOR,
                school_id=school.id,
            )
            drv_user = User(
                email="drv@skh.test",
                full_name="Driver One",
                password_hash="-",
                role=UserRole.DRIVER,
                school_id=school.id,
            )
            stu_user = User(
                email="stu@skh.test",
                full_name="Student One",
                password_hash="-",
                role=UserRole.STUDENT,
                school_id=school.id,
            )
            stf_user = User(
                email="stf@skh.test",
                full_name="Staff One",
                password_hash="-",
                role=UserRole.STAFF,
                school_id=school.id,
            )
            db.add_all([coord_user, drv_user, stu_user, stf_user])
            await db.flush()

            route = Route(
                school_id=school.id,
                name="Ashok Nagar Route",
                status=RouteStatus.ACTIVE,
                is_active=True,
                version=1,
            )
            db.add(route)
            await db.flush()

            s1 = BusStop(school_id=school.id, name="Ashok nagar stop", latitude=19.99, longitude=73.76)
            s2 = BusStop(school_id=school.id, name="Police Chauki", latitude=19.98, longitude=73.75)
            s3 = BusStop(school_id=school.id, name="College Campus", latitude=19.9355, longitude=73.5750)
            db.add_all([s1, s2, s3])
            await db.flush()
            db.add_all(
                [
                    RouteStop(route_id=route.id, stop_id=s1.id, sequence_order=1),
                    RouteStop(route_id=route.id, stop_id=s2.id, sequence_order=2),
                    RouteStop(route_id=route.id, stop_id=s3.id, sequence_order=3),
                ]
            )

            bus = Bus(
                school_id=school.id,
                bus_number="BUS 1",
                status=BusStatus.ON_TRIP,
                assigned_route_id=route.id,
            )
            db.add(bus)
            await db.flush()

            drv = Driver(user_id=drv_user.id, assigned_bus_id=bus.id)
            assign = CoordinatorAssignment(user_id=coord_user.id, bus_id=bus.id)
            db.add_all([drv, assign])
            await db.flush()

            stu = Student(
                user_id=stu_user.id,
                school_id=school.id,
                full_name="Student One",
                assigned_bus_id=bus.id,
                assigned_route_id=route.id,
                pickup_stop_id=s1.id,
            )
            stf = Staff(
                user_id=stf_user.id,
                school_id=school.id,
                full_name="Staff One",
                assigned_bus_id=bus.id,
                assigned_route_id=route.id,
                pickup_stop_id=s2.id,
            )
            trip = Trip(
                bus_id=bus.id,
                driver_id=drv.id,
                route_id=route.id,
                status=TripStatus.IN_PROGRESS,
                trip_type=TripType.PICKUP,
            )
            db.add_all([stu, stf, trip])
            await db.commit()

            merged_calls = []

            async def fake_merge(collection, doc_id, data):
                merged_calls.append((collection, doc_id, data))
                return True

            active_trip_mock = [
                {
                    "_doc_id": trip.id,
                    "id": trip.id,
                    "bus_id": bus.id,
                    "route_id": route.id,
                    "direction": "HOME_TO_COLLEGE",
                    "stop_timeline": [
                        {
                            "stop_id": s1.id,
                            "stop_name": "Ashok nagar stop",
                            "latitude": 19.99,
                            "longitude": 73.76,
                            "sequence_order": 1,
                            "travel_sequence": 1,
                            "direction": "HOME_TO_COLLEGE",
                            "status": "COVERED",
                            "actual_arrival_at": "2026-12-28T05:00:00+00:00",
                            "actual_departure_at": "2026-12-28T05:01:00+00:00",
                        },
                        {
                            "stop_id": s2.id,
                            "stop_name": "Police Chauki",
                            "latitude": 19.98,
                            "longitude": 73.75,
                            "sequence_order": 2,
                            "travel_sequence": 2,
                            "direction": "HOME_TO_COLLEGE",
                            "status": "UPCOMING",
                        },
                        {
                            "stop_id": s3.id,
                            "stop_name": "College Campus",
                            "latitude": 19.9355,
                            "longitude": 73.5750,
                            "sequence_order": 3,
                            "travel_sequence": 3,
                            "direction": "HOME_TO_COLLEGE",
                            "status": "DESTINATION",
                        },
                    ],
                }
            ]

            with (
                patch("app.api.routes.coordinators._calculate_and_store_route", AsyncMock(return_value={})),
                patch("app.api.routes.coordinators.manager.broadcast_event", AsyncMock()) as ws_mock,
                patch("app.core.firebase_sync.is_firebase_configured", return_value=True),
                patch("app.core.firebase_sync.firestore_merge_fields", side_effect=fake_merge),
                patch("app.core.firebase_sync.firestore_commit_writes", AsyncMock(return_value=True)) as commit_mock,
                patch("app.core.firebase_sync.firestore_query_active_route_trips", AsyncMock(return_value=active_trip_mock)),
                patch("app.core.firebase_sync.sync_live_bus_to_firebase", AsyncMock(return_value=True)) as live_bus_mock,
                patch("app.core.firebase_sync.sync_all_to_firebase", AsyncMock()) as full_sync_mock,
            ):
                resp = await update_approved_route(
                    route.id,
                    CoordinatorApprovedRouteUpdate(
                        name="Ashok Nagar Express",
                        stops=[
                            {"name": "Ashok nagar stop", "latitude": 19.99, "longitude": 73.76},
                            {"name": "Gangapur Naka", "latitude": 19.985, "longitude": 73.74},
                            {"name": "Police Chauki", "latitude": 19.98, "longitude": 73.75},
                            {"name": "College Campus", "latitude": 19.9355, "longitude": 73.5750},
                        ],
                    ),
                    db,
                    coord_user,
                )

            full_sync_mock.assert_not_awaited()
            self.assertEqual(resp["status"], "updated")
            self.assertEqual(resp["route"]["version"], 2)
            self.assertEqual([s["name"] for s in resp["route"]["stops"]], [
                "Ashok nagar stop",
                "Gangapur Naka",
                "Police Chauki",
                "College Campus",
            ])

            by_target = {(col, doc_id): data for col, doc_id, data in merged_calls}
            self.assertIn(("routes", route.id), by_target)
            self.assertEqual(by_target[("routes", route.id)]["version"], 2)
            self.assertIn(("buses", bus.id), by_target)
            self.assertIn(("driver_views", drv_user.id), by_target)
            self.assertEqual(len(by_target[("driver_views", drv_user.id)]["authorized_buses"]), 1)
            self.assertIn(("coordinator_views", coord_user.id), by_target)
            self.assertIn(("trips", trip.id), by_target)
            rebuilt_tl = by_target[("trips", trip.id)]["stop_timeline"]
            self.assertEqual([s["stop_name"] for s in rebuilt_tl], [
                "Ashok nagar stop",
                "Gangapur Naka",
                "Police Chauki",
                "College Campus",
            ])
            self.assertEqual(rebuilt_tl[0]["status"], "COVERED")
            self.assertEqual(rebuilt_tl[1]["status"], "UPCOMING")
            self.assertEqual(rebuilt_tl[3]["status"], "DESTINATION")

            upserts = commit_mock.await_args.kwargs["upserts"]
            self.assertEqual({(c, doc_id) for c, doc_id, _ in upserts}, {
                ("rider_views", stu_user.id),
                ("rider_views", stf_user.id),
            })
            live_bus_mock.assert_awaited()
            ws_mock.assert_awaited()
            self.assertEqual(ws_mock.await_args.kwargs["event_type"], "ROUTE_UPDATED")
            self.assertEqual(ws_mock.await_args.kwargs["payload"]["version"], 2)
