import sqlite3
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

from sqlalchemy import event, select
from sqlalchemy.engine import Engine
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

import app.core.database as db_mod
import app.core.tenant_db as tenant_mod
import app.models  # noqa: F401 - register all ORM tables on Base.metadata
from app.models.bus import Bus
from app.models.coordinator import CoordinatorAssignment, RouteReview
from app.models.device_token import DeviceToken
from app.models.driver import Driver
from app.models.enums import (
    BusStatus,
    DriverStatus,
    NotificationType,
    RouteStatus,
    TripStatus,
    TripType,
    UserRole,
)
from app.models.notification import Notification
from app.models.parent import Parent
from app.models.password_reset import PasswordResetToken
from app.models.route import BusStop, Route, RouteProgress, RouteStop
from app.models.school import School
from app.models.staff import Staff
from app.models.student import Student
from app.models.tenant import RegistryBase
from app.models.trip import Trip, TripLocation
from app.models.user import User


class TenantMigrationFKTests(unittest.IsolatedAsyncioTestCase):
    async def test_anchor_admin_migration_respects_foreign_keys(self) -> None:
        with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmpdir:
            central_db = Path(tmpdir) / "central.db"
            central_engine = create_async_engine(
                f"sqlite+aiosqlite:///{central_db.as_posix()}",
                connect_args={"check_same_thread": False},
            )
            central_session_factory = async_sessionmaker(
                central_engine, class_=AsyncSession, expire_on_commit=False
            )

            def _enable_sqlite_fk(dbapi_connection, _connection_record):
                if isinstance(dbapi_connection, sqlite3.Connection) or hasattr(
                    dbapi_connection, "execute"
                ):
                    cursor = dbapi_connection.cursor()
                    cursor.execute("PRAGMA foreign_keys=ON")
                    cursor.close()

            event.listen(Engine, "connect", _enable_sqlite_fk)
            try:
                async with central_engine.begin() as conn:
                    await conn.run_sync(db_mod.Base.metadata.create_all)
                    await conn.run_sync(RegistryBase.metadata.create_all)

                school_id = "school-anchor-1"
                super_id = "user-superadmin"
                admin_id = "user-anchor-admin"
                coord_id = "d63ccfd3-57c9-458b-8290-68b380c431c9"
                driver_user_id = "user-driver-1"
                driver_id = "driver-1"
                parent_user_id = "user-parent-1"
                parent_id = "parent-1"
                staff_user_id = "user-staff-1"
                staff_id = "staff-1"
                student_user_id = "user-student-1"
                student_id = "student-1"
                route_id = "route-1"
                stop_id = "stop-1"
                route_stop_id = "rs-1"
                bus_id = "f2eb2470-2342-4138-963e-0b59f5827b4c"
                review_id = "review-1"
                trip_id = "trip-1"
                progress_id = "progress-1"
                loc_id = "loc-1"
                notif_id = "notif-1"
                reset_id = "reset-1"
                device_id = "device-1"

                async with central_session_factory() as session:
                    session.add(School(id=school_id, name="Sapkal Knowledge Hub"))
                    await session.flush()

                    session.add_all(
                        [
                            User(
                                id=super_id,
                                school_id=None,
                                email="super@yellowbird.edu",
                                password_hash="hash",
                                full_name="Super Admin",
                                role=UserRole.SUPER_ADMIN,
                            ),
                            User(
                                id=admin_id,
                                school_id=school_id,
                                email="microsoftsanket72@gmail.com",
                                password_hash="hash",
                                full_name="Sanket Admin",
                                role=UserRole.SCHOOL_ADMIN,
                            ),
                            User(
                                id=coord_id,
                                school_id=school_id,
                                email="coord@skh.edu",
                                password_hash="hash",
                                full_name="Coordinator One",
                                role=UserRole.BUS_COORDINATOR,
                            ),
                            User(
                                id=driver_user_id,
                                school_id=school_id,
                                email="driver@skh.edu",
                                password_hash="hash",
                                full_name="Driver One",
                                role=UserRole.DRIVER,
                            ),
                            User(
                                id=parent_user_id,
                                school_id=school_id,
                                email="parent@skh.edu",
                                password_hash="hash",
                                full_name="Parent One",
                                role=UserRole.PARENT,
                            ),
                            User(
                                id=staff_user_id,
                                school_id=school_id,
                                email="staff@skh.edu",
                                password_hash="hash",
                                full_name="Staff One",
                                role=UserRole.STAFF,
                            ),
                            User(
                                id=student_user_id,
                                school_id=school_id,
                                email="student@skh.edu",
                                password_hash="hash",
                                full_name="Student One",
                                role=UserRole.STUDENT,
                            ),
                        ]
                    )
                    await session.flush()

                    session.add(
                        Route(
                            id=route_id,
                            school_id=school_id,
                            name="Ashok Nagar",
                            created_by=super_id,
                            status=RouteStatus.ACTIVE,
                        )
                    )
                    session.add(
                        BusStop(
                            id=stop_id,
                            school_id=school_id,
                            name="College Gate",
                            latitude=19.95,
                            longitude=73.60,
                            created_by=coord_id,
                        )
                    )
                    await session.flush()

                    session.add(
                        RouteStop(
                            id=route_stop_id,
                            route_id=route_id,
                            stop_id=stop_id,
                            sequence_order=0,
                        )
                    )
                    session.add(
                        Bus(
                            id=bus_id,
                            school_id=school_id,
                            bus_number="Bus 4",
                            registration_number="MH 41 2312",
                            assigned_route_id=route_id,
                            status=BusStatus.ACTIVE,
                        )
                    )
                    await session.flush()

                    session.add(
                        Driver(
                            id=driver_id,
                            user_id=driver_user_id,
                            assigned_bus_id=bus_id,
                            status=DriverStatus.AVAILABLE,
                        )
                    )
                    session.add(Parent(id=parent_id, user_id=parent_user_id))
                    session.add(
                        Staff(
                            id=staff_id,
                            school_id=school_id,
                            user_id=staff_user_id,
                            full_name="Staff One",
                            assigned_bus_id=bus_id,
                            assigned_route_id=route_id,
                        )
                    )
                    session.add(
                        Student(
                            id=student_id,
                            school_id=school_id,
                            user_id=student_user_id,
                            parent_id=parent_id,
                            full_name="Student One",
                            assigned_bus_id=bus_id,
                            assigned_route_id=route_id,
                        )
                    )
                    session.add(CoordinatorAssignment(user_id=coord_id, bus_id=bus_id))
                    session.add(
                        RouteReview(
                            id=review_id,
                            route_id=route_id,
                            reviewed_by=super_id,
                            decision="APPROVED",
                        )
                    )
                    await session.flush()

                    session.add(
                        Trip(
                            id=trip_id,
                            bus_id=bus_id,
                            driver_id=driver_id,
                            route_id=route_id,
                            trip_type=TripType.PICKUP,
                            status=TripStatus.IN_PROGRESS,
                        )
                    )
                    await session.flush()

                    session.add(
                        RouteProgress(
                            id=progress_id,
                            trip_id=trip_id,
                            route_id=route_id,
                            current_stop_index=0,
                        )
                    )
                    session.add(
                        TripLocation(
                            id=loc_id,
                            trip_id=trip_id,
                            latitude=19.95,
                            longitude=73.60,
                            recorded_at=datetime.now(timezone.utc),
                        )
                    )
                    session.add(
                        Notification(
                            id=notif_id,
                            school_id=school_id,
                            user_id=student_user_id,
                            trip_id=trip_id,
                            type=NotificationType.TRIP_STARTED,
                            title="Started",
                            message="Bus started",
                        )
                    )
                    session.add(
                        PasswordResetToken(
                            id=reset_id,
                            user_id=coord_id,
                            token="tok",
                            expires_at=datetime.now(timezone.utc),
                        )
                    )
                    session.add(
                        DeviceToken(
                            id=device_id,
                            user_id=student_user_id,
                            fcm_token="fcm-tok",
                            platform="android",
                        )
                    )
                    await session.commit()

                with (
                    patch.object(tenant_mod, "engine", central_engine),
                    patch.object(
                        tenant_mod, "async_session_factory", central_session_factory
                    ),
                    patch.object(tenant_mod, "_sqlite_engines", {}),
                    patch.object(tenant_mod, "_sqlite_session_factories", {}),
                    patch.object(tenant_mod, "_initialized_tenants", set()),
                    patch.object(tenant_mod, "_email_tenant_cache", {}),
                    patch.object(tenant_mod, "_user_tenant_cache", {}),
                ):
                    schema = await tenant_mod.migrate_anchor_admin_to_tenant()
                    self.assertIsNotNone(schema)

                    schema_second = await tenant_mod.migrate_anchor_admin_to_tenant()
                    self.assertEqual(schema, schema_second)

                    async with tenant_mod.open_tenant_session(schema) as t_db:
                        self.assertIsNotNone(await t_db.get(School, school_id))
                        self.assertIsNotNone(
                            await t_db.get(CoordinatorAssignment, coord_id)
                        )
                        copied_route = await t_db.get(Route, route_id)
                        self.assertIsNotNone(copied_route)
                        self.assertIsNone(copied_route.created_by)
                        copied_review = await t_db.get(RouteReview, review_id)
                        self.assertIsNotNone(copied_review)
                        self.assertIsNone(copied_review.reviewed_by)
                        copied_student = await t_db.get(Student, student_id)
                        self.assertEqual(copied_student.assigned_route_id, route_id)
                        copied_staff = await t_db.get(Staff, staff_id)
                        self.assertEqual(copied_staff.assigned_route_id, route_id)

                    async with central_session_factory() as c_db:
                        self.assertIsNone(await c_db.get(School, school_id))
                        self.assertIsNone(
                            await c_db.get(CoordinatorAssignment, coord_id)
                        )
                        remaining_super = (
                            await c_db.execute(select(User).where(User.id == super_id))
                        ).scalar_one_or_none()
                        self.assertIsNotNone(remaining_super)

                    for eng in list(tenant_mod._sqlite_engines.values()):
                        await eng.dispose()
            finally:
                await central_engine.dispose()
                event.remove(Engine, "connect", _enable_sqlite_fk)


if __name__ == "__main__":
    unittest.main()
