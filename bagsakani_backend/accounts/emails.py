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
            # Never the address or the message: it can hold codes or links.
            logger.error('Failed to send email: %s', type(e).__name__)

    def _send_in_thread():
        try:
            _send()
        finally:
            # Return any DB connection the thread opened to the pool.
            from django.db import connection
            connection.close()

    if settings.EMAIL_BACKEND.endswith('locmem.EmailBackend'):
        _send()
    else:
        threading.Thread(target=_send_in_thread, daemon=True).start()
    return True


def send_verification_code_email(email: str, code: str, purpose: str, name: str = None) -> bool:
    """
    Emails a one-time verification code (accounts.email_codes). Sent inline,
    unlike the other emails, so the app can be told when delivery failed
    instead of waiting for a code that never comes. Returns False on failure;
    the code is never logged.
    """
    from .email_codes import code_lifetime

    minutes = max(1, code_lifetime() // 60)
    greeting = f"Hello {name}," if name else "Hello,"
    subject = "Your BagSakAni verification code"
    heading = "Verify your email"
    if purpose == 'REGISTER':
        intro = "Use this code to confirm your email and finish creating your BagSakAni account:"
        ignore = "If you did not try to create a BagSakAni account, you can ignore this email."
    elif purpose == 'PASSWORD_RESET':
        subject = "Your BagSakAni password reset code"
        heading = "Password reset request"
        intro = ("We received a request to reset the password of your BagSakAni account. "
                 "Enter this code in the app to choose a new password:")
        ignore = ("If you did not ask to reset your password, ignore this email: "
                  "your password stays the same and nobody can change it without this code.")
    else:
        intro = "Use this code to verify your email and log in to your BagSakAni account:"
        ignore = "If you did not try to log in to BagSakAni, you can ignore this email."
    message = f"""{greeting}

{intro}

{code}

This code expires in {minutes} minutes and can be used only once. Never share it with anyone.

{ignore}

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
        .code-box {{ background-color: #f1f8e9; padding: 15px; border-radius: 6px; font-family: monospace; font-size: 32px; letter-spacing: 8px; text-align: center; font-weight: bold; margin: 20px 0; border: 1px dashed #81c784; }}
        .footer {{ margin-top: 30px; font-size: 12px; color: #777; }}
    </style>
</head>
<body>
    <div class="container">
        <div class="header">🌱 {heading}</div>
        <p>{greeting}</p>
        <p>{intro}</p>
        <div class="code-box">{code}</div>
        <p>This code expires in <strong>{minutes} minutes</strong> and can be used only once. Never share it with anyone.</p>
        <p>{ignore}</p>
        <div class="footer">
            &copy; BagSakAni Marketplace. All rights reserved.
        </div>
    </div>
</body>
</html>
"""
    try:
        send_mail(
            subject=subject,
            message=message,
            from_email=settings.DEFAULT_FROM_EMAIL,
            recipient_list=[email],
            html_message=html_message,
            fail_silently=False,
        )
        return True
    except Exception as e:
        logger.error('Failed to send verification code email: %s', type(e).__name__)
        return False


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
