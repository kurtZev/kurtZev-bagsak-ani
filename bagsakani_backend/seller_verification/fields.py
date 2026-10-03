"""
Encryption at rest for the few identity values BagsakAni keeps (the name and
birth date read from the ID, and the seller's mobile number).

Fernet (AES-128-CBC + HMAC-SHA256) from `cryptography`. The key is
IDENTITY_FIELD_ENCRYPTION_KEY when set, otherwise one derived from SECRET_KEY.
Both are always tried when reading, so setting the explicit key later keeps
older values readable. The values are never used in lookups.
"""
import base64
import hashlib
import logging

from cryptography.fernet import Fernet, InvalidToken, MultiFernet
from django.conf import settings
from django.db import models

logger = logging.getLogger('seller_verification')

_TOKEN_PREFIX = 'gAAAA'


def _derived_key():
    digest = hashlib.sha256(f'seller_verification.fields:{settings.SECRET_KEY}'.encode('utf-8')).digest()
    return base64.urlsafe_b64encode(digest)


def _fernet():
    keys = []
    explicit = getattr(settings, 'IDENTITY_FIELD_ENCRYPTION_KEY', '')
    if explicit:
        keys.append(Fernet(explicit.encode('ascii')))
    keys.append(Fernet(_derived_key()))
    return MultiFernet(keys)


def encrypt_value(value):
    if value in (None, ''):
        return ''
    return _fernet().encrypt(str(value).encode('utf-8')).decode('ascii')


def decrypt_value(value):
    if value in (None, ''):
        return ''
    if not value.startswith(_TOKEN_PREFIX):
        # Written before encryption was in place; never the case today.
        return value
    try:
        return _fernet().decrypt(value.encode('ascii')).decode('utf-8')
    except InvalidToken:
        logger.warning('An encrypted identity field could not be decrypted (key changed?).')
        return ''


class EncryptedTextField(models.TextField):
    """A TextField stored encrypted; reads return the plain value."""

    def from_db_value(self, value, expression, connection):
        return decrypt_value(value)

    def to_python(self, value):
        if isinstance(value, str) and value.startswith(_TOKEN_PREFIX):
            return decrypt_value(value)
        return value

    def get_prep_value(self, value):
        value = super().get_prep_value(value)
        return encrypt_value(value)
