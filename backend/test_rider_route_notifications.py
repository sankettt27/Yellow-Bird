import io
import unittest
from unittest.mock import AsyncMock, patch

import openpyxl
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.api.routes.staff import create_staff, upload_staff
from app.api.routes.students import create_student, update_student
from app.api.routes.tracking import LiveTelemetrySyncPayload, start_trip, sync_live_telemetry
from app.core.database import Base
from app.core.firebase_sync import sync_all_to_firebase
from app.core.rider_provisioning import build_rider_template_bytes
from app.models import Bus, BusStop, Driver, Notification, Route, RouteStop, School, Staff, Student, User
from app.models.enums import BusStatus, NotificationType, RouteStatus, UserRole
from app.schemas import StaffCreate, StudentCreate, StudentUpdate, TripCreate


class RiderAssignedRouteNotificationTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.engine = create_async_engine("sqlite+aiosqlite://")
        async with self.engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        self.session_factory = async_sessionmaker(self.engine, expire_on_commit=False)

    async def asyncTearDown(self):
        await self.engine.dispose()

    async def _seed_school(self, db):
        school = School(name="Route Alert Academy")
        db.add(school)
        await db.flush()

        admin = User(
            email="admin@alerts.test",
            full_name="Admin",
            password_hash="-",
            role=UserRole.SCHOOL_ADMIN,
            school_id=school.id,
        )
        route1 = Route(
            school_id=school.id,
            name="Ashok Nagar Route",
            status=RouteStatus.ACTIVE,
            is_active=True,
        )
        route2 = Route(
            school_id=school.id,
            name="Nashik Road Route",
            status=RouteStatus.ACTIVE,
            is_active=True,
        )
        bus1 = Bus(
            school_id=school.id,
            bus_number="BUS-01",
            status=BusStatus.ACTIVE,
            assigned_route_id=route1.id,
        )
        bus2 = Bus(
            school_id=school.id,
            bus_number="BUS-02",
            status=BusStatus.ACTIVE,
            assigned_route_id=route2.id,
        )
        drv_user = User(
            email="driver@alerts.test",
            full_name="Driver Ramesh",
            password_hash="-",
            role=UserRole.DRIVER,
            school_id=school.id,
        )
        db.add_all([admin, route1, route2, bus1, bus2, drv_user])
        await db.flush()

        drv = Driver(user_id=drv_user.id, assigned_bus_id=bus1.id)
        db.add(drv)
        await db.commit()
        return school, admin, route1, route2, bus1, bus2, drv_user, drv

    async def test_student_staff_route_assignment_and_trip_start_notifications(self):
        async with self.session_factory() as db:
            school, admin, route1, route2, bus1, bus2, drv_user, drv = await self._seed_school(db)

            with (
                patch("app.api.routes.students.sync_single_user_to_firebase", AsyncMock()),
                patch("app.api.routes.students.schedule_firebase_sync"),
                patch("app.api.routes.staff.sync_single_user_to_firebase", AsyncMock()),
                patch("app.api.routes.staff.schedule_firebase_sync"),
            ):
                # Student A: assigned Route 1 only (no bus assigned)
                stu_a = await create_student(
                    StudentCreate(
                        full_name="Aarav Student",
                        class_name="Grade 8",
                        assigned_route_id=route1.id,
                        email="aarav@alerts.test",
                        password="Password123",
                    ),
                    db,
                    admin,
                )
                self.assertEqual(stu_a.assigned_route_id, route1.id)

                # Staff B: assigned Route 1 + Bus 2
                stf_b = await create_staff(
                    StaffCreate(
                        full_name="Priya Staff",
                        assigned_bus_id=bus2.id,
                        assigned_route_id=route1.id,
                        email="priya@alerts.test",
                        password="Password123",
                    ),
                    db,
                    admin,
                )
                self.assertEqual(stf_b.assigned_route_id, route1.id)

                # Student C: bus-only (Bus 1, no explicit route) -> legacy compatibility
                stu_c = await create_student(
                    StudentCreate(
                        full_name="Rohan BusOnly",
                        assigned_bus_id=bus1.id,
                        email="rohan@alerts.test",
                        password="Password123",
                    ),
                    db,
                    admin,
                )

                # Student D: assigned Bus 1 BUT explicit Route 2 -> should NOT receive Route 1 start alert
                stu_d = await create_student(
                    StudentCreate(
                        full_name="Meera OtherRoute",
                        assigned_bus_id=bus1.id,
                        assigned_route_id=route2.id,
                        email="meera@alerts.test",
                        password="Password123",
                    ),
                    db,
                    admin,
                )

                # Verify update_student updates assigned_route_id cleanly
                updated_d = await update_student(
                    stu_d.id,
                    StudentUpdate(assigned_route_id=route2.id),
                    db,
                    admin,
                )
                self.assertEqual(updated_d.assigned_route_id, route2.id)

            # Driver starts trip on Route 1 using Bus 1 -> A, B, C receive TRIP_STARTED notifications; D does not.
            with (
                patch("app.api.routes.tracking.sync_bus_status_to_firestore", AsyncMock()),
                patch("app.api.routes.tracking.is_firebase_configured", return_value=True),
                patch("app.api.routes.tracking.firestore_commit_writes", AsyncMock()) as fs_writes,
                patch("app.api.routes.tracking._dispatch_parent_push", AsyncMock()),
            ):
                trip = await start_trip(
                    TripCreate(bus_id=bus1.id, driver_id=drv.id, route_id=route1.id),
                    db,
                    drv_user,
                )
                notifs = (
                    await db.execute(select(Notification).where(Notification.trip_id == trip.id))
                ).scalars().all()
                notified_uids = {n.user_id for n in notifs}
                self.assertEqual(notified_uids, {stu_a.user_id, stf_b.user_id, stu_c.user_id})
                self.assertTrue(all(n.type == NotificationType.TRIP_STARTED for n in notifs))
                self.assertEqual(len(fs_writes.await_args.kwargs["upserts"]), 3)

            # Verify sync_live_telemetry (Driver APK flow) also alerts Route 2 students on Route 2 start.
            with (
                patch("app.api.routes.tracking.sync_live_bus_to_firebase", AsyncMock()),
                patch("app.api.routes.tracking.is_firebase_configured", return_value=True),
                patch("app.api.routes.tracking.firestore_commit_writes", AsyncMock()),
                patch("app.api.routes.tracking._dispatch_parent_push", AsyncMock()),
            ):
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id="apk-trip-route2",
                        event_type="TRIP_STARTED",
                        status="in_progress",
                        service_state="active",
                        route_id=route2.id,
                        route_name=route2.name,
                    ),
                    db,
                    drv_user,
                )
                notifs2 = (
                    await db.execute(select(Notification).where(Notification.trip_id == "apk-trip-route2"))
                ).scalars().all()
                self.assertEqual({n.user_id for n in notifs2}, {stu_d.user_id, stu_c.user_id})

            # Verify Firebase rider_views sync carries explicit assigned_route_id / assigned_route_name
            with (
                patch("app.core.firebase_sync.is_firebase_configured", return_value=True),
                patch("app.core.firebase_sync.firebase_auth_batch_upsert", AsyncMock()),
                patch("app.core.firebase_sync.firestore_commit_writes", AsyncMock()) as sync_writes,
            ):
                await sync_all_to_firebase(db)
                rider_views = {
                    uid: data
                    for col, uid, data in sync_writes.await_args.kwargs["upserts"]
                    if col == "rider_views"
                }
                self.assertEqual(rider_views[stu_a.user_id]["assigned_route_id"], route1.id)
                self.assertEqual(rider_views[stu_a.user_id]["assigned_route_name"], route1.name)
                self.assertEqual(rider_views[stf_b.user_id]["assigned_route_id"], route1.id)

    async def test_bulk_template_and_import_support_assigned_bus_route(self):
        template_bytes = build_rider_template_bytes(include_class=True)
        wb = openpyxl.load_workbook(io.BytesIO(template_bytes))
        headers = [c.value for c in wb.active[1]]
        self.assertEqual(
            headers,
            ["Full Name", "Class", "Assigned Bus", "Assigned Bus Route", "Email", "Password"],
        )

        async with self.session_factory() as db:
            _, admin, route1, _, bus1, _, _, _ = await self._seed_school(db)

            up_wb = openpyxl.Workbook()
            ws = up_wb.active
            ws.append(["Full Name", "Assigned Bus", "Assigned Bus Route", "Email", "Password"])
            ws.append(["Kavita Staff", bus1.bus_number, route1.name, "kavita@alerts.test", "Staff@123"])
            buf = io.BytesIO()
            up_wb.save(buf)

            class _FakeUpload:
                filename = "staff.xlsx"

                def __init__(self, content: bytes):
                    self._content = content

                async def read(self) -> bytes:
                    return self._content

            with (
                patch("app.api.routes.staff.sync_single_user_to_firebase", AsyncMock()),
                patch("app.api.routes.staff.schedule_firebase_sync"),
            ):
                res = await upload_staff(_FakeUpload(buf.getvalue()), db, admin)

            self.assertEqual(res["added"], 1)
            staff_row = (
                await db.execute(select(Staff).where(Staff.full_name == "Kavita Staff"))
            ).scalar_one()
            self.assertEqual(staff_row.assigned_route_id, route1.id)
            self.assertEqual(staff_row.assigned_bus_id, bus1.id)

    async def test_home_to_college_notifies_all_route_riders_once_on_second_stop(self):
        async with self.session_factory() as db:
            school, admin, route1, route2, bus1, bus2, drv_user, drv = await self._seed_school(db)

            # Seed ordered stops on route1: Stop 1 -> Stop 2 -> Stop 3 -> College
            stops = [
                BusStop(school_id=school.id, name="Dwarka Circle", latitude=19.98, longitude=73.79),
                BusStop(school_id=school.id, name="CBS Stand", latitude=20.00, longitude=73.78),
                BusStop(school_id=school.id, name="Gangapur Naka", latitude=20.01, longitude=73.76),
                BusStop(school_id=school.id, name="Sapkal College", latitude=20.02, longitude=73.68),
            ]
            # Seed a 2-stop route on route2: Origin -> College
            r2_stops = [
                BusStop(school_id=school.id, name="Bytco Point", latitude=19.95, longitude=73.83),
                BusStop(school_id=school.id, name="Sapkal College Gate", latitude=20.02, longitude=73.68),
            ]
            db.add_all(stops + r2_stops)
            await db.flush()

            for idx, st in enumerate(stops):
                db.add(RouteStop(route_id=route1.id, stop_id=st.id, sequence_order=idx))
            for idx, st in enumerate(r2_stops):
                db.add(RouteStop(route_id=route2.id, stop_id=st.id, sequence_order=idx))
            await db.commit()

            with (
                patch("app.api.routes.students.sync_single_user_to_firebase", AsyncMock()),
                patch("app.api.routes.students.schedule_firebase_sync"),
                patch("app.api.routes.staff.sync_single_user_to_firebase", AsyncMock()),
                patch("app.api.routes.staff.schedule_firebase_sync"),
            ):
                stu1 = await create_student(
                    StudentCreate(
                        full_name="Student Route1",
                        class_name="TE AI&DS",
                        assigned_route_id=route1.id,
                        email="stu_r1@alerts.test",
                        password="Password123",
                    ),
                    db,
                    admin,
                )
                stf1 = await create_staff(
                    StaffCreate(
                        full_name="Staff Route1",
                        assigned_route_id=route1.id,
                        email="stf_r1@alerts.test",
                        password="Password123",
                    ),
                    db,
                    admin,
                )
                stu2 = await create_student(
                    StudentCreate(
                        full_name="Student Route2",
                        class_name="BE AI&DS",
                        assigned_route_id=route2.id,
                        email="stu_r2@alerts.test",
                        password="Password123",
                    ),
                    db,
                    admin,
                )

            with (
                patch("app.api.routes.tracking.sync_live_bus_to_firebase", AsyncMock()),
                patch("app.api.routes.tracking.is_firebase_configured", return_value=True),
                patch("app.api.routes.tracking.firestore_commit_writes", AsyncMock()),
                patch("app.api.routes.tracking.firestore_merge_fields", AsyncMock()),
                patch("app.api.routes.tracking._dispatch_parent_push", AsyncMock()),
            ):
                trip_id = "trip-home-to-clg-1"
                # 1. Trip started -> 1st notification only (TRIP_STARTED)
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id=trip_id,
                        event_type="TRIP_STARTED",
                        status="in_progress",
                        service_state="active",
                        route_id=route1.id,
                        route_name=route1.name,
                        direction="HOME_TO_COLLEGE",
                        upcoming_stop_name="Dwarka Circle",
                    ),
                    db,
                    drv_user,
                )
                t_notifs = (
                    await db.execute(select(Notification).where(Notification.trip_id == trip_id))
                ).scalars().all()
                self.assertEqual(len(t_notifs), 2)
                self.assertEqual({n.user_id for n in t_notifs}, {stu1.user_id, stf1.user_id})
                self.assertTrue(all(n.type == NotificationType.TRIP_STARTED for n in t_notifs))

                # 2. Stop #1 covered -> STILL no 2nd notification
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id=trip_id,
                        event_type="LOCATION_UPDATE",
                        status="in_progress",
                        service_state="active",
                        direction="HOME_TO_COLLEGE",
                        route_name=route1.name,
                        current_stop_name="Dwarka Circle",
                        upcoming_stop_name="CBS Stand",
                    ),
                    db,
                    drv_user,
                )
                t_notifs = (
                    await db.execute(select(Notification).where(Notification.trip_id == trip_id))
                ).scalars().all()
                self.assertEqual(len(t_notifs), 2)

                # 3. Stop #2 (CBS Stand) covered -> 2nd notification sent to all route1 Student & Staff
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id=trip_id,
                        event_type="LOCATION_UPDATE",
                        status="in_progress",
                        service_state="active",
                        direction="HOME_TO_COLLEGE",
                        route_name=route1.name,
                        current_stop_name="CBS Stand",
                        upcoming_stop_name="Gangapur Naka",
                    ),
                    db,
                    drv_user,
                )
                t_notifs = (
                    await db.execute(select(Notification).where(Notification.trip_id == trip_id))
                ).scalars().all()
                stop2_notifs = [n for n in t_notifs if n.type == NotificationType.BUS_NEAR_STOP]
                self.assertEqual({n.user_id for n in stop2_notifs}, {stu1.user_id, stf1.user_id})
                self.assertTrue(all("CBS Stand" in n.title for n in stop2_notifs))

                # 4. Subsequent pings at Stop #2 and Stop #3 do NOT duplicate notifications
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id=trip_id,
                        event_type="LOCATION_UPDATE",
                        status="in_progress",
                        service_state="active",
                        direction="HOME_TO_COLLEGE",
                        route_name=route1.name,
                        current_stop_name="Gangapur Naka",
                        upcoming_stop_name="Sapkal College",
                    ),
                    db,
                    drv_user,
                )
                t_notifs_after = (
                    await db.execute(select(Notification).where(Notification.trip_id == trip_id))
                ).scalars().all()
                self.assertEqual(len(t_notifs_after), 4)

                # 5. COLLEGE_TO_HOME must NOT trigger the Home-to-College 2nd-stop alert
                drop_trip_id = "trip-clg-to-home-1"
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id=drop_trip_id,
                        event_type="TRIP_STARTED",
                        status="in_progress",
                        service_state="active",
                        route_id=route1.id,
                        route_name=route1.name,
                        direction="COLLEGE_TO_HOME",
                        upcoming_stop_name="Sapkal College",
                    ),
                    db,
                    drv_user,
                )
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus1.id,
                        trip_id=drop_trip_id,
                        event_type="LOCATION_UPDATE",
                        status="in_progress",
                        service_state="active",
                        direction="COLLEGE_TO_HOME",
                        route_name=route1.name,
                        current_stop_name="Gangapur Naka",
                        upcoming_stop_name="CBS Stand",
                    ),
                    db,
                    drv_user,
                )
                drop_notifs = (
                    await db.execute(select(Notification).where(Notification.trip_id == drop_trip_id))
                ).scalars().all()
                self.assertEqual(len(drop_notifs), 2)
                self.assertTrue(all(n.type == NotificationType.TRIP_STARTED for n in drop_notifs))

                # 6. 2-stop route on HOME_TO_COLLEGE still triggers when Stop #2 covered (upcoming=None)
                drv2_user = User(
                    email="driver2@alerts.test",
                    full_name="Driver Suresh",
                    password_hash="-",
                    role=UserRole.DRIVER,
                    school_id=school.id,
                )
                db.add(drv2_user)
                await db.flush()
                db.add(Driver(user_id=drv2_user.id, assigned_bus_id=bus2.id))
                await db.commit()

                r2_trip_id = "trip-two-stop-r2"
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus2.id,
                        trip_id=r2_trip_id,
                        event_type="TRIP_STARTED",
                        status="in_progress",
                        service_state="active",
                        route_id=route2.id,
                        route_name=route2.name,
                        direction="HOME_TO_COLLEGE",
                        upcoming_stop_name="Bytco Point",
                    ),
                    db,
                    drv2_user,
                )
                await sync_live_telemetry(
                    LiveTelemetrySyncPayload(
                        bus_id=bus2.id,
                        trip_id=r2_trip_id,
                        event_type="LOCATION_UPDATE",
                        status="in_progress",
                        service_state="active",
                        direction="HOME_TO_COLLEGE",
                        route_name=route2.name,
                        current_stop_name="Sapkal College Gate",
                        upcoming_stop_name=None,
                    ),
                    db,
                    drv2_user,
                )
                r2_notifs = (
                    await db.execute(select(Notification).where(Notification.trip_id == r2_trip_id))
                ).scalars().all()
                self.assertEqual(
                    {n.type for n in r2_notifs},
                    {NotificationType.TRIP_STARTED, NotificationType.BUS_NEAR_STOP},
                )
                self.assertEqual({n.user_id for n in r2_notifs}, {stu2.user_id})
