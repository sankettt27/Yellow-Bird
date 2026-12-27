import unittest
from contextlib import asynccontextmanager
from unittest.mock import AsyncMock, patch

from fastapi import HTTPException
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.api.routes.auth import _authenticate_in_session
from app.core.database import Base, build_connect_args
from app.core.security import decode_access_token, hash_password, verify_password
from app.core import tenant_db as tenant_mod
from app.models import School, User
from app.models.enums import UserRole


class _ScalarResult:
    def __init__(self, value):
        self._value = value

    def scalar_one_or_none(self):
        return self._value


class _RecordingPostgresConn:
    def __init__(self, sql_log: list[str], *, has_local_enum: bool = True):
        self.sql_log = sql_log
        self.has_local_enum = has_local_enum

    async def execution_options(self, **kwargs):
        self.sql_log.append(f"OPTIONS:{kwargs}")
        return self

    async def execute(self, stmt, params=None):
        sql = str(stmt)
        self.sql_log.append(sql)
        if "FROM pg_type" in sql:
            return _ScalarResult(1 if self.has_local_enum else None)
        return _ScalarResult(None)

    async def run_sync(self, fn):
        self.sql_log.append(f"RUN_SYNC:{getattr(fn, '__name__', str(fn))}")


class _FakePostgresEngine:
    class _Dialect:
        name = "postgresql"

    dialect = _Dialect()

    def __init__(self, sql_log: list[str]):
        self.sql_log = sql_log

    @asynccontextmanager
    async def connect(self):
        yield _RecordingPostgresConn(self.sql_log)

    @asynccontextmanager
    async def begin(self):
        yield _RecordingPostgresConn(self.sql_log)


class TenantLoginSafetyTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.engine = create_async_engine("sqlite+aiosqlite://")
        async with self.engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        self.session_factory = async_sessionmaker(self.engine, expire_on_commit=False)

    async def asyncTearDown(self):
        await self.engine.dispose()

    def test_postgres_connect_args_disable_statement_caches(self):
        pg_args = build_connect_args("postgresql+asyncpg://user:pass@ep-demo-pooler.neon.tech/neondb")
        self.assertEqual(pg_args["statement_cache_size"], 0)
        self.assertEqual(pg_args["prepared_statement_cache_size"], 0)

        sqlite_args = build_connect_args("sqlite+aiosqlite:///./transport.db")
        self.assertEqual(sqlite_args, {"check_same_thread": False})

    async def test_postgres_open_tenant_session_binds_schema_translate_map(self):
        from sqlalchemy import text as sa_text

        sqlite_eng = create_async_engine("sqlite+aiosqlite://")
        async with sqlite_eng.begin() as conn:
            await conn.execute(sa_text("ATTACH DATABASE ':memory:' AS tenant_stm1"))
        teng = sqlite_eng.execution_options(schema_translate_map={None: "tenant_stm1"})
        async with teng.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)

        sqlite_sf = async_sessionmaker(sqlite_eng, expire_on_commit=False)

        class _PgProxyEngine:
            class _Dialect:
                name = "postgresql"

            dialect = _Dialect()

            def __init__(self, real_eng):
                self._real = real_eng

            def execution_options(self, **kw):
                return self._real.execution_options(**kw)

        try:
            with (
                patch.object(tenant_mod, "engine", _PgProxyEngine(sqlite_eng)),
                patch.object(tenant_mod, "async_session_factory", sqlite_sf),
                patch.object(
                    tenant_mod,
                    "ensure_tenant_storage",
                    new=AsyncMock(return_value="schema:tenant_stm1"),
                ),
            ):
                async with tenant_mod.open_tenant_session("tenant_stm1") as sess:
                    self.assertEqual(
                        sess.bind.sync_engine.get_execution_options().get("schema_translate_map"),
                        {None: "tenant_stm1"},
                    )
                    school = School(name="STM Tenant School")
                    sess.add(school)
                    await sess.flush()
                    user = User(
                        school_id=school.id,
                        email="stm@school.edu.in",
                        password_hash=hash_password("sanket123"),
                        full_name="STM User",
                        role=UserRole.STUDENT,
                        is_active=True,
                    )
                    sess.add(user)
                    await sess.commit()

                async with tenant_mod.open_tenant_session("tenant_stm1") as sess2:
                    with (
                        patch(
                            "app.api.routes.auth.sync_single_user_to_firebase",
                            new=AsyncMock(return_value=None),
                        ),
                        patch(
                            "app.api.routes.auth.create_firebase_custom_token",
                            return_value="fb-custom-token",
                        ),
                    ):
                        tok = await _authenticate_in_session(
                            sess2,
                            email_clean="stm@school.edu.in",
                            password="sanket123",
                            tenant_schema="tenant_stm1",
                        )
                    self.assertEqual(tok.user.email, "stm@school.edu.in")
        finally:
            await sqlite_eng.dispose()

    def test_verify_password_handles_corrupted_hashes_safely(self):
        hashed = hash_password("Secret@123")
        self.assertTrue(verify_password("Secret@123", hashed))
        self.assertFalse(verify_password("Wrong@123", hashed))
        self.assertFalse(verify_password("Secret@123", ""))
        self.assertFalse(verify_password("Secret@123", None))  # type: ignore[arg-type]
        self.assertFalse(verify_password("Secret@123", "not-a-valid-bcrypt-hash"))
        self.assertFalse(verify_password("", hashed))

    async def test_authenticate_in_session_rejects_corrupted_hash_with_401(self):
        async with self.session_factory() as db:
            school = School(name="Safety Test School")
            db.add(school)
            await db.flush()
            user = User(
                school_id=school.id,
                email="sanketzinjurke@gmail.com",
                password_hash="invalid_legacy_hash",
                full_name="Sanket Test",
                role=UserRole.STUDENT,
                is_active=True,
            )
            db.add(user)
            await db.commit()

            with patch(
                "app.api.routes.auth.firebase_verify_password",
                new=AsyncMock(return_value=None),
            ):
                with self.assertRaises(HTTPException) as ctx:
                    await _authenticate_in_session(
                        db,
                        email_clean="sanketzinjurke@gmail.com",
                        password="sanket123",
                        tenant_schema="tenant_safetytest",
                    )
            self.assertEqual(ctx.exception.status_code, 401)

    async def test_authenticate_in_session_issues_tenant_token_when_valid(self):
        async with self.session_factory() as db:
            school = School(name="Valid Test School")
            db.add(school)
            await db.flush()
            user = User(
                school_id=school.id,
                email="validstudent@school.edu.in",
                password_hash=hash_password("sanket123"),
                full_name="Valid Student",
                role=UserRole.STUDENT,
                is_active=True,
            )
            db.add(user)
            await db.commit()

            with (
                patch(
                    "app.api.routes.auth.sync_single_user_to_firebase",
                    new=AsyncMock(return_value=None),
                ),
                patch(
                    "app.api.routes.auth.create_firebase_custom_token",
                    return_value="fb-custom-token",
                ),
            ):
                token_resp = await _authenticate_in_session(
                    db,
                    email_clean="validstudent@school.edu.in",
                    password="sanket123",
                    tenant_schema="tenant_validtest",
                )

            payload = decode_access_token(token_resp.access_token)
            self.assertIsNotNone(payload)
            self.assertEqual(payload["tenant"], "tenant_validtest")
            self.assertEqual(token_resp.user.email, "validstudent@school.edu.in")

    async def test_ensure_tenant_storage_postgres_upgrades_enums_and_user_columns(self):
        sql_log: list[str] = []
        fake_engine = _FakePostgresEngine(sql_log)
        with (
            patch.object(tenant_mod, "engine", fake_engine),
            patch.object(tenant_mod, "_initialized_tenants", set()),
        ):
            location = await tenant_mod.ensure_tenant_storage("tenant_demo123")

        self.assertEqual(location, "schema:tenant_demo123")
        joined = "\n".join(sql_log)
        self.assertIn('CREATE SCHEMA IF NOT EXISTS "tenant_demo123"', joined)
        self.assertIn('ALTER TYPE "tenant_demo123".userrole ADD VALUE IF NOT EXISTS \'BUS_COORDINATOR\'', joined)
        self.assertIn('ALTER TYPE "tenant_demo123".userrole ADD VALUE IF NOT EXISTS \'STUDENT\'', joined)
        self.assertIn('ALTER TYPE "tenant_demo123".userrole ADD VALUE IF NOT EXISTS \'STAFF\'', joined)
        self.assertIn('SET LOCAL search_path TO "tenant_demo123"', joined)
        self.assertIn("ALTER TABLE IF EXISTS users ADD COLUMN IF NOT EXISTS session_token VARCHAR(64)", joined)


if __name__ == "__main__":
    unittest.main()
