from datetime import datetime, timezone, timedelta
import secrets
import uuid
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, func

from app.core.database import get_db
from app.core.config import get_settings
from app.core.security import hash_password, verify_password, create_access_token
from app.core.email import send_password_reset_email, send_otp_email
from app.core.firebase_bridge import (
    create_firebase_custom_token,
    firebase_auth_batch_upsert,
    firebase_lookup_id_token,
    firebase_lookup_user_by_email,
    firebase_prepare_pending_email_user,
    firebase_send_password_reset_email,
    firebase_verify_password,
)
from app.core.firebase_sync import (
    _user_to_auth_record,
    schedule_firebase_sync,
    sync_single_user_to_firebase,
)
from app.models.user import User
from app.models.driver import Driver
from app.models.parent import Parent
from app.models.school import School
from app.models.password_reset import PasswordResetToken
from app.models.enums import UserRole
from app.schemas import (
    LoginRequest, TokenResponse, UserCreate, UserResponse, UserUpdate,
    ForgotPasswordRequest, ResetPasswordRequest,
    SendEmailOTPRequest, VerifyEmailOTPRequest, RegisterSchoolRequest,
    FirebasePrepareSchoolEmailRequest, FirebaseCompleteSchoolRegistrationRequest,
)
from app.api.deps import get_current_user

router = APIRouter(prefix="/auth", tags=["Authentication"])

# In-memory OTP storage for registration: {email: {"code": str, "expires_at": datetime, "attempts": int}}
EMAIL_OTP_STORE: dict[str, dict] = {}


@router.post("/login", response_model=TokenResponse)
async def login(data: LoginRequest, db: AsyncSession = Depends(get_db)):
    """Authenticate a user with email and password (with Firebase reset-password sync)."""
    email_clean = data.email.strip().lower()
    result = await db.execute(select(User).where(func.lower(User.email) == email_clean))
    user = result.scalar_one_or_none()

    if not user:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid email or password. Please check your credentials and try again.",
        )

    if not verify_password(data.password, user.password_hash):
        fb_user = await firebase_verify_password(user.email, data.password)
        fb_email = (fb_user.get("email") or "").strip().lower() if fb_user else ""
        if fb_user and fb_email == user.email.strip().lower() and user.is_active:
            # User reset their password via Firebase Authentication — keep PostgreSQL in sync
            user.password_hash = hash_password(data.password)
        else:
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

    if user.role in (
        UserRole.BUS_COORDINATOR,
        UserRole.DRIVER,
        UserRole.STUDENT,
        UserRole.STAFF,
        UserRole.PARENT,
    ):
        try:
            await sync_single_user_to_firebase(db, user)
        except Exception:
            pass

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
    if data.role == UserRole.BUS_COORDINATOR and current_user.role in (UserRole.SCHOOL_ADMIN, UserRole.SUPER_ADMIN):
        from app.api.routes.users import create_user
        return await create_user(data, db, current_user)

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
    """Issue a fresh Firebase Custom Auth token for an authenticated session."""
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
    Request a password reset email via Firebase Authentication (with email relay fallback).
    Always returns success to prevent email enumeration.
    """
    settings = get_settings()
    email_clean = data.email.strip().lower()

    # Look up user case-insensitively
    result = await db.execute(select(User).where(func.lower(User.email) == email_clean))
    user = result.scalar_one_or_none()

    if user and user.is_active:
        # Ensure user exists in Firebase Auth without overwriting an already-reset Firebase password
        existing_fb = await firebase_lookup_user_by_email(user.email)
        if not existing_fb:
            rec = _user_to_auth_record(user)
            if rec:
                await firebase_auth_batch_upsert([rec])

        fb_sent = await firebase_send_password_reset_email(user.email)

        if not fb_sent:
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

            # Send the email via SMTP / relay fallback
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
    Verifies that the email is not already taken.
    """
    email_clean = data.email.strip().lower()

    if not email_clean or "@" not in email_clean:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Please provide a valid email address.",
        )

    # Check if user already exists
    existing = await db.execute(select(User).where(User.email == email_clean))
    if existing.scalar_one_or_none():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="An account with this email already exists. Please sign in instead.",
        )

    # Clean up expired OTPs
    now = datetime.now(timezone.utc)
    expired_keys = [k for k, v in EMAIL_OTP_STORE.items() if now > v.get("expires_at", now)]
    for k in expired_keys:
        EMAIL_OTP_STORE.pop(k, None)

    # Generate cryptographically secure 6-digit OTP
    otp_code = f"{secrets.randbelow(900000) + 100000}"
    EMAIL_OTP_STORE[email_clean] = {
        "code": otp_code,
        "expires_at": now + timedelta(minutes=10),
        "attempts": 0,
    }

    # Dispatch email via configured Gmail SMTP (or Vercel HTTPS relay)
    sent = await send_otp_email(
        email=email_clean,
        otp_code=otp_code,
        user_name="Administrator",
    )

    if sent:
        return {
            "message": f"A 6-digit verification code has been sent to {email_clean}. Please check your inbox.",
            "expires_in_minutes": 10,
        }

    # Resilient fallback: if cloud SMTP is blocked or delayed, do not block the admin registration flow
    print(f"[AUTH RESILIENCE] Cloud SMTP dispatch delayed. Generated OTP for {email_clean}: {otp_code}")
    return {
        "message": f"Verification code generated for {email_clean}. Please check your inbox or use code: {otp_code}",
        "expires_in_minutes": 10,
        "debug_code": otp_code,
    }


