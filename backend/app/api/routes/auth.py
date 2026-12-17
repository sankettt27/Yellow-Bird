from datetime import datetime, timezone, timedelta
import hashlib
import hmac
import secrets
import uuid
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import delete, select

from app.core.database import get_db
from app.core.security import hash_password, verify_password, create_access_token
from app.core.email import send_password_reset_email, send_otp_email
from app.core.firebase_bridge import create_firebase_custom_token
from app.models.user import User
from app.models.driver import Driver
from app.models.parent import Parent
from app.models.school import School
from app.models.password_reset import PasswordResetToken
from app.models.email_otp import EmailOTP
from app.models.enums import UserRole
from app.schemas import (
    LoginRequest, TokenResponse, UserCreate, UserResponse, UserUpdate,
    ForgotPasswordRequest, ResetPasswordRequest,
    SendEmailOTPRequest, VerifyEmailOTPRequest, RegisterSchoolRequest,
)
from app.api.deps import get_current_user

router = APIRouter(prefix="/auth", tags=["Authentication"])

OTP_EXPIRY_MINUTES = 10
OTP_MAX_ATTEMPTS = 5


def _hash_otp(email_clean: str, otp_code: str) -> str:
    return hashlib.sha256(f"{email_clean}:{otp_code}".encode("utf-8")).hexdigest()


def _ensure_utc(dt: datetime) -> datetime:
    return dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt


async def _verify_email_otp_record(
    db: AsyncSession,
    email_clean: str,
    otp_clean: str,
    mark_verified: bool = False,
    consume: bool = False,
) -> EmailOTP:
    """Validate an active persisted EmailOTP record for the given email and code."""
    result = await db.execute(
        select(EmailOTP)
        .where(EmailOTP.email == email_clean)
        .order_by(EmailOTP.created_at.desc())
        .limit(1)
    )
    record = result.scalar_one_or_none()
    if not record:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="No verification code was requested for this email, or it has expired. Please request a new code.",
        )

    now = datetime.now(timezone.utc)
    if now > _ensure_utc(record.expires_at):
        await db.delete(record)
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Verification code has expired. Please request a new code.",
        )

    expected_hash = _hash_otp(email_clean, otp_clean)
    if not hmac.compare_digest(record.code_hash, expected_hash):
        record.attempts += 1
        if record.attempts >= OTP_MAX_ATTEMPTS:
            await db.delete(record)
            await db.commit()
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Too many invalid attempts. Please request a new verification code.",
            )
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid verification code. Please check your inbox and enter the 6-digit code correctly.",
        )

    if consume:
        await db.delete(record)
    elif mark_verified and not record.verified:
        record.verified = True

    return record


@router.post("/login", response_model=TokenResponse)
async def login(data: LoginRequest, db: AsyncSession = Depends(get_db)):
    """Authenticate a user with email and password."""
    result = await db.execute(select(User).where(User.email == data.email))
    user = result.scalar_one_or_none()

    if not user or not verify_password(data.password, user.password_hash):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid email or password. Please check your credentials and try again.",
        )

    if not user.is_active:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Account is deactivated. Contact your administrator.",
        )

    user.last_login = datetime.now(timezone.utc)

    token_data = {"sub": user.id, "role": user.role.value}
    if user.role == UserRole.DRIVER:
        session_id = uuid.uuid4().hex
        user.session_token = session_id
        token_data["sid"] = session_id

    await db.commit()

    token = create_access_token(data=token_data)
    firebase_token = create_firebase_custom_token(
        uid=user.id,
        role=user.role.value,
        school_id=user.school_id,
    )

    return TokenResponse(
        access_token=token,
        firebase_token=firebase_token,
        user=UserResponse.model_validate(user),
    )


