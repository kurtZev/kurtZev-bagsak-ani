import logging
import threading

from django.conf import settings
from django.core.mail import send_mail

from .models import User

logger = logging.getLogger(__name__)


def _send_in_background(**mail_kwargs) -> bool:
    """
    Sends an email without blocking the HTTP response.

    SMTP can be slow or unreachable (Render's free tier blocks outbound SMTP
    ports), and waiting on it inline made registration time out on the client.
    The test runner's locmem backend is sent inline so mail.outbox assertions
    stay deterministic.
    """
    def _send():
        try:
            send_mail(fail_silently=False, **mail_kwargs)
        except Exception as e:
            logger.error(f"Failed to send email to {mail_kwargs.get('recipient_list')}: {e}")

    if settings.EMAIL_BACKEND.endswith('locmem.EmailBackend'):
        _send()
    else:
        threading.Thread(target=_send, daemon=True).start()
    return True


def send_verification_email(user: User, token: str) -> bool:
    """
    Sends an email verification message containing the secure verification token.
    """
    subject = "Verify Your Email - BagSakAni"
    message = f"""Hello {user.name},

Thank you for creating an account with BagSakAni Marketplace!

To verify your email address, please use the following verification token:

{token}

This verification link/token will expire in 24 hours.

If you did not register for a BagSakAni account, please disregard this email.

Best regards,
BagSakAni Team
"""
    html_message = f"""
<!DOCTYPE html>
<html>
<head>
    <style>
        body {{ font-family: Arial, sans-serif; line-height: 1.6; color: #333; }}
        .container {{ max-width: 600px; margin: 0 auto; padding: 20px; border: 1px solid #e0e0e0; border-radius: 8px; }}
        .header {{ color: #2e7d32; font-size: 24px; font-weight: bold; margin-bottom: 20px; }}
        .token-box {{ background-color: #f1f8e9; padding: 15px; border-radius: 6px; font-family: monospace; font-size: 14px; word-break: break-all; margin: 20px 0; border: 1px dashed #81c784; }}
        .footer {{ margin-top: 30px; font-size: 12px; color: #777; }}
    </style>
</head>
<body>
    <div class="container">
        <div class="header">🌱 Welcome to BagSakAni!</div>
        <p>Hello <strong>{user.name}</strong>,</p>
        <p>Thank you for registering. Please verify your email address using the token below:</p>
        <div class="token-box">{token}</div>
        <p>This token is valid for <strong>24 hours</strong>.</p>
        <p>If you did not create this account, you can safely ignore this email.</p>
        <div class="footer">
            &copy; BagSakAni Marketplace. All rights reserved.
        </div>
    </div>
</body>
</html>
"""
    return _send_in_background(
        subject=subject,
        message=message,
        from_email=settings.DEFAULT_FROM_EMAIL,
        recipient_list=[user.email],
        html_message=html_message,
    )


def send_password_reset_email(user: User, token: str) -> bool:
    """
    Sends a password reset email containing the single-use reset token.
    """
    subject = "Reset Your Password - BagSakAni"
    message = f"""Hello {user.name},

We received a request to reset your password for your BagSakAni account.

Please use the following password reset token:

{token}

This token will expire in 1 hour and can only be used once.

If you did not request a password reset, please ignore this email. Your password will remain unchanged.

Best regards,
BagSakAni Team
"""
    html_message = f"""
<!DOCTYPE html>
<html>
<head>
    <style>
        body {{ font-family: Arial, sans-serif; line-height: 1.6; color: #333; }}
        .container {{ max-width: 600px; margin: 0 auto; padding: 20px; border: 1px solid #e0e0e0; border-radius: 8px; }}
        .header {{ color: #d32f2f; font-size: 24px; font-weight: bold; margin-bottom: 20px; }}
        .token-box {{ background-color: #ffebee; padding: 15px; border-radius: 6px; font-family: monospace; font-size: 14px; word-break: break-all; margin: 20px 0; border: 1px dashed #ef9a9a; }}
        .footer {{ margin-top: 30px; font-size: 12px; color: #777; }}
    </style>
</head>
<body>
    <div class="container">
        <div class="header">🔒 Password Reset Request</div>
        <p>Hello <strong>{user.name}</strong>,</p>
        <p>We received a request to reset the password for your BagSakAni account.</p>
        <p>Use the token below to set a new password:</p>
        <div class="token-box">{token}</div>
        <p>This token is valid for <strong>1 hour</strong> and can only be used once.</p>
        <p>If you did not request this change, please ignore this email. Your password remains safe.</p>
        <div class="footer">
            &copy; BagSakAni Marketplace. All rights reserved.
        </div>
    </div>
</body>
</html>
"""
    return _send_in_background(
        subject=subject,
        message=message,
        from_email=settings.DEFAULT_FROM_EMAIL,
        recipient_list=[user.email],
        html_message=html_message,
    )