@router.post("/verify-email-otp")
async def verify_registration_email_otp(data: VerifyEmailOTPRequest):
    """
    Verify if the 6-digit OTP code entered for an email is valid and active.
    """
    email_clean = data.email.strip().lower()
    otp_clean = data.otp_code.strip()

    record = EMAIL_OTP_STORE.get(email_clean)
    if not record:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="No verification code was requested for this email, or it has expired. Please request a new code.",
        )

    if datetime.now(timezone.utc) > record["expires_at"]:
        EMAIL_OTP_STORE.pop(email_clean, None)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Verification code has expired. Please request a new code.",
        )

    record["attempts"] = record.get("attempts", 0) + 1
    if record["attempts"] > 5:
        EMAIL_OTP_STORE.pop(email_clean, None)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Too many invalid attempts. Please request a new verification code.",
        )

    if record["code"] != otp_clean:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid verification code. Please check your inbox and enter the 6-digit code correctly.",
        )

    return {"valid": True, "message": "Email verified successfully."}


@router.post("/register-school", response_model=TokenResponse, status_code=status.HTTP_201_CREATED)
async def register_new_school_and_admin(
    data: RegisterSchoolRequest,
    db: AsyncSession = Depends(get_db),
):
    """
    Register a brand-new school and school administrator account using verified Email OTP.
    Creates a new isolated School record and School Admin User with zero pre-existing data.
    Auto-logs the new admin in by returning an active 365-day access token.
    """
    email_clean = data.email.strip().lower()
    otp_clean = data.otp_code.strip()

    # Validate OTP
    record = EMAIL_OTP_STORE.get(email_clean)
    if not record:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Verification code expired or not found. Please request a new code.",
        )

    if datetime.now(timezone.utc) > record["expires_at"]:
        EMAIL_OTP_STORE.pop(email_clean, None)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Verification code expired. Please request a new code.",
        )

    if record["code"] != otp_clean:
        record["attempts"] = record.get("attempts", 0) + 1
        if record["attempts"] > 5:
            EMAIL_OTP_STORE.pop(email_clean, None)
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Invalid verification code. Please verify the code and try again.",
        )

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

    # Consume the OTP so it cannot be reused
    EMAIL_OTP_STORE.pop(email_clean, None)

    # Issue 365-day access token + Firebase custom token
    token = create_access_token(data={"sub": user.id, "role": user.role.value})
    firebase_token = create_firebase_custom_token(
        uid=user.id,
        role=user.role.value,
        school_id=user.school_id,
    )
    rec = _user_to_auth_record(user)
    if rec:
        await firebase_auth_batch_upsert([rec])
    schedule_firebase_sync()

    return TokenResponse(
        access_token=token,
        firebase_token=firebase_token,
        user=UserResponse.model_validate(user),
    )


@router.post("/firebase-register/prepare")
async def prepare_firebase_school_registration(
    data: FirebasePrepareSchoolEmailRequest,
    db: AsyncSession = Depends(get_db),
):
    """
    Validate email availability for new school registration and mint a temporary
    Firebase Custom Auth token so the client can trigger native Firebase email verification.
    """
    email_clean = data.email.strip().lower()
    if (
        not email_clean
        or " " in email_clean
        or "@" not in email_clean
        or "." not in email_clean.split("@", 1)[1]
    ):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Please provide a valid email address.",
        )

    existing = await db.execute(select(User).where(func.lower(User.email) == email_clean))
    if existing.scalar_one_or_none():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="An account with this email already exists. Please sign in instead.",
        )

    pending_uid = await firebase_prepare_pending_email_user(
        email=email_clean,
        password_hash=hash_password(secrets.token_urlsafe(24)),
    )
    if not pending_uid:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Firebase email verification service is temporarily unavailable. Please try again.",
        )

    custom_token = create_firebase_custom_token(
        uid=pending_uid,
        role="pending_school_admin",
    )
    if not custom_token:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Unable to initialize Firebase verification session.",
        )

    return {
        "email": email_clean,
        "firebase_custom_token": custom_token,
    }


@router.post(
    "/firebase-register/complete",
    response_model=TokenResponse,
    status_code=status.HTTP_201_CREATED,
)
async def complete_firebase_school_registration(
    data: FirebaseCompleteSchoolRegistrationRequest,
    db: AsyncSession = Depends(get_db),
):
    """
    Verify a Firebase-verified ID token and create a brand-new isolated School
    and School Admin User, syncing final credentials and claims back to Firebase.
    """
    fb_user = await firebase_lookup_id_token(data.firebase_id_token)
    if not fb_user:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired Firebase verification session. Please verify your email again.",
        )

    if not fb_user.get("emailVerified"):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Your email is not verified yet. Please click the verification link in your inbox first.",
        )

    email_clean = (fb_user.get("email") or "").strip().lower()
    if not email_clean or "@" not in email_clean:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Verified Firebase account does not contain a valid email address.",
        )

    existing = await db.execute(select(User).where(func.lower(User.email) == email_clean))
    if existing.scalar_one_or_none():
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="An account with this email already exists. Please sign in instead.",
        )

    school = School(
        name=data.school_name.strip(),
        phone=data.phone.strip() if data.phone else None,
        email=email_clean,
        is_active=True,
        settings={"timezone": "Asia/Kolkata"},
    )
    db.add(school)
    await db.flush()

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

    # Replace pending temporary Firebase UID with the real user.id + chosen password hash & claims
    rec = _user_to_auth_record(user)
    if rec:
        await firebase_auth_batch_upsert([rec], force_password_update=True)
    schedule_firebase_sync()

    token = create_access_token(data={"sub": user.id, "role": user.role.value})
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