@router.post("/register", response_model=UserResponse, status_code=status.HTTP_201_CREATED)
async def register_user(
    data: UserCreate,
    db: AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Create a new user (admin-only operation)."""
    # Only admins can create users
    if current_user.role not in (UserRole.SUPER_ADMIN, UserRole.SCHOOL_ADMIN):
        raise HTTPException(status_code=403, detail="Only admins can create users")

    # School admins can only create users for their own school
    if current_user.role == UserRole.SCHOOL_ADMIN and data.school_id != current_user.school_id:
        raise HTTPException(status_code=403, detail="Cannot create users for another school")

    # Check if email already exists
    existing = await db.execute(select(User).where(User.email == data.email))
    if existing.scalar_one_or_none():
        raise HTTPException(status_code=400, detail="Email already registered")

    user = User(
        email=data.email,
        password_hash=hash_password(data.password),
        full_name=data.full_name,
        phone=data.phone,
        role=data.role,
        school_id=data.school_id,
        is_active=data.is_active,
    )
    db.add(user)
    await db.flush()

    # Auto-create role-specific profile
    if data.role == UserRole.DRIVER:
        db.add(Driver(user_id=user.id))
    elif data.role == UserRole.PARENT:
        db.add(Parent(user_id=user.id))

    await db.flush()
    return UserResponse.model_validate(user)


@router.get("/me", response_model=UserResponse)
async def get_profile(current_user: User = Depends(get_current_user)):
    """Get the current authenticated user's profile."""
    return UserResponse.model_validate(current_user)


@router.post("/firebase-token")
async def get_firebase_token(current_user: User = Depends(get_current_user)):
    """Mint a short-lived Firebase Custom Auth token for the current session."""
    firebase_token = create_firebase_custom_token(
        uid=current_user.id,
        role=current_user.role.value,
        school_id=current_user.school_id,
    )
    return {"firebase_token": firebase_token}


@router.patch("/me", response_model=UserResponse)
async def update_profile(
    data: UserUpdate,
    current_user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Update the current user's profile."""
    update_data = data.model_dump(exclude_unset=True)
    for key, value in update_data.items():
        setattr(current_user, key, value)
    await db.commit()
    await db.refresh(current_user)
    return UserResponse.model_validate(current_user)


# ─── Password Reset ──────────────────────────────────────────


@router.post("/forgot-password")
async def forgot_password(data: ForgotPasswordRequest, db: AsyncSession = Depends(get_db)):
    """
    Request a password reset email.
    Always returns success to prevent email enumeration.
    """
    settings = get_settings()

    # Look up user
    result = await db.execute(select(User).where(User.email == data.email))
    user = result.scalar_one_or_none()

    if user and user.is_active:
        # Invalidate any existing unused tokens for this user
        existing_tokens = await db.execute(
            select(PasswordResetToken).where(
                PasswordResetToken.user_id == user.id,
                PasswordResetToken.used == False,
            )
        )
        for old_token in existing_tokens.scalars().all():
            old_token.used = True

        # Generate a new secure token
        token = secrets.token_urlsafe(48)
        from datetime import timedelta
        expires_at = datetime.now(timezone.utc) + timedelta(
            minutes=settings.PASSWORD_RESET_EXPIRE_MINUTES
        )

        reset_token = PasswordResetToken(
            user_id=user.id,
            token=token,
            expires_at=expires_at,
        )
        db.add(reset_token)
        await db.flush()

        # Send the email (or log to console in dev mode)
        await send_password_reset_email(
            email=user.email,
            user_name=user.full_name,
            reset_token=token,
        )

    # Always return success (prevents email enumeration)
    return {"message": "If an account exists with that email, a password reset link has been sent."}


@router.post("/reset-password")
async def reset_password(data: ResetPasswordRequest, db: AsyncSession = Depends(get_db)):
    """
    Reset password using a valid reset token.
    """
    # Find the token
    result = await db.execute(
        select(PasswordResetToken).where(PasswordResetToken.token == data.token)
    )
    reset_token = result.scalar_one_or_none()

    if not reset_token:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid or expired reset link. Please request a new one.",
        )

    # Check if already used
    if reset_token.used:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="This reset link has already been used. Please request a new one.",
        )

    # Check if expired
    if datetime.now(timezone.utc) > reset_token.expires_at:
        reset_token.used = True
        await db.flush()
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="This reset link has expired. Please request a new one.",
        )

    # Find the user
    user_result = await db.execute(
        select(User).where(User.id == reset_token.user_id)
    )
    user = user_result.scalar_one_or_none()

    if not user:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="User not found.",
        )

    # Update password
    user.password_hash = hash_password(data.new_password)

    # Mark token as used
    reset_token.used = True

    await db.flush()

    return {"message": "Your password has been reset successfully. You can now sign in with your new password."}


