"""
Email utility — sends verification OTP and password reset emails reliably.
Supports Brevo HTTPS API, Resend HTTPS API, configurable Vercel HTTPS relay,
and direct SMTP SSL/STARTTLS using environment variables only.
"""

import asyncio
import logging
import smtplib
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
from email.utils import formatdate, make_msgid

import httpx

from app.core.config import get_settings

logger = logging.getLogger(__name__)


def _build_reset_email_html(reset_link: str, user_name: str) -> str:
    """Build a branded HTML email for password reset."""
    return f"""
    <!DOCTYPE html>
    <html>
    <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
    </head>
    <body style="margin:0; padding:0; background-color:#f4f4f5; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;">
        <table width="100%" cellpadding="0" cellspacing="0" style="background-color:#f4f4f5; padding: 40px 20px;">
            <tr>
                <td align="center">
                    <table width="100%" cellpadding="0" cellspacing="0" style="max-width:480px; background-color:#ffffff; border-radius:16px; overflow:hidden; box-shadow: 0 4px 24px rgba(0,0,0,0.08);">
                        <tr>
                            <td style="background: linear-gradient(135deg, #f59e0b, #eab308, #ca8a04); padding: 32px 32px 24px; text-align:center;">
                                <div style="font-size:28px; font-weight:bold; color:#ffffff; letter-spacing:-0.5px;">YellowBird</div>
                                <div style="font-size:12px; color:rgba(255,255,255,0.85); margin-top:4px;">School Transport System</div>
                            </td>
                        </tr>
                        <tr>
                            <td style="padding: 32px;">
                                <h2 style="margin:0 0 8px; font-size:20px; color:#18181b;">Reset Your Password</h2>
                                <p style="margin:0 0 20px; font-size:14px; color:#71717a; line-height:1.6;">
                                    Hi {user_name},<br><br>
                                    We received a request to reset your password. Click the button below to set a new one. This link expires in 15 minutes.
                                </p>
                                <a href="{reset_link}" style="display:inline-block; padding:12px 32px; background: linear-gradient(135deg, #eab308, #f59e0b); color:#ffffff; text-decoration:none; border-radius:12px; font-weight:600; font-size:14px;">
                                    Reset Password
                                </a>
                                <p style="margin:24px 0 0; font-size:12px; color:#a1a1aa; line-height:1.5;">
                                    If you didn't request this, you can safely ignore this email. Your password won't change.
                                </p>
                                <hr style="margin:24px 0; border:none; border-top:1px solid #e4e4e7;">
                                <p style="margin:0; font-size:11px; color:#d4d4d8; word-break:break-all;">
                                    {reset_link}
                                </p>
                            </td>
                        </tr>
                    </table>
                </td>
            </tr>
        </table>
    </body>
    </html>
    """


def _build_otp_email_html(otp_code: str, user_name: str = "School Administrator") -> str:
    """Build a branded HTML email for OTP verification."""
    return f"""
    <!DOCTYPE html>
    <html>
    <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
    </head>
    <body style="margin:0; padding:0; background-color:#f8fafc; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif;">
        <table width="100%" cellpadding="0" cellspacing="0" style="background-color:#f8fafc; padding: 40px 16px;">
            <tr>
                <td align="center">
                    <table width="100%" cellpadding="0" cellspacing="0" style="max-width:500px; background-color:#ffffff; border-radius:20px; overflow:hidden; box-shadow: 0 10px 30px rgba(0,0,0,0.06); border: 1px solid #f1f5f9;">
                        <tr>
                            <td style="background: linear-gradient(135deg, #f59e0b 0%, #d97706 100%); padding: 36px 32px 28px; text-align:center;">
                                <div style="font-size:26px; font-weight:800; color:#ffffff; letter-spacing:-0.5px;">YellowBird</div>
                                <div style="font-size:13px; color:rgba(255,255,255,0.9); margin-top:4px; font-weight:500;">School Transport &amp; Fleet Management</div>
                            </td>
                        </tr>
                        <tr>
                            <td style="padding: 36px 32px;">
                                <h2 style="margin:0 0 12px; font-size:22px; font-weight:700; color:#0f172a; text-align:center;">
                                    Email Verification Code
                                </h2>
                                <p style="margin:0 0 24px; font-size:15px; color:#64748b; line-height:1.6; text-align:center;">
                                    Hello {user_name}, please use the 6-digit verification code below to complete your new school administrator setup.
                                </p>
                                <div style="margin: 28px 0; padding: 22px 16px; background-color: #fffbeb; border: 2px dashed #f59e0b; border-radius: 16px; text-align: center;">
                                    <div style="font-size: 12px; font-weight: 700; text-transform: uppercase; color: #b45309; letter-spacing: 1.5px; margin-bottom: 6px;">
                                        Your 6-Digit Code
                                    </div>
                                    <div style="font-size: 38px; font-weight: 800; letter-spacing: 10px; color: #78350f; font-family: monospace, Consolas, sans-serif; padding-left: 10px;">
                                        {otp_code}
                                    </div>
                                </div>
                                <div style="background-color: #f8fafc; border-radius: 12px; padding: 14px 18px; margin-bottom: 24px;">
                                    <p style="margin: 0; font-size: 13px; color: #475569; line-height: 1.5;">
                                        <strong>Valid for 10 minutes.</strong> Never share this OTP code with anyone.
                                    </p>
                                </div>
                                <p style="margin:0; font-size:13px; color:#94a3b8; line-height:1.5; text-align:center;">
                                    If you didn't request this code, you can safely ignore this email.
                                </p>
                            </td>
                        </tr>
                    </table>
                </td>
            </tr>
        </table>
    </body>
    </html>
    """


