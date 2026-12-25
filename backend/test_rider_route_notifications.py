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
from app.models import Bus, Driver, Notification, Route, School, Staff, Student, User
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
