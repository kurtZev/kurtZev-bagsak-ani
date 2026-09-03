import hashlib
from django.conf import settings
from django.core.signing import TimestampSigner, BadSignature, SignatureExpired
from .models import User


class EmailVerificationTokenGenerator:
    """
    Generates and validates cryptographically signed tokens for email verification.
    Tokens expire after EMAIL_VERIFICATION_TOKEN_LIFETIME seconds (default: 24 hours).
    Does not expose sensitive information or passwords.
    """
    SALT = 'accounts.email_verification.salt'

    def make_token(self, user: User) -> str:
        signer = TimestampSigner(salt=self.SALT)
        # Payload only contains user ID and email
        payload = f"{user.id}:{user.email}"
        return signer.sign(payload)

    def check_token(self, token: str):
        """
        Validates token and returns (user, error_message).
        If valid, returns (user, None). If invalid, returns (None, error_str).
        """
        if not token or not isinstance(token, str):
            return None, "Token is required."

        signer = TimestampSigner(salt=self.SALT)
        max_age = getattr(settings, 'EMAIL_VERIFICATION_TOKEN_LIFETIME', 86400)

        try:
            unsigned = signer.unsign(token, max_age=max_age)
            user_id_str, email = unsigned.split(':', 1)
            user = User.objects.get(id=int(user_id_str), email__iexact=email)
            return user, None
        except SignatureExpired:
            return None, "Verification token has expired. Please request a new verification email."
        except (BadSignature, ValueError, User.DoesNotExist):
            return None, "Invalid verification token."


class PasswordResetTokenGenerator:
    """
    Generates and validates cryptographically signed tokens for password reset.
    Tokens expire after PASSWORD_RESET_TOKEN_LIFETIME seconds (default: 1 hour).
    Incorporates a state hash (password hash + last_login) so the token is
    single-use and automatically invalidated as soon as the password is changed.
    """
    SALT = 'accounts.password_reset.salt'

    def _get_user_state_hash(self, user: User) -> str:
        # Create a non-reversible state fingerprint
        data = f"{user.password}:{user.last_login or ''}"
        return hashlib.sha256(data.encode('utf-8')).hexdigest()[:20]

    def make_token(self, user: User) -> str:
        signer = TimestampSigner(salt=self.SALT)
        state_hash = self._get_user_state_hash(user)
        payload = f"{user.id}:{state_hash}"
        return signer.sign(payload)

    def check_token(self, token: str):
        """
        Validates reset token and returns (user, error_message).
        If valid, returns (user, None). If invalid, returns (None, error_str).
        """
        if not token or not isinstance(token, str):
            return None, "Token is required."

        signer = TimestampSigner(salt=self.SALT)
        max_age = getattr(settings, 'PASSWORD_RESET_TOKEN_LIFETIME', 3600)

        try:
            unsigned = signer.unsign(token, max_age=max_age)
            user_id_str, state_hash = unsigned.split(':', 1)
            user = User.objects.get(id=int(user_id_str))

            if self._get_user_state_hash(user) != state_hash:
                return None, "This password reset token has already been used or is no longer valid."

            return user, None
        except SignatureExpired:
            return None, "Password reset token has expired. Please request a new one."
        except (BadSignature, ValueError, User.DoesNotExist):
            return None, "Invalid password reset token."


email_verification_token_generator = EmailVerificationTokenGenerator()
password_reset_token_generator = PasswordResetTokenGenerator()