def _resolve_sender_email() -> str:
    settings = get_settings()
    return (settings.EMAIL_FROM or settings.SMTP_FROM_EMAIL or settings.SMTP_USER).strip()


async def _send_via_brevo(to: str, subject: str, html_body: str, text_body: str) -> bool:
    settings = get_settings()
    sender_email = _resolve_sender_email()
    if not settings.BREVO_API_KEY or not sender_email:
        return False

    try:
        async with httpx.AsyncClient(timeout=12.0) as client:
            res = await client.post(
                "https://api.brevo.com/v3/smtp/email",
                json={
                    "sender": {"name": "YellowBird Authentication", "email": sender_email},
                    "to": [{"email": to}],
                    "subject": subject,
                    "htmlContent": html_body,
                    "textContent": text_body,
                },
                headers={
                    "api-key": settings.BREVO_API_KEY,
                    "Content-Type": "application/json",
                    "Accept": "application/json",
                },
            )
            if 200 <= res.status_code < 300:
                logger.info("Email sent via Brevo API to %s", to)
                return True
            logger.warning("Brevo API returned %s: %s", res.status_code, res.text[:200])
    except Exception as exc:
        logger.warning("Brevo API error for %s: %s", to, exc)
    return False


def _resolve_resend_sender() -> str:
    settings = get_settings()
    candidate = (settings.EMAIL_FROM or "").strip()
    free_webmail = ("@gmail.com", "@yahoo.com", "@outlook.com", "@hotmail.com")
    if candidate and not candidate.lower().endswith(free_webmail):
        return candidate
    return "onboarding@resend.dev"


async def _send_via_resend(to: str, subject: str, html_body: str, text_body: str) -> bool:
    settings = get_settings()
    if not settings.RESEND_API_KEY:
        return False
    sender_email = _resolve_resend_sender()

    try:
        async with httpx.AsyncClient(timeout=12.0) as client:
            res = await client.post(
                "https://api.resend.com/emails",
                json={
                    "from": f"YellowBird Authentication <{sender_email}>",
                    "to": [to],
                    "subject": subject,
                    "html": html_body,
                    "text": text_body,
                },
                headers={
                    "Authorization": f"Bearer {settings.RESEND_API_KEY}",
                    "Content-Type": "application/json",
                },
            )
            if 200 <= res.status_code < 300:
                logger.info("Email sent via Resend API to %s", to)
                return True
            logger.warning("Resend API returned %s: %s", res.status_code, res.text[:200])
    except Exception as exc:
        logger.warning("Resend API error for %s: %s", to, exc)
    return False


