"""
Deploy-time reminders (``manage.py check --deploy``). Warnings, not errors:
a missing key only switches seller verification off, it must not stop the
rest of BagsakAni from deploying.
"""
from django.conf import settings
from django.core.checks import Tags, Warning, register


@register(Tags.security, deploy=True)
def seller_verification_configuration(app_configs, **kwargs):
    from .services import id_analyzer_service, sms

    messages = []
    for problem in id_analyzer_service.configuration_problems():
        messages.append(Warning(
            f'Seller identity verification is unavailable: {problem}.',
            hint='Set it in the Render environment (never in Git or the app).',
            id='seller_verification.W001',
        ))
    if not sms.is_available():
        messages.append(Warning(
            f'Seller verification SMS is unavailable (SMS_BACKEND={settings.SMS_BACKEND!r}).',
            hint="Set SMS_BACKEND='semaphore' and SEMAPHORE_API_KEY.",
            id='seller_verification.W002',
        ))
    if not getattr(settings, 'IDENTITY_FIELD_ENCRYPTION_KEY', ''):
        messages.append(Warning(
            'IDENTITY_FIELD_ENCRYPTION_KEY is not set; identity fields use a key derived from SECRET_KEY.',
            hint='Generate one with cryptography.fernet.Fernet.generate_key() and keep it in Render.',
            id='seller_verification.W003',
        ))
    return messages
