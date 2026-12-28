"""
Firebase Admin Bridge — zero-extra-dependency integration using Service Account credentials.
Provides:
1. RS256 Firebase Custom Auth Tokens so existing PostgreSQL-managed Driver/Parent accounts
   sign directly into Firebase Auth without duplicating passwords.
2. FCM HTTP v1 push notifications for background Android alerts.
3. Optional Firestore live bus state mirror so Firebase-powered APKs and Web Admin stay in sync.
"""

import base64
from datetime import datetime, timezone
import json
import logging
import math
import time
import uuid
from functools import lru_cache
from pathlib import Path
from typing import Any

import httpx
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding

from app.core.config import get_settings

logger = logging.getLogger(__name__)

_GOOGLE_TOKEN_CACHE: dict[str, Any] = {"token": None, "expires_at": 0.0}
_FIREBASE_ID_CACHE: dict[str, tuple[str, float]] = {}
_IDENTITY_TOOLKIT_AUD = (
    "https://identitytoolkit.googleapis.com/"
    "google.identity.identitytoolkit.v1.IdentityToolkit"
)
_OAUTH_TOKEN_URL = "https://oauth2.googleapis.com/token"
_FIREBASE_SCOPES = (
    "https://www.googleapis.com/auth/cloud-platform "
    "https://www.googleapis.com/auth/identitytoolkit "
    "https://www.googleapis.com/auth/firebase.messaging "
    "https://www.googleapis.com/auth/datastore "
    "https://www.googleapis.com/auth/firebase.database "
    "https://www.googleapis.com/auth/userinfo.email"
)


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


@lru_cache(maxsize=1)
def _load_service_account() -> dict[str, Any] | None:
    settings = get_settings()
    raw = (settings.FIREBASE_SERVICE_ACCOUNT_JSON or "").strip()
    cred_path = (settings.FIREBASE_CREDENTIALS_PATH or "").strip()

    if not raw and cred_path:
        p = Path(cred_path)
        if p.is_file():
            raw = p.read_text(encoding="utf-8")

    if not raw:
        return None

    try:
        if not raw.startswith("{"):
            raw = base64.b64decode(raw).decode("utf-8")
        info = json.loads(raw)
        if info.get("client_email") and info.get("private_key"):
            return info
    except Exception as exc:
        logger.warning("Invalid Firebase service account configuration: %s", exc)
    return None


def is_firebase_configured() -> bool:
    return _load_service_account() is not None