async def _send_via_relay(to: str, subject: str, html_body: str, text_body: str) -> bool:
    settings = get_settings()
    relay_url = settings.EMAIL_RELAY_URL.strip()
    if not relay_url and settings.FRONTEND_URL and "localhost" not in settings.FRONTEND_URL:
        relay_url = f"{settings.FRONTEND_URL.rstrip('/')}/api/send-email"

    relay_secret = settings.EMAIL_RELAY_SECRET.strip()
    if not relay_url or not relay_secret:
        return False

    try:
        async with httpx.AsyncClient(timeout=12.0) as client:
            res = await client.post(
                relay_url,
                json={"to": to, "subject": subject, "html": html_body, "text": text_body},
                headers={"X-YellowBird-Secret": relay_secret},
            )
            if res.status_code == 200:
                logger.info("Email sent via HTTPS relay to %s", to)
                return True
            logger.warning("HTTPS relay returned %s: %s", res.status_code, res.text[:200])
    except Exception as exc:
        logger.warning("HTTPS relay error for %s: %s", to, exc)
    return False


def _send_via_smtp(to: str, subject: str, html_body: str, text_body: str) -> bool:
    settings = get_settings()
    sender_email = _resolve_sender_email()
    if not settings.SMTP_HOST or not settings.SMTP_USER or not settings.SMTP_PASSWORD or not sender_email:
        return False

    msg = MIMEMultipart("alternative")
    msg["Subject"] = subject
    msg["From"] = f"YellowBird Authentication <{sender_email}>"
    msg["Reply-To"] = sender_email
    msg["To"] = to
    msg["Date"] = formatdate(localtime=True)
    msg["Message-ID"] = make_msgid(domain=sender_email.split("@")[-1] if "@" in sender_email else None)
    msg.attach(MIMEText(text_body, "plain", "utf-8"))
    msg.attach(MIMEText(html_body, "html", "utf-8"))
    envelope_from = settings.SMTP_USER.strip() or sender_email

    # Try SSL (465) then configured STARTTLS port (e.g. 587)
    try:
        with smtplib.SMTP_SSL(settings.SMTP_HOST, 465, timeout=8) as server:
            server.login(settings.SMTP_USER, settings.SMTP_PASSWORD)
            server.sendmail(envelope_from, [to], msg.as_string())
        logger.info("Email sent via SMTP SSL (465) to %s", to)
        return True
    except Exception as exc_ssl:
        logger.warning("SMTP SSL (465) error for %s: %s", to, exc_ssl)

    try:
        with smtplib.SMTP(settings.SMTP_HOST, settings.SMTP_PORT, timeout=8) as server:
            server.ehlo()
            server.starttls()
            server.ehlo()
            server.login(settings.SMTP_USER, settings.SMTP_PASSWORD)
            server.sendmail(envelope_from, [to], msg.as_string())
        logger.info("Email sent via SMTP STARTTLS (%s) to %s", settings.SMTP_PORT, to)
        return True
    except Exception as exc_tls:
        logger.warning("SMTP STARTTLS (%s) error for %s: %s", settings.SMTP_PORT, to, exc_tls)

    return False


async def _dispatch_email(to: str, subject: str, html_body: str, text_body: str) -> bool:
    """Try configured transactional email providers in order: Brevo -> Resend -> Relay -> SMTP."""
    if await _send_via_brevo(to, subject, html_body, text_body):
        return True
    if await _send_via_resend(to, subject, html_body, text_body):
        return True
    if await _send_via_relay(to, subject, html_body, text_body):
        return True
    if await asyncio.to_thread(_send_via_smtp, to, subject, html_body, text_body):
        return True
    return False


async def send_password_reset_email(email: str, user_name: str, reset_token: str) -> bool:
    """Send a password reset email via configured providers."""
    settings = get_settings()
    reset_link = f"{settings.FRONTEND_URL}/reset-password?token={reset_token}"
    html_body = _build_reset_email_html(reset_link, user_name)
    text_body = f"Hi {user_name}, reset your YellowBird password using this link (expires in 15 mins): {reset_link}"
    return await _dispatch_email(email, "Reset Your YellowBird Password", html_body, text_body)


async def send_otp_email(email: str, otp_code: str, user_name: str = "School Administrator") -> bool:
    """Send a 6-digit OTP verification email for new school admin registration."""
    html_body = _build_otp_email_html(otp_code, user_name)
    text_body = f"Your YellowBird verification code is {otp_code}. It expires in 10 minutes."
    subject = f"{otp_code} is your YellowBird verification code"
    return await _dispatch_email(email, subject, html_body, text_body)