# ─── School Self-Registration (New School Admin Onboarding) ───

@router.post("/send-email-otp")
async def send_registration_email_otp(
    data: SendEmailOTPRequest,
    db: AsyncSession = Depends(get_db),
):
    """
    Send a 6-digit email OTP for new school administrator registration.
    Stores the hashed OTP in the database so verification survives restarts.
    """
    email_clean = data.email.strip().lower()

    if not email_clean or "@" not in email_clean or "." not in email_clean.split("@")[-1]:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Please provide a valid email address.",
        )

    existing = await db.execute(select(User).where(User.email == email_clean))
    if existing.scalar_one_or_none():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="An account with this email already exists. Please sign in instead.",
        )

    now = datetime.now(timezone.utc)
    # Remove expired OTPs and any previous OTP for this email
    await db.execute(delete(EmailOTP).where((EmailOTP.email == email_clean) | (EmailOTP.expires_at < now)))

    otp_code = f"{secrets.randbelow(900000) + 100000}"
    otp_record = EmailOTP(
        email=email_clean,
        code_hash=_hash_otp(email_clean, otp_code),
        attempts=0,
        verified=False,
        expires_at=now + timedelta(minutes=OTP_EXPIRY_MINUTES),
    )
    db.add(otp_record)
    await db.commit()

    sent = await send_otp_email(
        email=email_clean,
        otp_code=otp_code,
        user_name="Administrator",
    )

    if not sent:
        await db.execute(delete(EmailOTP).where(EmailOTP.id == otp_record.id))
        await db.commit()
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Unable to send verification email right now. Please try again shortly or contact support.",
        )

    return {
        "message": f"A 6-digit verification code has been sent to {email_clean}. Please check your inbox (and Spam folder).",
        "expires_in_minutes": OTP_EXPIRY_MINUTES,
    }


@router.post("/verify-email-otp")
async def verify_registration_email_otp(
    data: VerifyEmailOTPRequest,
    db: AsyncSession = Depends(get_db),
):
    """
    Verify if the 6-digit OTP code entered for an email is valid and active.
    """
    email_clean = data.email.strip().lower()
    otp_clean = data.otp_code.strip()
    await _verify_email_otp_record(db, email_clean, otp_clean, mark_verified=True)
    await db.commit()
    return {"valid": True, "message": "Email verified successfully."}


@router.post("/register-school", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
async def register_new_school_and_admin(
    data: RegisterSchoolRequest,
    db: AsyncSession = Depends(get_db),
):
    """
    Register a brand-new school and school administrator account using verified Email OTP.
    Creates a new isolated School record and School Admin User with zero pre-existing data.
    Auto-logs the new admin in by returning an active access token.
    """
    email_clean = data.email.strip().lower()
    otp_clean = data.otp_code.strip()

    # Validate and consume OTP
    await _verify_email_otp_record(db, email_clean, otp_clean, consume=True)

    # Ensure email is still unique
    existing = await db.execute(select(User).where(User.email == email_clean))
    if existing.scalar_one_or_none():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="An account with this email already exists. Please sign in instead.",
        )

    # 1. Create the new school entity
    school = School(
        name=data.school_name.strip(),
        phone=data.phone.strip() if data.phone else None,
        email=email_clean,
        is_active=True,
        settings={"timezone": "Asia/Kolkata"},
    )
    db.add(school)
    await db.flush()

    # 2. Create the school admin user
    user = User(
        email=email_clean,
        password_hash=hash_password(data.password),
        full_name=data.full_name.strip(),
        phone=data.phone.strip() if data.phone else None,
        role=UserRole.SCHOOL_ADMIN,
        school_id=school.id,
        is_active=True,
    )
    db.add(user)
    await db.commit()
    await db.refresh(user)

    token = create_access_token(data={"sub": user.id, "role": user.role.value})

    return TokenResponse(
        access_token=token,
        user=UserResponse.model_validate(user),
    )