def _sign_rs256_jwt(payload: dict[str, Any], private_key_pem: str) -> str:
    header = {"alg": "RS256", "typ": "JWT"}
    segments = (
        _b64url(json.dumps(header, separators=(",", ":")).encode("utf-8"))
        + "."
        + _b64url(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
    )
    key = serialization.load_pem_private_key(private_key_pem.encode("utf-8"), password=None)
    signature = key.sign(segments.encode("ascii"), padding.PKCS1v15(), hashes.SHA256())
    return f"{segments}.{_b64url(signature)}"


def create_firebase_custom_token(
    uid: str,
    role: str,
    school_id: str | None = None,
) -> str | None:
    """Mint a short-lived (1h) Firebase Custom Auth token signed with the service account."""
    sa = _load_service_account()
    if not sa or not uid:
        return None

    now = int(time.time())
    claims: dict[str, Any] = {"role": role}
    if school_id:
        claims["school_id"] = school_id

    payload = {
        "iss": sa["client_email"],
        "sub": sa["client_email"],
        "aud": _IDENTITY_TOOLKIT_AUD,
        "iat": now,
        "exp": now + 3600,
        "uid": uid,
        "claims": claims,
    }
    try:
        return _sign_rs256_jwt(payload, sa["private_key"])
    except Exception as exc:
        logger.warning("Failed to mint Firebase custom token: %s", exc)
        return None


async def _get_google_access_token() -> str | None:
    sa = _load_service_account()
    if not sa:
        return None

    now = time.time()
    if _GOOGLE_TOKEN_CACHE["token"] and now < _GOOGLE_TOKEN_CACHE["expires_at"] - 60:
        return _GOOGLE_TOKEN_CACHE["token"]

    iat = int(now)
    assertion = _sign_rs256_jwt(
        {
            "iss": sa["client_email"],
            "scope": _FIREBASE_SCOPES,
            "aud": _OAUTH_TOKEN_URL,
            "iat": iat,
            "exp": iat + 3600,
        },
        sa["private_key"],
    )

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            res = await client.post(
                _OAUTH_TOKEN_URL,
                data={
                    "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                    "assertion": assertion,
                },
            )
            if res.status_code == 200:
                body = res.json()
                _GOOGLE_TOKEN_CACHE["token"] = body.get("access_token")
                _GOOGLE_TOKEN_CACHE["expires_at"] = now + float(body.get("expires_in", 3600))
                return _GOOGLE_TOKEN_CACHE["token"]
            logger.warning("Google OAuth token exchange failed (%s): %s", res.status_code, res.text[:200])
    except Exception as exc:
        logger.warning("Google OAuth token request error: %s", exc)
    return None


async def send_fcm_push(
    tokens: list[str],
    title: str,
    body: str,
    data: dict[str, str] | None = None,
) -> list[str]:
    """
    Send FCM HTTP v1 push notifications to a list of device tokens.
    Returns list of invalid/unregistered tokens that should be pruned.
    """
    if not tokens:
        return []

    sa = _load_service_account()
    access_token = await _get_google_access_token()
    if not sa or not access_token:
        return []

    project_id = get_settings().FIREBASE_PROJECT_ID or sa.get("project_id", "")
    if not project_id:
        return []

    url = f"https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"
    headers = {"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"}
    stale_tokens: list[str] = []

    async with httpx.AsyncClient(timeout=10.0) as client:
        for token in set(tokens):
            message: dict[str, Any] = {
                "message": {
                    "token": token,
                    "notification": {"title": title, "body": body},
                    "android": {
                        "priority": "HIGH",
                        "notification": {
                            "channel_id": "yellowbird_alerts",
                            "sound": "default",
                        },
                    },
                }
            }
            if data:
                message["message"]["data"] = {k: str(v) for k, v in data.items()}

            try:
                res = await client.post(url, json=message, headers=headers)
                if res.status_code == 404 or "UNREGISTERED" in res.text:
                    stale_tokens.append(token)
                elif res.status_code >= 400:
                    logger.warning("FCM send failed (%s): %s", res.status_code, res.text[:200])
            except Exception as exc:
                logger.warning("FCM send exception: %s", exc)

    return stale_tokens


async def sync_bus_status_to_firestore(
    bus_id: str,
    status: str,
    trip_id: str | None = None,
    event_type: str | None = None,
    message: str | None = None,
) -> None:
    """Mirror trip lifecycle transitions into Firestore `live_buses/{bus_id}`."""
    sa = _load_service_account()
    access_token = await _get_google_access_token()
    if not sa or not access_token or not bus_id:
        return

    project_id = get_settings().FIREBASE_PROJECT_ID or sa.get("project_id", "")
    if not project_id:
        return

    doc_url = (
        f"https://firestore.googleapis.com/v1/projects/{project_id}"
        f"/databases/(default)/documents/live_buses/{bus_id}"
        "?updateMask.fieldPaths=bus_id&updateMask.fieldPaths=status"
        "&updateMask.fieldPaths=trip_id&updateMask.fieldPaths=event_type"
        "&updateMask.fieldPaths=message&updateMask.fieldPaths=updated_at_ms"
    )
    fields: dict[str, Any] = {
        "bus_id": {"stringValue": bus_id},
        "status": {"stringValue": status},
        "updated_at_ms": {"integerValue": str(int(time.time() * 1000))},
    }
    if trip_id is not None:
        fields["trip_id"] = {"stringValue": trip_id}
    if event_type is not None:
        fields["event_type"] = {"stringValue": event_type}
    if message is not None:
        fields["message"] = {"stringValue": message}

    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            await client.patch(
                doc_url,
                json={"fields": fields},
                headers={"Authorization": f"Bearer {access_token}"},
            )
    except Exception as exc:
        logger.warning("Firestore bus status sync warning: %s", exc)


def _to_fs_value(value: Any) -> dict[str, Any]:
    """Convert a Python JSON-compatible value into Firestore REST Value format."""
    if value is None:
        return {"nullValue": None}
    if isinstance(value, bool):
        return {"booleanValue": value}
    if isinstance(value, int):
        return {"integerValue": str(value)}
    if isinstance(value, float):
        if math.isnan(value) or math.isinf(value):
            return {"nullValue": None}
        return {"doubleValue": value}
    if isinstance(value, list):
        return {"arrayValue": {"values": [_to_fs_value(v) for v in value]}}
    if isinstance(value, dict):
        return {"mapValue": {"fields": {str(k): _to_fs_value(v) for k, v in value.items()}}}
    return {"stringValue": str(value)}


def _from_fs_value(val: dict[str, Any]) -> Any:
    """Convert a Firestore REST Value back to a Python native value."""
    if "nullValue" in val:
        return None
    if "booleanValue" in val:
        return val["booleanValue"]
    if "integerValue" in val:
        return int(val["integerValue"])
    if "doubleValue" in val:
        return float(val["doubleValue"])
    if "stringValue" in val:
        return val["stringValue"]
    if "timestampValue" in val:
        return val["timestampValue"]
    if "arrayValue" in val:
        return [_from_fs_value(v) for v in val["arrayValue"].get("values", [])]
    if "mapValue" in val:
        return {k: _from_fs_value(v) for k, v in val["mapValue"].get("fields", {}).items()}
    return None


def _get_project_id(sa: dict[str, Any]) -> str:
    return get_settings().FIREBASE_PROJECT_ID or sa.get("project_id", "")


async def firebase_auth_batch_upsert(
    users_payload: list[dict[str, Any]],
    force_password_update: bool = False,
) -> bool:
    """
    Mirror PostgreSQL users into Firebase Authentication without revoking existing
    sessions. Existing Firebase users whose email/claims/status match are skipped
    so active drivers never receive user-token-expired mid-trip.
    """
    if not users_payload:
        return True
    sa = _load_service_account()
    access_token = await _get_google_access_token()
    if not sa or not access_token:
        return False

    project_id = _get_project_id(sa)
    if not project_id:
        return False

    url = f"https://identitytoolkit.googleapis.com/v1/projects/{project_id}/accounts:batchCreate"
    lookup_url = f"https://identitytoolkit.googleapis.com/v1/projects/{project_id}/accounts:lookup"
    update_url = f"https://identitytoolkit.googleapis.com/v1/projects/{project_id}/accounts:update"
    delete_url = f"https://identitytoolkit.googleapis.com/v1/projects/{project_id}/accounts:delete"
    headers = {"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"}

    ok = True
    try:
        async with httpx.AsyncClient(timeout=20.0) as client:
            for i in range(0, len(users_payload), 100):
                chunk = users_payload[i : i + 100]
                batch_create_list: list[dict[str, Any]] = []

                if force_password_update:
                    batch_create_list = list(chunk)
                else:
                    local_ids = [r["localId"] for r in chunk if r.get("localId")]
                    existing_by_uid: dict[str, dict[str, Any]] = {}
                    if local_ids:
                        lk_uid = await client.post(
                            lookup_url,
                            json={"localId": local_ids},
                            headers=headers,
                        )
                        if lk_uid.status_code == 200:
                            for u in lk_uid.json().get("users", []):
                                if u.get("localId"):
                                    existing_by_uid[u["localId"]] = u

                    for rec in chunk:
                        uid = rec.get("localId")
                        existing = existing_by_uid.get(uid) if uid else None
                        if not existing:
                            batch_create_list.append(rec)
                            continue

                        target_email = (rec.get("email") or "").strip().lower()
                        existing_email = (existing.get("email") or "").strip().lower()
                        if target_email != existing_email:
                            batch_create_list.append(rec)
                            continue

                        same_disabled = bool(existing.get("disabled")) == bool(rec.get("disabled"))
                        same_name = (existing.get("displayName") or "") == (rec.get("displayName") or "")
                        same_claims = (existing.get("customAttributes") or "") == (rec.get("customAttributes") or "")
                        if same_disabled and same_name and same_claims:
                            continue

                        # Update metadata/claims/disable state without re-uploading passwordHash
                        # so active user sessions and refresh tokens stay valid.
                        upd_payload: dict[str, Any] = {
                            "localId": uid,
                            "disableUser": bool(rec.get("disabled")),
                        }
                        if rec.get("displayName"):
                            upd_payload["displayName"] = rec["displayName"]
                        if rec.get("customAttributes"):
                            upd_payload["customAttributes"] = rec["customAttributes"]
                        await client.post(update_url, json=upd_payload, headers=headers)

                if not batch_create_list:
                    continue

                res = await client.post(
                    url,
                    json={"hashAlgorithm": "BCRYPT", "users": batch_create_list},
                    headers=headers,
                )
                if res.status_code >= 400:
                    logger.warning("Firebase Auth batchCreate error (%s): %s", res.status_code, res.text[:250])
                    ok = False
                    continue

                errors = res.json().get("error") or []
                if not errors:
                    continue

                # Resolve DUPLICATE_EMAIL conflicts where Firebase holds an older UID for the same email
                retry_records: list[dict[str, Any]] = []
                conflict_emails: list[str] = []
                for err_item in errors:
                    idx = err_item.get("index")
                    msg = str(err_item.get("message", ""))
                    if isinstance(idx, int) and 0 <= idx < len(batch_create_list) and ("DUPLICATE_EMAIL" in msg or "EMAIL_EXISTS" in msg):
                        rec = batch_create_list[idx]
                        retry_records.append(rec)
                        if rec.get("email"):
                            conflict_emails.append(rec["email"])
                    else:
                        logger.warning("Firebase Auth import item error: %s", err_item)

                if conflict_emails:
                    lk = await client.post(lookup_url, json={"email": conflict_emails}, headers=headers)
                    if lk.status_code == 200:
                        for existing in lk.json().get("users", []):
                            old_uid = existing.get("localId")
                            em = (existing.get("email") or "").lower()
                            target = next((r for r in retry_records if (r.get("email") or "").lower() == em), None)
                            if old_uid and target and old_uid != target.get("localId"):
                                await client.post(delete_url, json={"localId": old_uid}, headers=headers)
                    if retry_records:
                        r2 = await client.post(
                            url,
                            json={"hashAlgorithm": "BCRYPT", "users": retry_records},
                            headers=headers,
                        )
                        if r2.status_code >= 400 or r2.json().get("error"):
                            logger.warning("Firebase Auth conflict retry errors: %s", r2.text[:250])
    except Exception as exc:
        logger.warning("Firebase Auth batch upsert exception: %s", exc)
        return False
    return ok


async def firebase_auth_delete_user(local_id: str) -> bool:
    """Remove a deleted user from Firebase Authentication."""
    sa = _load_service_account()
    access_token = await _get_google_access_token()
    if not sa or not access_token or not local_id:
        return False
    project_id = _get_project_id(sa)
    if not project_id:
        return False

    url = f"https://identitytoolkit.googleapis.com/v1/projects/{project_id}/accounts:delete"
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            res = await client.post(
                url,
                json={"localId": local_id},
                headers={"Authorization": f"Bearer {access_token}"},
            )
            return res.status_code == 200
    except Exception as exc:
        logger.warning("Firebase Auth delete error: %s", exc)
        return False


async def firestore_upsert_document(
    collection: str,
    doc_id: str,
    data: dict[str, Any],
) -> bool:
    """Upsert a single Firestore document directly via REST PATCH."""
    if not collection or not doc_id:
        return False
    sa = _load_service_account()
    access_token = await _get_google_access_token()
    if not sa or not access_token:
        return False
    project_id = _get_project_id(sa)
    if not project_id:
        return False

    doc_url = (
        f"https://firestore.googleapis.com/v1/projects/{project_id}"
        f"/databases/(default)/documents/{collection}/{doc_id}"
    )
    fields = {str(k): _to_fs_value(v) for k, v in data.items()}
    try:
        async with httpx.AsyncClient(timeout=12.0) as client:
            res = await client.patch(
                doc_url,
                json={"fields": fields},
                headers={
                    "Authorization": f"Bearer {access_token}",
                    "Content-Type": "application/json",
                },
            )
            if 200 <= res.status_code < 300:
                return True
            logger.warning(
                "Firestore single upsert error (%s/%s %s): %s",
                collection,
                doc_id,
                res.status_code,
                res.text[:250],
            )
    except Exception as exc:
        logger.warning("Firestore single upsert exception (%s/%s): %s", collection, doc_id, exc)
    return False


async def firestore_merge_fields(
    collection: str,
    doc_id: str,
    data: dict[str, Any],
) -> bool:
    """
    Merge only the supplied top-level fields into `collection/{doc_id}` via
    Firestore REST `updateMask.fieldPaths` without clobbering unrelated fields
    such as `stop_timeline` or `encoded_polyline`.
    """
    if not collection or not doc_id or not data:
        return False
    sa = _load_service_account()
    access_token = await _get_google_access_token()
    if not sa or not access_token:
        return False
    project_id = _get_project_id(sa)
    if not project_id:
        return False

    doc_url = (
        f"https://firestore.googleapis.com/v1/projects/{project_id}"
        f"/databases/(default)/documents/{collection}/{doc_id}"
    )
    fields = {str(k): _to_fs_value(v) for k, v in data.items()}
    params = [("updateMask.fieldPaths", str(k)) for k in data.keys()]
    try:
        async with httpx.AsyncClient(timeout=12.0) as client:
            res = await client.patch(
                doc_url,
                params=params,
                json={"fields": fields},
                headers={
                    "Authorization": f"Bearer {access_token}",
                    "Content-Type": "application/json",
                },
            )
            if 200 <= res.status_code < 300:
                return True
            logger.warning(
                "Firestore merge error (%s/%s %s): %s",
                collection,
                doc_id,
                res.status_code,
                res.text[:250],
            )
    except Exception as exc:
        logger.warning("Firestore merge exception (%s/%s): %s", collection, doc_id, exc)
    return False


async def firestore_commit_writes(
    upserts: list[tuple[str, str, dict[str, Any]]] | None = None,
    deletes: list[tuple[str, str]] | None = None,
) -> bool:
    """
    Batch-write and/or delete Firestore documents via REST documents:commit (chunks of 60)
    with deduplication and automatic single-document fallback if a batch fails.
    Each upsert item is (collection, document_id, fields_dict).
    """
    upserts = upserts or []
    deletes = deletes or []
    if not upserts and not deletes:
        return True

    sa = _load_service_account()
    access_token = await _get_google_access_token()
    if not sa or not access_token:
        return False
    project_id = _get_project_id(sa)
    if not project_id:
        return False

    base_doc = f"projects/{project_id}/databases/(default)/documents"

    # Deduplicate writes by document path so Firestore :commit never fails on duplicate targets.
    dedup_upserts: dict[tuple[str, str], dict[str, Any]] = {}
    for collection, doc_id, data in upserts:
        if collection and doc_id:
            dedup_upserts[(collection, doc_id)] = data

    dedup_deletes: list[tuple[str, str]] = []
    seen_deletes: set[tuple[str, str]] = set()
    for collection, doc_id in deletes:
        key = (collection, doc_id)
        if collection and doc_id and key not in dedup_upserts and key not in seen_deletes:
            seen_deletes.add(key)
            dedup_deletes.append(key)

    upsert_items = list(dedup_upserts.items())
    writes: list[tuple[str, str, dict[str, Any] | None, dict[str, Any]]] = []
    for (collection, doc_id), data in upsert_items:
        writes.append((
            collection,
            doc_id,
            data,
            {
                "update": {
                    "name": f"{base_doc}/{collection}/{doc_id}",
                    "fields": {str(k): _to_fs_value(v) for k, v in data.items()},
                }
            },
        ))
    for collection, doc_id in dedup_deletes:
        writes.append((
            collection,
            doc_id,
            None,
            {"delete": f"{base_doc}/{collection}/{doc_id}"},
        ))

    commit_url = f"https://firestore.googleapis.com/v1/{base_doc}:commit"
    headers = {"Authorization": f"Bearer {access_token}", "Content-Type": "application/json"}
    ok = True
    try:
        async with httpx.AsyncClient(timeout=20.0) as client:
            for i in range(0, len(writes), 60):
                chunk = writes[i : i + 60]
                res = await client.post(
                    commit_url,
                    json={"writes": [w[3] for w in chunk]},
                    headers=headers,
                )
                if res.status_code >= 400:
                    logger.warning("Firestore commit error (%s): %s", res.status_code, res.text[:250])
                    ok = False
                    # Fall back to single-document PATCHes so one bad doc never drops healthy docs
                    for col, did, payload, _ in chunk:
                        if payload is not None:
                            if await firestore_upsert_document(col, did, payload):
                                ok = True
    except Exception as exc:
        logger.warning("Firestore commit exception: %s", exc)
        return False
    return ok


async def firestore_list_collection(collection: str, page_size: int = 200) -> list[dict[str, Any]]:
    """Fetch documents from a top-level Firestore collection as Python dicts."""
    sa = _load_service_account()
    access_token = await _get_google_access_token()
    if not sa or not access_token:
        return []
    project_id = _get_project_id(sa)
    if not project_id:
        return []

    url = (
        f"https://firestore.googleapis.com/v1/projects/{project_id}"
        f"/databases/(default)/documents/{collection}?pageSize={page_size}"
    )
    try:
        async with httpx.AsyncClient(timeout=15.0) as client:
            res = await client.get(url, headers={"Authorization": f"Bearer {access_token}"})
            if res.status_code != 200:
                return []
            docs = res.json().get("documents", [])
            parsed: list[dict[str, Any]] = []
            for d in docs:
                item = {k: _from_fs_value(v) for k, v in d.get("fields", {}).items()}
                item["_doc_id"] = d.get("name", "").rsplit("/", 1)[-1]
                parsed.append(item)
            return parsed
    except Exception as exc:
        logger.warning("Firestore list %s warning: %s", collection, exc)
        return []

async def read_coordinator_submissions(user_id: str) -> list[dict[str, Any]]:
    """Read immutable submissions under this SQL coordinator's Firebase UID."""
    sa = _load_service_account()
    token = await _get_google_access_token() if sa else None
    if not token:
        raise RuntimeError("Firebase mirror credentials are unavailable")
    project = _get_project_id(sa)
    url = (f"https://firestore.googleapis.com/v1/projects/{project}/databases/(default)"
           f"/documents/coordinator_views/{user_id}/submissions")
    params = {"pageSize": 200}
    items = []
    async with httpx.AsyncClient(timeout=15) as client:
        while True:
            res = await client.get(url, params=params, headers={"Authorization": f"Bearer {token}"})
            res.raise_for_status()
            page = res.json()
            for doc in page.get("documents", []):
                fields = {k: _from_fs_value(v) for k, v in doc.get("fields", {}).items()}
                items.append({**fields, "submission_id": doc["name"].rsplit("/", 1)[-1]})
            if not page.get("nextPageToken"):
                return items
            params["pageToken"] = page["nextPageToken"]


async def firebase_lookup_id_token(id_token: str) -> dict[str, Any] | None:
    """Verify a Firebase client ID token via Identity Toolkit lookup and return its user record."""
    token = (id_token or "").strip()
    if len(token) < 20 or "." not in token:
        return None

    sa = _load_service_account()
    access_token = await _get_google_access_token() if sa else None
    if not sa or not access_token:
        return None
    project = _get_project_id(sa)
    if not project:
        return None

    url = f"https://identitytoolkit.googleapis.com/v1/projects/{project}/accounts:lookup"
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            res = await client.post(
                url,
                json={"idToken": token},
                headers={"Authorization": f"Bearer {access_token}"},
            )
            if res.status_code != 200:
                return None
            users = res.json().get("users") or []
            if not users or users[0].get("disabled"):
                return None
            return users[0]
    except Exception as exc:
        logger.warning("Firebase ID token lookup warning: %s", exc)
    return None


async def verify_firebase_id_token(id_token: str) -> str | None:
    """Verify a Firebase client ID token via Identity Toolkit lookup and return its UID."""
    token = (id_token or "").strip()
    if len(token) < 20 or "." not in token:
        return None
    now = time.time()
    cached = _FIREBASE_ID_CACHE.get(token)
    if cached and cached[1] > now:
        return cached[0]

    user = await firebase_lookup_id_token(token)
    uid = user.get("localId") if user else None
    if isinstance(uid, str) and uid:
        if len(_FIREBASE_ID_CACHE) > 256:
            _FIREBASE_ID_CACHE.clear()
        _FIREBASE_ID_CACHE[token] = (uid, now + 60.0)
        return uid
    return None


async def firebase_lookup_user_by_email(email: str) -> dict[str, Any] | None:
    """Look up a Firebase Authentication account by email using Service Account credentials."""
    clean_email = (email or "").strip().lower()
    if not clean_email:
        return None
    sa = _load_service_account()
    access_token = await _get_google_access_token() if sa else None
    if not sa or not access_token:
        return None
    project = _get_project_id(sa)
    if not project:
        return None

    url = f"https://identitytoolkit.googleapis.com/v1/projects/{project}/accounts:lookup"
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            res = await client.post(
                url,
                json={"email": [clean_email]},
                headers={"Authorization": f"Bearer {access_token}"},
            )
            if res.status_code != 200:
                return None
            users = res.json().get("users") or []
            return users[0] if users else None
    except Exception as exc:
        logger.warning("Firebase email lookup warning: %s", exc)
    return None


async def firebase_verify_password(email: str, password: str) -> dict[str, Any] | None:
    """Verify email/password directly against Firebase Identity Toolkit."""
    clean_email = (email or "").strip().lower()
    api_key = (get_settings().FIREBASE_WEB_API_KEY or "").strip()
    if not clean_email or not password or not api_key:
        return None

    url = f"https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key={api_key}"
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            res = await client.post(
                url,
                json={
                    "email": clean_email,
                    "password": password,
                    "returnSecureToken": True,
                },
            )
            if res.status_code == 200:
                return res.json()
    except Exception as exc:
        logger.warning("Firebase password verify warning: %s", exc)
    return None


async def firebase_send_password_reset_email(email: str) -> bool:
    """Send a Firebase-hosted password reset email via Identity Toolkit sendOobCode."""
    clean_email = (email or "").strip().lower()
    api_key = (get_settings().FIREBASE_WEB_API_KEY or "").strip()
    if not clean_email or not api_key:
        return False

    url = f"https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key={api_key}"
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            res = await client.post(
                url,
                json={
                    "requestType": "PASSWORD_RESET",
                    "email": clean_email,
                },
            )
            if res.status_code == 200:
                return True
            logger.warning(
                "Firebase sendOobCode PASSWORD_RESET failed (%s): %s",
                res.status_code,
                res.text[:250],
            )
    except Exception as exc:
        logger.warning("Firebase sendOobCode PASSWORD_RESET exception: %s", exc)
    return False


async def firebase_prepare_pending_email_user(email: str, password_hash: str) -> str | None:
    """
    Create or reset an unverified pending Firebase Auth user for school admin onboarding.
    Returns its temporary UID so the client can sign in via Custom Token and trigger
    native Firebase sendEmailVerification().
    """
    clean_email = (email or "").strip().lower()
    if not clean_email or not password_hash:
        return None

    existing = await firebase_lookup_user_by_email(clean_email)
    if existing and existing.get("localId"):
        await firebase_auth_delete_user(existing["localId"])

    pending_uid = f"pending-{uuid.uuid4().hex[:24]}"
    pw_b64 = base64.b64encode(password_hash.encode("utf-8")).decode("ascii")
    ok = await firebase_auth_batch_upsert(
        [
            {
                "localId": pending_uid,
                "email": clean_email,
                "emailVerified": False,
                "displayName": "School Administrator",
                "disabled": False,
                "passwordHash": pw_b64,
                "customAttributes": json.dumps({"role": "pending_school_admin"}),
            }
        ]
    )
    return pending_uid if ok else None


async def sync_live_bus_to_firebase(bus_id: str, payload: dict[str, Any]) -> bool:
    """Mirror active/ended bus telemetry to both RTDB and Firestore live_buses/{bus_id}."""
    sa = _load_service_account()
    access_token = await _get_google_access_token() if sa else None
    if not sa or not access_token or not bus_id:
        return False

    settings = get_settings()
    project = _get_project_id(sa)
    rtdb_base = (settings.FIREBASE_RTDB_URL or "").strip().rstrip("/")
    ok = False

    if rtdb_base:
        rtdb_url = f"{rtdb_base}/live_buses/{bus_id}.json"
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                res = await client.patch(
                    rtdb_url,
                    json=payload,
                    headers={"Authorization": f"Bearer {access_token}"},
                )
                if 200 <= res.status_code < 300:
                    ok = True
        except Exception as exc:
            logger.warning("RTDB live_buses sync warning (%s): %s", bus_id, exc)

    if project:
        mask = "&".join(f"updateMask.fieldPaths={k}" for k in payload.keys())
        fs_url = (
            f"https://firestore.googleapis.com/v1/projects/{project}"
            f"/databases/(default)/documents/live_buses/{bus_id}?{mask}"
        )
        fields = {str(k): _to_fs_value(v) for k, v in payload.items()}
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                res = await client.patch(
                    fs_url,
                    json={"fields": fields},
                    headers={"Authorization": f"Bearer {access_token}"},
                )
                if 200 <= res.status_code < 300:
                    ok = True
        except Exception as exc:
            logger.warning("Firestore live_buses patch warning (%s): %s", bus_id, exc)

    return ok


async def delete_live_bus_from_firebase(bus_id: str) -> bool:
    """Remove deleted or deactivated bus telemetry from both RTDB and Firestore live_buses/{bus_id}."""
    sa = _load_service_account()
    access_token = await _get_google_access_token() if sa else None
    if not sa or not access_token or not bus_id:
        return False

    settings = get_settings()
    project = _get_project_id(sa)
    rtdb_base = (settings.FIREBASE_RTDB_URL or "").strip().rstrip("/")
    ok = False

    if rtdb_base:
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                res = await client.delete(
                    f"{rtdb_base}/live_buses/{bus_id}.json",
                    headers={"Authorization": f"Bearer {access_token}"},
                )
                if 200 <= res.status_code < 300:
                    ok = True
        except Exception as exc:
            logger.warning("RTDB live_buses delete warning (%s): %s", bus_id, exc)

    if project:
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                res = await client.delete(
                    f"https://firestore.googleapis.com/v1/projects/{project}"
                    f"/databases/(default)/documents/live_buses/{bus_id}",
                    headers={"Authorization": f"Bearer {access_token}"},
                )
                if 200 <= res.status_code < 300 or res.status_code == 404:
                    ok = True
        except Exception as exc:
            logger.warning("Firestore live_buses delete warning (%s): %s", bus_id, exc)

    return ok


async def read_rtdb_live_buses() -> dict[str, dict[str, Any]]:
    """Fetch all live_buses entries from Firebase Realtime Database via Service Account."""
    sa = _load_service_account()
    access_token = await _get_google_access_token() if sa else None
    rtdb_base = (get_settings().FIREBASE_RTDB_URL or "").strip().rstrip("/")
    if not sa or not access_token or not rtdb_base:
        return {}
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            res = await client.get(
                f"{rtdb_base}/live_buses.json",
                headers={"Authorization": f"Bearer {access_token}"},
            )
            if res.status_code != 200:
                return {}
            raw = res.json()
            if isinstance(raw, dict):
                return {str(k): v for k, v in raw.items() if isinstance(v, dict)}
    except Exception as exc:
        logger.warning("RTDB live_buses read warning: %s", exc)
    return {}


async def read_rtdb_bus_history(
    bus_id: str,
    *,
    trip_id: str | None = None,
    start_ms: int | None = None,
    end_ms: int | None = None,
) -> list[dict[str, Any]]:
    """
    Fetch chronological GPS history points for a bus from Firebase RTDB `bus_history/{bus_id}`
    filtered by matching trip_id (when present) and/or timestamp bounds.
    """
    if not bus_id:
        return []
    sa = _load_service_account()
    access_token = await _get_google_access_token() if sa else None
    rtdb_base = (get_settings().FIREBASE_RTDB_URL or "").strip().rstrip("/")
    if not sa or not access_token or not rtdb_base:
        return []

    params: dict[str, str] | None = None
    if start_ms is not None and end_ms is not None and start_ms <= end_ms:
        params = {
            "orderBy": '"$key"',
            "startAt": f'"{start_ms}"',
            "endAt": f'"{end_ms}"',
        }

    raw: Any = None
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            res = await client.get(
                f"{rtdb_base}/bus_history/{bus_id}.json",
                params=params,
                headers={"Authorization": f"Bearer {access_token}"},
            )
            if res.status_code != 200 and params is not None:
                res = await client.get(
                    f"{rtdb_base}/bus_history/{bus_id}.json",
                    headers={"Authorization": f"Bearer {access_token}"},
                )
            if res.status_code == 200:
                raw = res.json()
    except Exception as exc:
        logger.warning("RTDB bus_history read warning (%s): %s", bus_id, exc)
        return []

    if not isinstance(raw, dict):
        return []

    points: list[dict[str, Any]] = []
    for key_str, entry in raw.items():
        if not isinstance(entry, dict):
            continue
        lat = entry.get("latitude")
        lng = entry.get("longitude")
        if not isinstance(lat, (int, float)) or not isinstance(lng, (int, float)):
            continue
        if lat == 0 and lng == 0:
            continue

        entry_trip_id = str(entry.get("trip_id") or "").strip()
        ts_raw = entry.get("updated_at_ms") or entry.get("recorded_at_ms") or entry.get("heartbeat_at_ms")
        try:
            ts_ms = int(float(ts_raw)) if ts_raw is not None else int(float(key_str))
        except (TypeError, ValueError):
            ts_ms = 0

        if trip_id and entry_trip_id:
            if entry_trip_id != trip_id:
                continue
        elif start_ms is not None and end_ms is not None and ts_ms > 0:
            if ts_ms < start_ms or ts_ms > end_ms:
                continue

        recorded_dt = (
            datetime.fromtimestamp(ts_ms / 1000.0, tz=timezone.utc)
            if ts_ms > 0
            else datetime.now(timezone.utc)
        )
        points.append(
            {
                "id": f"rtdb-{key_str}",
                "trip_id": trip_id or entry_trip_id,
                "latitude": float(lat),
                "longitude": float(lng),
                "speed": max(0.0, float(entry.get("speed") or 0.0)),
                "heading": float(entry.get("heading") or 0.0),
                "accuracy": float(entry.get("accuracy") or 0.0),
                "ts_ms": ts_ms,
                "recorded_dt": recorded_dt,
                "recorded_at": recorded_dt.isoformat(),
            }
        )

    points.sort(key=lambda p: (p["ts_ms"], p["id"]))
    return points


async def firestore_query_active_route_trips(
    route_id: str,
    *,
    max_age_hours: float = 12.0,
) -> list[dict[str, Any]]:
    """
    Query Firestore `trips` for fresh, non-ended `in_progress` trips on `route_id`.
    Uses a single-field EQUAL filter (automatic single-field index, no composite index needed).
    """
    if not route_id:
        return []
    sa = _load_service_account()
    access_token = await _get_google_access_token() if sa else None
    if not sa or not access_token:
        return []
    project = _get_project_id(sa)
    if not project:
        return []

    url = (
        f"https://firestore.googleapis.com/v1/projects/{project}"
        "/databases/(default)/documents:runQuery"
    )
    query_body = {
        "structuredQuery": {
            "from": [{"collectionId": "trips"}],
            "where": {
                "fieldFilter": {
                    "field": {"fieldPath": "route_id"},
                    "op": "EQUAL",
                    "value": {"stringValue": route_id},
                }
            },
        }
    }
    now_ms = int(time.time() * 1000)
    max_age_ms = int(max_age_hours * 3600 * 1000)

    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            res = await client.post(
                url,
                json=query_body,
                headers={"Authorization": f"Bearer {access_token}"},
            )
            if res.status_code != 200:
                return []
            rows = res.json()
            if not isinstance(rows, list):
                return []
            active: list[dict[str, Any]] = []
            for row in rows:
                doc = row.get("document") if isinstance(row, dict) else None
                if not doc:
                    continue
                item = {k: _from_fs_value(v) for k, v in doc.get("fields", {}).items()}
                item["_doc_id"] = doc.get("name", "").rsplit("/", 1)[-1]
                if str(item.get("status") or "").lower() != "in_progress":
                    continue
                ended_at = item.get("ended_at")
                if ended_at is not None and str(ended_at).strip() != "":
                    continue
                updated_ms = item.get("updated_at_ms")
                ref_ms: int | None = int(updated_ms) if isinstance(updated_ms, (int, float)) else None
                if ref_ms is None and item.get("started_at"):
                    try:
                        from datetime import datetime, timezone
                        dt = datetime.fromisoformat(str(item["started_at"]).replace("Z", "+00:00"))
                        if dt.tzinfo is None:
                            dt = dt.replace(tzinfo=timezone.utc)
                        ref_ms = int(dt.timestamp() * 1000)
                    except Exception:
                        ref_ms = None
                if ref_ms is not None and (now_ms - ref_ms) >= max_age_ms:
                    continue
                active.append(item)
            return active
    except Exception as exc:
        logger.warning("Firestore active route trip query warning (%s): %s", route_id, exc)
    return []
