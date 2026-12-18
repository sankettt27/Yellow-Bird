"""
Notifications API — fetch and manage in-app notifications for authenticated users.
"""

from datetime import datetime, timezone
from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import delete, select, func, update

from app.core.database import get_db
from app.api.deps import get_current_user
from app.models.user import User
from app.models.notification import Notification
from app.models.device_token import DeviceToken

router = APIRouter(prefix="/notifications", tags=["Notifications"])


class RegisterDeviceRequest(BaseModel):
    fcm_token: str = Field(..., min_length=10, max_length=512)
    platform: str = Field(default="android", max_length=20)


class UnregisterDeviceRequest(BaseModel):
    fcm_token: str = Field(..., min_length=10, max_length=512)


@router.post("/register-device")
async def register_device(
    data: RegisterDeviceRequest,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Register or update an FCM device token for push notifications."""
    existing = await db.execute(
        select(DeviceToken).where(DeviceToken.fcm_token == data.fcm_token)
    )
    record = existing.scalar_one_or_none()
    if record:
        record.user_id = current_user.id
        record.platform = data.platform
        record.updated_at = datetime.now(timezone.utc)
    else:
        db.add(
            DeviceToken(
                user_id=current_user.id,
                fcm_token=data.fcm_token,
                platform=data.platform,
            )
        )
    await db.commit()
    return {"registered": True}


@router.delete("/register-device")
async def unregister_device(
    data: UnregisterDeviceRequest,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Remove an FCM device token on logout."""
    await db.execute(
        delete(DeviceToken).where(
            DeviceToken.fcm_token == data.fcm_token,
            DeviceToken.user_id == current_user.id,
        )
    )
    await db.commit()
    return {"unregistered": True}


@router.get("")
async def get_notifications(
    unread_only: bool = Query(False),
    limit: int = Query(50),
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Get notifications for the currently logged-in user."""
    query = (
        select(Notification)
        .where(Notification.user_id == current_user.id)
        .order_by(Notification.created_at.desc())
        .limit(limit)
    )
    if unread_only:
        query = query.where(Notification.is_read == False)

    result = await db.execute(query)
    notifications = result.scalars().all()

    return [
        {
            "id": n.id,
            "title": n.title,
            "message": n.message,
            "type": n.type,
            "is_read": n.is_read,
            "trip_id": n.trip_id,
            "created_at": n.created_at.isoformat() if n.created_at else None,
        }
        for n in notifications
    ]


@router.get("/unread-count")
async def get_unread_count(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Get count of unread notifications for the current user."""
    result = await db.execute(
        select(func.count(Notification.id)).where(
            Notification.user_id == current_user.id,
            Notification.is_read == False,
        )
    )
    count = result.scalar() or 0
    return {"unread_count": count}


@router.patch("/{notification_id}/read")
async def mark_as_read(
    notification_id: str,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Mark a specific notification as read."""
    await db.execute(
        update(Notification)
        .where(
            Notification.id == notification_id,
            Notification.user_id == current_user.id,
        )
        .values(is_read=True)
    )
    await db.commit()
    return {"success": True}


@router.patch("/read-all")
async def mark_all_read(
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Mark all notifications for the current user as read."""
    await db.execute(
        update(Notification)
        .where(
            Notification.user_id == current_user.id,
            Notification.is_read == False,
        )
        .values(is_read=True)
    )
    await db.commit()
    return {"success": True}
