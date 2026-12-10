import re
from django.contrib.auth import authenticate
from django.contrib.auth.password_validation import validate_password
from django.core.exceptions import ValidationError as DjangoValidationError
from django.db import transaction
from rest_framework import serializers
from rest_framework.exceptions import APIException
from rest_framework_simplejwt.serializers import TokenObtainPairSerializer
from rest_framework_simplejwt.tokens import RefreshToken

from config import throttling
from config.upload_validation import validate_image_upload
from . import email_codes
from .age import BirthDateRequired, check_birth_date, confirm_adult
from .models import User
from .phone_numbers import normalize_ph_mobile
from .tokens import password_reset_token_generator, email_verification_token_generator


def _clean_phone(value):
    """
    Philippine mobile numbers are stored in one format, +639XXXXXXXXX, so the
    same number never appears in two spellings (and a verified number stays
    verified when retyped differently). Other numbers keep the old rule.
    """
    if value:
        cleaned = re.sub(r'[\s\-()]', '', value)
        ph_mobile = normalize_ph_mobile(cleaned)
        if ph_mobile:
            return ph_mobile
        if not re.match(r'^\+?\d{10,15}$', cleaned):
            raise serializers.ValidationError(
                "Invalid phone number format. Please provide a valid phone number (e.g., 09123456789 or +639123456789)."
            )
        return cleaned
    return value


class UserSerializer(serializers.ModelSerializer):
    """
    Serializer for viewing and updating user profile data.
    Includes capability flags for buyer and seller modes.
    """
    is_buyer = serializers.BooleanField(read_only=True)
    is_seller = serializers.BooleanField(read_only=True)
    has_seller_profile = serializers.BooleanField(read_only=True)
    seller_status = serializers.CharField(read_only=True)
    seller_profile = serializers.SerializerMethodField(read_only=True)
    # Reuses the existing SellerSubscription record — no duplicate plan data.
    subscription = serializers.SerializerMethodField(read_only=True)
    is_pro = serializers.SerializerMethodField(read_only=True)
    # The account has a password this API checks (staff, and accounts made
    # before Supabase), so the app's Settings -> Security can change it with
    # /api/auth/password/change/. Linked accounts change theirs in Supabase.
    can_change_password = serializers.SerializerMethodField(read_only=True)
    # Optional in every direction: an account may simply have no picture.
    #  * omit the field       -> the current picture is left untouched
    #  * send a file          -> that exact file becomes the picture
    #  * send null            -> the picture is cleared
    # The app's blank avatar is a UI fallback only and is never uploaded here.
    profile_image = serializers.ImageField(required=False, allow_null=True)

    class Meta:
        model = User
        fields = [
            'id',
            'name',
            'email',
            'phone',
            'phone_verified',
            'phone_verified_at',
            'profile_image',
            'role',
            'is_buyer',
            'is_seller',
            'has_seller_profile',
            'seller_status',
            'seller_profile',
            'subscription',
            'is_pro',
            'is_active',
            'is_verified',
            'must_change_password',
            'can_change_password',
            'created_at',
            'updated_at',
        ]
        read_only_fields = [
            'id',
            'email',
            # Set by bootstrap_site, cleared by a password change or reset.
            'must_change_password',
            # Set only by /api/auth/firebase/phone/verify/.
            'phone_verified',
            'phone_verified_at',
            'role',
            'is_buyer',
            'is_seller',
            'has_seller_profile',
            'seller_status',
            'seller_profile',
            'subscription',
            'is_pro',
            'is_active',
            'is_verified',
            'created_at',
            'updated_at',
        ]

    def get_subscription(self, obj):
        """Plan and status, so the app can show Pro state on one round trip."""
        from subscriptions.services import subscription_summary
        return subscription_summary(obj)

    def get_can_change_password(self, obj):
        return obj.has_usable_password() and not (obj.firebase_uid or obj.supabase_uid)

    def get_is_pro(self, obj):
        """Convenience flag. The backend permissions remain authoritative."""
        from subscriptions.services import user_has_active_pro_subscription
        return user_has_active_pro_subscription(obj)

    def get_seller_profile(self, obj):
        if hasattr(obj, 'seller_profile'):
            sp = obj.seller_profile
            request = self.context.get('request')
            shop_image_url = None
            if sp.shop_image:
                shop_image_url = request.build_absolute_uri(sp.shop_image.url) if request else sp.shop_image.url
            return {
                'id': sp.id,
                'shop_name': sp.shop_name,
                'owner_name': sp.owner_name,
                'seller_type': sp.seller_type,
                'seller_type_display': sp.get_seller_type_display(),
                'status': sp.status,
                'produce_type': sp.produce_type,
                'phone': sp.phone,
                'address': sp.address,
                'description': sp.description,
                'shop_image': shop_image_url,
                'delivery_enabled': sp.delivery_enabled,
                'rejection_reason': sp.rejection_reason,
            }
        return None

    def validate_profile_image(self, value):
        """Mirrors the products app: reject oversized or unreadable uploads.

        A cleared picture (``None``) is allowed through untouched.
        """
        return validate_image_upload(value, max_mb=5, field_label='Profile image')

    def validate_phone(self, value):
        return _clean_phone(value)

    def validate_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Name cannot be blank.")
        return value.strip()


class UserSummarySerializer(serializers.ModelSerializer):
    """
    Lightweight user serializer for authentication payloads with capability flags.
    """
    is_buyer = serializers.BooleanField(read_only=True)
    is_seller = serializers.BooleanField(read_only=True)
    has_seller_profile = serializers.BooleanField(read_only=True)
    seller_status = serializers.CharField(read_only=True)

    class Meta:
        model = User
        fields = [
            'id',
            'name',
            'email',
            'role',
            'is_buyer',
            'is_seller',
            'has_seller_profile',
            'seller_status',
        ]


class OptionalDateField(serializers.DateField):
    """A date that may be left out: an empty string counts as not sent."""

    def to_internal_value(self, value):
        if value in ('', None):
            return None
        return super().to_internal_value(value)


class UserRegistrationSerializer(serializers.ModelSerializer):
    """
    Serializer for user registration.
    """
    password = serializers.CharField(
        write_only=True,
        required=True,
        style={'input_type': 'password'}
    )
    password_confirm = serializers.CharField(
        write_only=True,
        required=True,
        style={'input_type': 'password'}
    )
    # The account type chosen on the sign-up screen. Required, so an account
    # is never created with a type the user did not pick. It sets the
    # starting experience only: selling still needs an approved seller
    # application (SellerProfile), and ADMIN can never be chosen here.
    # Owner 2026-12-10: sign-up no longer asks; everyone starts as a BUYER
    # and Sell on the home screen starts the seller application. Older app
    # builds still send BUYER or SELLER, which is kept.
    role = serializers.CharField(required=False, allow_blank=True, default=User.Role.BUYER)

    # Proof from /api/auth/register/verify-code/ that the caller owns the
    # email. Without it no account is created, whichever client is calling.
    email_verification_token = serializers.CharField(
        write_only=True,
        required=True,
        trim_whitespace=True,
        error_messages={
            'required': email_codes.RegistrationProofInvalid.message,
            'blank': email_codes.RegistrationProofInvalid.message,
            'null': email_codes.RegistrationProofInvalid.message,
        },
    )

    # 18+ only; see accounts.age. The app sends adult_confirmed; older
    # builds send a birth date instead.
    birth_date = OptionalDateField(
        required=False,
        allow_null=True,
        error_messages={'invalid': 'Please enter a valid date of birth.'},
    )
    adult_confirmed = serializers.BooleanField(required=False, default=False, write_only=True)

    class Meta:
        model = User
        fields = [
            'id',
            'name',
            'email',
            'password',
            'password_confirm',
            'phone',
            'role',
            'birth_date',
            'adult_confirmed',
            'email_verification_token',
        ]
        # No model UniqueValidator: it runs before validate_email and would
        # answer an exact duplicate with its own generic message (and skip
        # the pending/registered distinction). validate_email checks, and
        # the case-insensitive DB constraint catches races.
        extra_kwargs = {'email': {'validators': []}}

    def validate_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Name is required.")
        if len(value.strip()) < 2:
            raise serializers.ValidationError("Name must be at least 2 characters long.")
        return value.strip()

    def validate_email(self, value):
        if not value:
            raise serializers.ValidationError("Email is required.")
        email = value.strip().lower()
        if User.objects.filter(email__iexact=email).exists():
            raise serializers.ValidationError(EMAIL_ALREADY_REGISTERED_MESSAGE)
        return email

    def validate_phone(self, value):
        return _clean_phone(value)

    def validate_birth_date(self, value):
        return check_birth_date(value) if value else None

    def validate_role(self, value):
        role = (value or '').strip().upper() or User.Role.BUYER
        if role == User.Role.ADMIN:
            raise serializers.ValidationError("Cannot register with ADMIN role.")
        if role not in (User.Role.BUYER, User.Role.SELLER):
            raise serializers.ValidationError("Invalid role selected. Must be BUYER or SELLER.")
        return role

    def validate(self, attrs):
        password = attrs.get('password')
        password_confirm = attrs.get('password_confirm')

        if password != password_confirm:
            raise serializers.ValidationError({"password_confirm": "Passwords do not match."})

        confirm_adult(attrs, serializers.ValidationError(
            {'adult_confirmed': 'Please confirm you are 18 or older.'}))

        # Validate password strength
        try:
            temp_user = User(email=attrs.get('email', ''))
            validate_password(password, user=temp_user)
        except DjangoValidationError as err:
            raise serializers.ValidationError({"password": list(err.messages)})

        if not re.search(r'[A-Za-z]', password) or not re.search(r'\d', password):
            raise serializers.ValidationError(
                {"password": "Password must contain both letters and numbers."}
            )

        # Last, so form mistakes are reported first; the proof stays valid
        # for a corrected retry.
        self._check_email_proof(attrs)

        return attrs

    def _check_email_proof(self, attrs):
        email_codes.check_registration_proof(attrs.get('email_verification_token'), attrs.get('email'))

    def create(self, validated_data):
        from django.db import IntegrityError, transaction

        validated_data.pop('password_confirm', None)
        validated_data.pop('adult_confirmed', None)
        proof = validated_data.pop('email_verification_token')
        password = validated_data.pop('password')
        try:
            with transaction.atomic():
                email_codes.consume_registration_proof(proof, validated_data['email'])
                return User.objects.create_user(password=password, is_verified=True, **validated_data)
        except IntegrityError:
            # The same email registered a moment ago by a parallel request.
            raise serializers.ValidationError({'email': EMAIL_ALREADY_REGISTERED_MESSAGE})


class CustomTokenObtainPairSerializer(TokenObtainPairSerializer):
    """
    Custom JWT login serializer returning access token, refresh token, and user info.
    """
    username_field = 'email'

    def validate(self, attrs):
        email = attrs.get('email')
        password = attrs.get('password')

        if not email or not password:
            raise serializers.ValidationError("Must include 'email' and 'password'.")

        email = email.strip().lower()
        attrs['email'] = email

        invalid = serializers.ValidationError({"detail": "No active account found with the given credentials."})

        try:
            user = User.objects.get(email__iexact=email)
        except User.DoesNotExist:
            # Hash anyway so an unknown email takes as long as a wrong
            # password; otherwise response time reveals which emails exist.
            User().set_password(password)
            raise invalid

        if not user.check_password(password):
            raise invalid

        # Same message as a wrong password: a distinct one would confirm the
        # password is correct for a disabled account.
        if not user.is_active:
            raise invalid

        # Once linked, Firebase or Supabase holds the password. The Django one
        # is frozen at link time, so it would keep working after a password
        # reset there; linked accounts sign in through that exchange only.
        if user.firebase_uid or user.supabase_uid:
            raise invalid

        # The right password is enough to log in: whether the email was
        # verified is not checked here (that is part of sign-up only).

        refresh = RefreshToken.for_user(user)

        return {
            'access': str(refresh.access_token),
            'refresh': str(refresh),
            'user': {
                'id': user.id,
                'name': user.name,
                'email': user.email,
                'phone': user.phone or '',
                'phone_verified': user.phone_verified,
                'role': user.role,
                # True: open "Choose your own password" before anything else.
                'must_change_password': user.must_change_password,
                'is_buyer': user.is_buyer,
                'is_seller': user.is_seller,
                'has_seller_profile': user.has_seller_profile,
                'seller_status': user.seller_status,
                'seller_profile': {
                    'id': user.seller_profile.id,
                    'shop_name': user.seller_profile.shop_name,
                    'owner_name': user.seller_profile.owner_name,
                    'seller_type': user.seller_profile.seller_type,
                    'seller_type_display': user.seller_profile.get_seller_type_display(),
                    'status': user.seller_profile.status,
                    'produce_type': user.seller_profile.produce_type,
                    'phone': user.seller_profile.phone,
                    'address': user.seller_profile.address,
                    'description': user.seller_profile.description,
                    'shop_image': user.seller_profile.shop_image.url if user.seller_profile.shop_image else None,
                    'delivery_enabled': user.seller_profile.delivery_enabled,
                    'rejection_reason': user.seller_profile.rejection_reason,
                } if hasattr(user, 'seller_profile') else None,
            }
        }


class ChangePasswordSerializer(serializers.Serializer):
    """
    Serializer for password change requests.
    """
    current_password = serializers.CharField(
        required=True,
        write_only=True,
        style={'input_type': 'password'}
    )
    new_password = serializers.CharField(
        required=True,
        write_only=True,
        style={'input_type': 'password'}
    )
    new_password_confirm = serializers.CharField(
        required=True,
        write_only=True,
        style={'input_type': 'password'}
    )

    def validate_current_password(self, value):
        user = self.context['request'].user
        if not user.check_password(value):
            raise serializers.ValidationError("Current password is not correct.")
        return value

    def validate(self, attrs):
        new_password = attrs.get('new_password')
        new_password_confirm = attrs.get('new_password_confirm')
        current_password = attrs.get('current_password')
        user = self.context['request'].user

        if new_password != new_password_confirm:
            raise serializers.ValidationError({"new_password_confirm": "New passwords do not match."})

        if new_password == current_password:
            raise serializers.ValidationError(
                {"new_password": "New password cannot be the same as the current password."}
            )

        try:
            validate_password(new_password, user=user)
        except DjangoValidationError as err:
            raise serializers.ValidationError({"new_password": list(err.messages)})

        if not re.search(r'[A-Za-z]', new_password) or not re.search(r'\d', new_password):
            raise serializers.ValidationError(
                {"new_password": "New password must contain both letters and numbers."}
            )

        return attrs

    def save(self, **kwargs):
        user = self.context['request'].user
        user.set_password(self.validated_data['new_password'])
        # Their own password now, not the owner's temporary one.
        user.must_change_password = False
        user.save()
        return user


class VerifyEmailSerializer(serializers.Serializer):
    """
    Verifies an existing account's email with the code from
    /api/auth/resend-verification/ (or login): ``email`` + ``code``.

    ``token`` alone is the older signed-link format, still accepted so that
    verification emails already sent keep working.
    """
    email = serializers.EmailField(required=False)
    code = serializers.CharField(required=False, write_only=True, trim_whitespace=True)
    token = serializers.CharField(required=False, write_only=True)

    def validate(self, attrs):
        email = attrs.get('email')
        code = attrs.get('code')
        token = attrs.get('token')

        if email and code:
            email = email_codes.normalize(email)
            email_codes.check_code(email, email_codes.Purpose.LOGIN, code)
            user = User.objects.filter(email__iexact=email).first()
            if user is None or not user.is_active:
                # The account went away after the code was sent.
                raise email_codes.InvalidCode()
            attrs['user'] = user
            return attrs

        if token:
            user, error = email_verification_token_generator.check_token(token)
            if error or not user:
                raise serializers.ValidationError({"token": error or "Invalid verification token."})
            attrs['user'] = user
            return attrs

        raise serializers.ValidationError({"code": "Please enter the verification code."})


class RegistrationCodeRequestSerializer(serializers.Serializer):
    """Sign-up step 1: the email to verify."""
    email = serializers.EmailField(required=True)

    def validate_email(self, value):
        email = value.strip().lower()
        refuse_registered_email(email)
        return email


class RegistrationCodeVerifySerializer(RegistrationCodeRequestSerializer):
    """Sign-up step 2: the code from the email."""
    code = serializers.CharField(required=True, write_only=True, trim_whitespace=True)

    def validate(self, attrs):
        row = email_codes.check_code(attrs['email'], email_codes.Purpose.REGISTER, attrs['code'])
        attrs['email_verification_token'] = email_codes.make_registration_proof(row)
        return attrs


class ResendVerificationSerializer(serializers.Serializer):
    """
    Serializer for requesting a new email verification token.
    """
    email = serializers.EmailField(required=True)

    def validate_email(self, value):
        return value.strip().lower()


class ForgotPasswordSerializer(serializers.Serializer):
    """
    Serializer for requesting a password reset email.
    """
    email = serializers.EmailField(required=True)

    def validate_email(self, value):
        return value.strip().lower()


class ResetPasswordSerializer(serializers.Serializer):
    """
    Serializer for resetting a password using a reset token.
    """
    token = serializers.CharField(required=True, write_only=True)
    new_password = serializers.CharField(
        required=True,
        write_only=True,
        style={'input_type': 'password'}
    )
    new_password_confirm = serializers.CharField(
        required=True,
        write_only=True,
        style={'input_type': 'password'}
    )

    def validate(self, attrs):
        token = attrs.get('token')
        new_password = attrs.get('new_password')
        new_password_confirm = attrs.get('new_password_confirm')

        user, error = password_reset_token_generator.check_token(token)
        if error or not user:
            raise serializers.ValidationError({"token": error or "Invalid or expired password reset token."})

        if new_password != new_password_confirm:
            raise serializers.ValidationError({"new_password_confirm": "New passwords do not match."})

        try:
            validate_password(new_password, user=user)
        except DjangoValidationError as err:
            raise serializers.ValidationError({"new_password": list(err.messages)})

        if not re.search(r'[A-Za-z]', new_password) or not re.search(r'\d', new_password):
            raise serializers.ValidationError(
                {"new_password": "New password must contain both letters and numbers."}
            )

        attrs['user'] = user
        return attrs

    def save(self, **kwargs):
        user = self.validated_data['user']
        user.set_password(self.validated_data['new_password'])
        user.must_change_password = False
        user.save()
        return user


class PasswordResetInvalidPassword(APIException):
    """The new password was refused; ``detail`` says why, in plain words."""
    status_code = 400

    def __init__(self, message, error_code='WEAK_PASSWORD'):
        super().__init__()
        self.detail = {'detail': message, 'error_code': error_code}


class PasswordResetFailed(APIException):
    status_code = 503
    default_code = 'PASSWORD_RESET_FAILED'

    def __init__(self):
        super().__init__()
        self.detail = {
            'detail': 'We could not reset your password right now. Please try again in a few minutes.',
            'error_code': 'PASSWORD_RESET_FAILED',
        }


def _active_user_for(email):
    return User.objects.filter(email__iexact=email, is_active=True).first()


class PasswordResetRequestSerializer(serializers.Serializer):
    """
    Forgot password, step 1: the email. ``user`` is None when no active
    account uses it; the view answers the same either way.
    """
    email = serializers.EmailField(required=True)

    def validate(self, attrs):
        email = email_codes.normalize(attrs['email'])
        attrs['email'] = email
        # A disabled account is treated as unknown: it cannot sign in anyway.
        attrs['user'] = _active_user_for(email)
        return attrs


class PasswordResetVerifySerializer(serializers.Serializer):
    """Forgot password, step 2: the emailed code -> ``reset_token``."""
    email = serializers.EmailField(required=True)
    code = serializers.CharField(required=True, write_only=True, trim_whitespace=True)

    def validate(self, attrs):
        email = email_codes.normalize(attrs['email'])
        row = email_codes.check_code(email, email_codes.Purpose.PASSWORD_RESET, attrs['code'])
        user = _active_user_for(email)
        if user is None:
            # The account went away after the code was sent.
            raise email_codes.InvalidCode()
        attrs['email'] = email
        attrs['reset_token'] = email_codes.make_password_reset_proof(row, user)
        return attrs


class PasswordResetConfirmSerializer(serializers.Serializer):
    """
    Forgot password, step 3: ``reset_token`` from step 2 and the new
    password. Changes the password where it lives -- Firebase for a linked
    account, Django otherwise -- on the same, existing user, and ends every
    session issued before.
    """
    email = serializers.EmailField(required=True)
    reset_token = serializers.CharField(required=True, write_only=True)
    new_password = serializers.CharField(required=True, write_only=True, trim_whitespace=False)
    new_password_confirm = serializers.CharField(required=True, write_only=True, trim_whitespace=False)

    def validate(self, attrs):
        email = email_codes.normalize(attrs['email'])
        new_password = attrs['new_password']
        if new_password != attrs['new_password_confirm']:
            raise PasswordResetInvalidPassword('Passwords do not match.', 'PASSWORDS_DO_NOT_MATCH')
        # Same rules as sign-up and password change. The user (when there is
        # one) lets the similarity check compare against name and email.
        try:
            validate_password(new_password, user=_active_user_for(email))
        except DjangoValidationError as err:
            raise PasswordResetInvalidPassword(err.messages[0])
        if not re.search(r'[A-Za-z]', new_password) or not re.search(r'\d', new_password):
            raise PasswordResetInvalidPassword('Password must contain both letters and numbers.')
        attrs['email'] = email
        return attrs

    def save(self, **kwargs):
        from django.utils import timezone
        from .firebase_auth import (
            FirebaseAuthUnavailable,
            mark_firebase_email_verified,
            reset_firebase_password,
            sync_unlinked_firebase_password,
        )

        email = self.validated_data['email']
        password = self.validated_data['new_password']

        # The proof is spent in the same transaction as the change: if
        # Firebase refuses, it stays usable for another try.
        with transaction.atomic():
            user_id = email_codes.consume_password_reset_proof(self.validated_data['reset_token'], email)
            user = (
                User.objects.select_for_update()
                .filter(pk=user_id, email__iexact=email, is_active=True)
                .first()
            )
            if user is None:
                raise email_codes.PasswordResetProofInvalid()

            if user.firebase_uid:
                try:
                    reset_firebase_password(user.firebase_uid, password)
                except FirebaseAuthUnavailable:
                    raise PasswordResetFailed()
                # Firebase holds the password; Django's stays unusable.
                user.set_unusable_password()
            else:
                user.set_password(password)
            # The code just proved the inbox.
            user.is_verified = True
            user.sessions_revoked_at = timezone.now()
            # The person chose this password themselves.
            user.must_change_password = False
            user.save(update_fields=['password', 'is_verified', 'sessions_revoked_at', 'must_change_password',
                                     'updated_at'])

        if user.firebase_uid:
            mark_firebase_email_verified(user.firebase_uid, user.email)
        else:
            sync_unlinked_firebase_password(
                user.email, password,
                linked_uids=lambda uid: User.objects.filter(firebase_uid=uid).exists(),
            )
        # Earlier wrong passwords must not lock the user out of the new one.
        throttling.reset('login_account', throttling.hash_identifier(user.email))
        return user


class FirebaseLoginSerializer(serializers.Serializer):
    """
    Exchanges a Firebase ID token for the app's usual SimpleJWT session.

    The token only proves who the caller is; the account is always an
    existing Django User, so every order, shop, chat and subscription stays
    attached to the same User.id.

    1. A user already linked to the token's Firebase UID is that user; no
       password is needed.
    2. Otherwise the Django user with the token's email is linked -- once,
       permanently -- after ownership is proven: a verified Firebase email, or
       that account's Django password sent with this request (how existing
       accounts move to Firebase). A Django access token is deliberately not
       enough: a stolen one would turn into permanent access. Without these
       checks anyone could create a Firebase account with someone else's
       address and take over their account.
    3. With no such user, a verified email gets a new account.

    A UID is never moved between users: an account already linked to another
    Firebase UID is refused.
    """
    id_token = serializers.CharField(write_only=True, trim_whitespace=True)
    # Only used when this login creates the Django account.
    name = serializers.CharField(write_only=True, required=False, allow_blank=True, max_length=255)
    birth_date = serializers.DateField(write_only=True, required=False, allow_null=True)
    adult_confirmed = serializers.BooleanField(write_only=True, required=False, default=False)
    # Only used to link an existing account whose Firebase email is not
    # verified. Checked, never stored, logged or echoed back.
    password = serializers.CharField(
        write_only=True, required=False, allow_blank=True, trim_whitespace=False,
        style={'input_type': 'password'},
    )

    def validate(self, attrs):
        from django.contrib.auth.models import update_last_login
        from django.db import IntegrityError, transaction
        from rest_framework import exceptions

        from .firebase_auth import (
            FirebaseAuthUnavailable,
            InvalidFirebaseToken,
            verify_firebase_id_token,
        )

        invalid = exceptions.AuthenticationFailed(
            'Your sign-in could not be verified. Please log in again.'
        )

        try:
            claims = verify_firebase_id_token(attrs['id_token'])
        except InvalidFirebaseToken:
            raise invalid
        except FirebaseAuthUnavailable:
            raise FirebaseLoginUnavailable()

        firebase_uid = claims.get('uid') or claims.get('sub')
        email = (claims.get('email') or '').strip().lower()
        if not firebase_uid or not email:
            raise invalid
        email_verified = claims.get('email_verified') is True

        user = User.objects.filter(firebase_uid=firebase_uid).first()

        if user is None:
            user = User.objects.filter(email__iexact=email).first()

            if user is None:
                # A brand-new account; nothing to take over, but only a
                # confirmed address may claim it so it cannot be squatted.
                if not email_verified:
                    raise EmailNotVerified()
                name = (attrs.get('name') or claims.get('name') or '').strip()
                if len(name) < 2:
                    raise serializers.ValidationError({'name': 'Name is required.'})
                birth_date = confirm_adult(attrs, BirthDateRequired())
                try:
                    with transaction.atomic():
                        user = User.objects.create_user(
                            email=email,
                            name=name,
                            password=None,  # Firebase holds the password.
                            is_verified=True,
                            firebase_uid=firebase_uid,
                            birth_date=birth_date,
                        )
                except IntegrityError:
                    # The same person finishing sign-up on two devices at once.
                    user = User.objects.filter(firebase_uid=firebase_uid).first()
                    if user is None:
                        raise FirebaseAccountConflict()
            else:
                # Ownership first, so an unproven caller cannot learn whether
                # the account is linked elsewhere.
                if not (email_verified or self._password_proves_ownership(user, attrs.get('password'))):
                    raise EmailNotVerified()
                if user.firebase_uid:
                    raise FirebaseAccountConflict()
                try:
                    with transaction.atomic():
                        # Conditional, so a concurrent link is never overwritten.
                        linked = User.objects.filter(
                            pk=user.pk, firebase_uid__isnull=True,
                        ).update(firebase_uid=firebase_uid)
                except IntegrityError:
                    raise FirebaseAccountConflict()
                if not linked:
                    user.refresh_from_db(fields=['firebase_uid'])
                    if user.firebase_uid != firebase_uid:
                        raise FirebaseAccountConflict()
                user.firebase_uid = firebase_uid

        # Same message as a bad token: a distinct one would confirm the
        # account exists but is disabled.
        if not user.is_active:
            raise invalid

        # Only when the verified address is this account's address; a linked
        # user may since have changed their Firebase email.
        if email_verified and not user.is_verified and user.email.lower() == email:
            user.is_verified = True
            user.save(update_fields=['is_verified', 'updated_at'])

        # Firebase checked the password, so this is a normal login: it is not
        # held back while the email is unverified (as with /api/auth/login/).

        update_last_login(None, user)
        refresh = RefreshToken.for_user(user)

        # Same shape as CustomTokenObtainPairSerializer, so the app stores and
        # uses this session exactly like a password login.
        return {
            'access': str(refresh.access_token),
            'refresh': str(refresh),
            'user': {
                'id': user.id,
                'name': user.name,
                'email': user.email,
                'phone': user.phone or '',
                'phone_verified': user.phone_verified,
                'role': user.role,
                # True: open "Choose your own password" before anything else.
                'must_change_password': user.must_change_password,
                'is_buyer': user.is_buyer,
                'is_seller': user.is_seller,
                'has_seller_profile': user.has_seller_profile,
                'seller_status': user.seller_status,
                'seller_profile': {
                    'id': user.seller_profile.id,
                    'shop_name': user.seller_profile.shop_name,
                    'owner_name': user.seller_profile.owner_name,
                    'seller_type': user.seller_profile.seller_type,
                    'seller_type_display': user.seller_profile.get_seller_type_display(),
                    'status': user.seller_profile.status,
                    'produce_type': user.seller_profile.produce_type,
                    'phone': user.seller_profile.phone,
                    'address': user.seller_profile.address,
                    'description': user.seller_profile.description,
                    'shop_image': user.seller_profile.shop_image.url if user.seller_profile.shop_image else None,
                    'delivery_enabled': user.seller_profile.delivery_enabled,
                    'rejection_reason': user.seller_profile.rejection_reason,
                } if hasattr(user, 'seller_profile') else None,
            }
        }


    @staticmethod
    def _password_proves_ownership(user, password):
        """
        Checks the account's Django password for a one-time link. Counts
        against the same per-account budget as /api/auth/login/, so this
        endpoint cannot be used to guess passwords faster.
        """
        from rest_framework.exceptions import Throttled

        from config import throttling

        if not password:
            return False
        account = throttling.hash_identifier(user.email.lower())
        allowed, retry_after = throttling.hit('login_account', account)
        if not allowed:
            raise Throttled(wait=retry_after)
        if not user.check_password(password):
            return False
        throttling.reset('login_account', account)
        return True


def login_payload(user):
    """The session + user answer shared by every login exchange."""
    refresh = RefreshToken.for_user(user)
    return {
        'access': str(refresh.access_token),
        'refresh': str(refresh),
        'user': {
            'id': user.id,
            'name': user.name,
            'email': user.email,
            'phone': user.phone or '',
            'phone_verified': user.phone_verified,
            'role': user.role,
            'must_change_password': user.must_change_password,
            'is_buyer': user.is_buyer,
            'is_seller': user.is_seller,
            'has_seller_profile': user.has_seller_profile,
            'seller_status': user.seller_status,
            'seller_profile': {
                'id': user.seller_profile.id,
                'shop_name': user.seller_profile.shop_name,
                'owner_name': user.seller_profile.owner_name,
                'seller_type': user.seller_profile.seller_type,
                'seller_type_display': user.seller_profile.get_seller_type_display(),
                'status': user.seller_profile.status,
                'produce_type': user.seller_profile.produce_type,
                'phone': user.seller_profile.phone,
                'address': user.seller_profile.address,
                'description': user.seller_profile.description,
                'shop_image': user.seller_profile.shop_image.url if user.seller_profile.shop_image else None,
                'delivery_enabled': user.seller_profile.delivery_enabled,
                'rejection_reason': user.seller_profile.rejection_reason,
            } if hasattr(user, 'seller_profile') else None,
        },
    }


class SupabaseLoginSerializer(serializers.Serializer):
    """
    Exchanges a Supabase Auth access token (email + password or Google, on
    web, Android and iOS) for the app's usual SimpleJWT session.

    1. A user already linked to the token's Supabase user id (``sub``) is
       that user.
    2. Otherwise the Django user with the token's email is linked -- once,
       permanently -- but only when Supabase (or Google) confirmed the email,
       so nobody can take over an account by signing up to Supabase with
       someone else's address.
    3. With no such user, a confirmed email gets a new account. That needs a
       name and the 18+ confirmation (accounts.age.confirm_adult); the role
       defaults to BUYER. When one is missing nothing is created and the
       answer is 400 PROFILE_REQUIRED with ``missing``, so the app asks and
       sends the same token again with those fields.

    A Supabase id is never moved between users.
    """
    access_token = serializers.CharField(write_only=True, trim_whitespace=True)
    # Only used when this login creates the Django account.
    role = serializers.CharField(write_only=True, required=False, allow_blank=True)
    name = serializers.CharField(write_only=True, required=False, allow_blank=True, max_length=255)
    first_name = serializers.CharField(write_only=True, required=False, allow_blank=True, max_length=120)
    last_name = serializers.CharField(write_only=True, required=False, allow_blank=True, max_length=120)
    birth_date = serializers.DateField(write_only=True, required=False, allow_null=True)
    adult_confirmed = serializers.BooleanField(write_only=True, required=False, default=False)
    phone = serializers.CharField(write_only=True, required=False, allow_blank=True, max_length=20)

    def validate_role(self, value):
        role = (value or '').strip().upper()
        if not role:
            return ''
        if role not in (User.Role.BUYER, User.Role.SELLER):
            raise serializers.ValidationError('Please choose an account type: Buyer or Seller.')
        return role

    def validate_phone(self, value):
        return _clean_phone(value) if value else ''

    def _name(self, attrs, claims):
        name = (attrs.get('name') or '').strip()
        if not name:
            name = ' '.join(
                part for part in ((attrs.get('first_name') or '').strip(), (attrs.get('last_name') or '').strip())
                if part
            )
        if not name:
            meta = claims.get('user_metadata') or {}
            name = str(meta.get('full_name') or meta.get('name') or '').strip()
        return name[:255]

    def validate(self, attrs):
        from django.contrib.auth.models import update_last_login
        from django.db import IntegrityError, transaction
        from rest_framework import exceptions

        from .supabase_auth import (
            InvalidSupabaseToken,
            SupabaseAuthUnavailable,
            email_is_verified,
            verify_supabase_access_token,
        )

        invalid = exceptions.AuthenticationFailed(
            'Your sign-in could not be verified. Please log in again.'
        )

        try:
            claims = verify_supabase_access_token(attrs['access_token'])
        except InvalidSupabaseToken:
            raise invalid
        except SupabaseAuthUnavailable:
            raise SupabaseLoginUnavailable()

        supabase_uid = str(claims.get('sub') or '')
        email = (claims.get('email') or '').strip().lower()
        if not supabase_uid or not email:
            raise invalid
        _verified = []

        def verified():
            # Asked from Supabase only when needed (link, create, upgrade), once.
            if not _verified:
                try:
                    _verified.append(email_is_verified(claims, attrs['access_token']))
                except InvalidSupabaseToken:
                    raise invalid
                except SupabaseAuthUnavailable:
                    raise SupabaseLoginUnavailable()
            return _verified[0]

        created = False

        user = User.objects.filter(supabase_uid=supabase_uid).first()

        if user is None:
            user = User.objects.filter(email__iexact=email).first()

            if user is None:
                if not verified():
                    raise EmailNotVerified()
                name = self._name(attrs, claims)
                missing = []
                if len(name) < 2:
                    missing.append('name')
                if not attrs.get('birth_date') and attrs.get('adult_confirmed') is not True:
                    # New app builds answer adult_confirmed, older ones a
                    # birth date; each shows the field it knows.
                    missing += ['adult_confirmed', 'birth_date']
                if missing:
                    raise ProfileRequired(missing)
                birth_date = confirm_adult(attrs, ProfileRequired(['adult_confirmed', 'birth_date']))
                try:
                    with transaction.atomic():
                        user = User.objects.create_user(
                            email=email,
                            name=name,
                            password=None,  # Supabase holds the password.
                            is_verified=True,
                            supabase_uid=supabase_uid,
                            birth_date=birth_date,
                            # Everyone starts as a buyer; Sell on the home
                            # screen starts the seller application.
                            role=attrs.get('role') or User.Role.BUYER,
                            phone=attrs.get('phone') or None,
                        )
                    created = True
                except IntegrityError:
                    # The same person finishing sign-up on two devices at once.
                    user = User.objects.filter(supabase_uid=supabase_uid).first()
                    if user is None:
                        raise SupabaseAccountConflict()
            else:
                # Ownership first, so an unproven caller cannot learn whether
                # the account is linked elsewhere.
                if not verified():
                    raise EmailNotVerified()
                if user.supabase_uid:
                    raise SupabaseAccountConflict()
                try:
                    with transaction.atomic():
                        # Conditional, so a concurrent link is never overwritten.
                        linked = User.objects.filter(
                            pk=user.pk, supabase_uid__isnull=True,
                        ).update(supabase_uid=supabase_uid)
                except IntegrityError:
                    raise SupabaseAccountConflict()
                if not linked:
                    user.refresh_from_db(fields=['supabase_uid'])
                    if user.supabase_uid != supabase_uid:
                        raise SupabaseAccountConflict()
                user.supabase_uid = supabase_uid

        # Same message as a bad token: a distinct one would confirm the
        # account exists but is disabled or deleted.
        if not user.is_active or user.deleted_at is not None:
            raise invalid

        if not user.is_verified and user.email.lower() == email and verified():
            user.is_verified = True
            user.save(update_fields=['is_verified', 'updated_at'])

        update_last_login(None, user)
        payload = login_payload(user)
        payload['created'] = created
        # Older accounts may have no usable name; PATCH /api/users/me/ fixes it.
        payload['needs_profile'] = len((user.name or '').strip()) < 2
        return payload


class ProfileRequired(APIException):
    """400 on a first Supabase sign-in without the sign-up fields; nothing was created."""
    status_code = 400

    def __init__(self, missing):
        super().__init__({
            'detail': 'Please finish creating your account.',
            'error_code': 'PROFILE_REQUIRED',
        })
        # After super(), which would turn the list items into ErrorDetails.
        self.detail['needs_profile'] = True
        self.detail['missing'] = list(missing)


class SupabaseAccountConflict(APIException):
    """409: the account is linked to a different Supabase user."""
    status_code = 409

    def __init__(self):
        super().__init__({
            'detail': 'This account is linked to a different sign-in. Please contact support.',
            'error_code': 'SUPABASE_ACCOUNT_CONFLICT',
        })


class SupabaseLoginUnavailable(APIException):
    """503: the server cannot check Supabase sign-ins (not configured or unreachable)."""
    status_code = 503

    def __init__(self):
        super().__init__({
            'detail': 'Sign-in is not available right now. Please try again in a few minutes.',
            'error_code': 'SUPABASE_AUTH_UNAVAILABLE',
        })


class FirebaseRegistrationSerializer(UserRegistrationSerializer):
    """
    Sign-up with Firebase Authentication, validated like /api/auth/register/
    (same fields, password rules, role choices and messages -- inherited). A
    registered email is refused with 409 EMAIL_ALREADY_REGISTERED.

    Creates the Firebase email/password account through Firebase Admin, then
    the Django user already linked to it by firebase_uid and with no Django
    password. A Firebase account with this email that no Django user uses (an
    earlier, unfinished sign-up) is taken over instead of blocking the address.

    Email ownership:
    * Usually no ``email_verification_token``: both accounts are created
      unverified. The app then sends Firebase's verification link as part of
      sign-up; opening it marks the Django user verified (the verified
      Firebase ID token at /api/auth/firebase/). Logging in does not wait
      for it.
    * With a code proof from /api/auth/register/verify-code/, both are
      created already verified.

    If the Django user cannot be saved, the Firebase account is removed
    again, so no half-created account is left behind. The password is passed
    to Firebase only; it is never stored or logged.
    """

    email_verification_token = serializers.CharField(
        write_only=True, required=False, allow_blank=True, trim_whitespace=True,
    )

    def validate_email(self, value):
        if not value:
            raise serializers.ValidationError("Email is required.")
        email = value.strip().lower()
        refuse_registered_email(email)
        return email

    def _check_email_proof(self, attrs):
        if attrs.get('email_verification_token'):
            super()._check_email_proof(attrs)

    def create(self, validated_data):
        from django.db import IntegrityError, transaction

        from .firebase_auth import (
            FirebaseAuthUnavailable,
            FirebaseEmailExists,
            adopt_firebase_user,
            create_firebase_user,
            delete_firebase_user,
        )

        duplicate = EmailAlreadyRegistered()

        validated_data.pop('password_confirm', None)
        validated_data.pop('adult_confirmed', None)
        proof = validated_data.pop('email_verification_token', None) or None
        verified = proof is not None
        password = validated_data.pop('password')
        try:
            try:
                firebase_uid = create_firebase_user(
                    email=validated_data['email'],
                    password=password,
                    display_name=validated_data['name'],
                    email_verified=verified,
                )
            except FirebaseEmailExists:
                if User.objects.filter(email__iexact=validated_data['email']).exists():
                    raise
                firebase_uid = adopt_firebase_user(
                    email=validated_data['email'],
                    password=password,
                    display_name=validated_data['name'],
                    email_verified=verified,
                )
                if User.objects.filter(firebase_uid=firebase_uid).exists():
                    raise
        except FirebaseEmailExists:
            raise duplicate
        except FirebaseAuthUnavailable:
            raise FirebaseLoginUnavailable()

        try:
            with transaction.atomic():
                if verified:
                    email_codes.consume_registration_proof(proof, validated_data['email'])
                return User.objects.create_user(
                    password=None,  # Firebase holds the password.
                    firebase_uid=firebase_uid,
                    is_verified=verified,
                    **validated_data,
                )
        except IntegrityError:
            # The same email registered a moment ago by a parallel request.
            delete_firebase_user(firebase_uid)
            raise duplicate
        except Exception:
            delete_firebase_user(firebase_uid)
            raise


EMAIL_ALREADY_REGISTERED_MESSAGE = 'This email is already registered. Please log in or use a different email.'


def refuse_registered_email(email):
    """
    Sign-up refusal for an email that has an account, verified or not: its
    owner logs in (or resets the password through the inbox). Nothing is
    deleted or handed over. Disabled accounts answer like active ones.
    """
    if User.objects.filter(email__iexact=email).exists():
        raise EmailAlreadyRegistered()


class EmailNotVerified(APIException):
    """
    403 with a code the app can act on. Raised by /api/auth/firebase/ only
    when a Firebase account must prove it owns an email before it is linked
    to (or creates) a BagsakAni account -- never for a normal login.
    ``verification_method`` tells the app how to prove the email
    (``firebase_link``: the app sends Firebase's verification email).
    ``verification_sent`` tells the app whether a code was just emailed.
    """
    status_code = 403
    FIREBASE_LINK = 'firebase_link'

    def __init__(self, verification_sent=None, verification_method=None):
        detail = {
            'detail': 'Please verify your email address, then log in again.',
            'error_code': 'EMAIL_NOT_VERIFIED',
        }
        if verification_method:
            detail['verification_method'] = verification_method
        super().__init__(detail)
        if verification_sent is not None:
            # After super(), which would turn the boolean into a string.
            self.detail['verification_sent'] = verification_sent


class EmailAlreadyRegistered(APIException):
    """409 at sign-up: the app offers Login / Forgot password instead."""
    status_code = 409

    def __init__(self):
        super().__init__({
            'detail': EMAIL_ALREADY_REGISTERED_MESSAGE,
            'error_code': 'EMAIL_ALREADY_REGISTERED',
        })


class FirebaseAccountConflict(APIException):
    """409: the account is linked to a different Firebase account."""
    status_code = 409

    def __init__(self):
        super().__init__({
            'detail': 'This account is linked to a different sign-in. Please contact support.',
            'error_code': 'FIREBASE_ACCOUNT_CONFLICT',
        })


class FirebaseLoginUnavailable(APIException):
    """503: the server cannot verify Firebase tokens right now."""
    status_code = 503

    def __init__(self):
        super().__init__({
            'detail': 'Sign-in is temporarily unavailable. Please try again shortly.',
            'error_code': 'FIREBASE_AUTH_UNAVAILABLE',
        })


class PhoneVerificationError(APIException):
    """A Firebase phone verification Django cannot accept; ``error_code`` for the app."""
    status_code = 400

    def __init__(self, error_code, detail, status_code=None):
        if status_code is not None:
            self.status_code = status_code
        super().__init__({'detail': detail, 'error_code': error_code})


class FirebasePhoneVerifySerializer(serializers.Serializer):
    """
    Records the phone number Firebase Phone Authentication verified for the
    signed-in user.

    The app links the phone credential to the user's own Firebase account and
    sends a fresh ID token. Everything saved comes from that token, checked
    with the Firebase Admin SDK: the UID must be the one already linked to
    this Django user, and the number is the token's ``phone_number`` claim,
    which Firebase sets only after the SMS code was confirmed. A phone
    number, UID or "verified" flag sent by the app is ignored.

    Invalid tokens answer 400, not 401: a 401 would make the app treat its
    own BagsakAni session as expired.
    """
    id_token = serializers.CharField(write_only=True, trim_whitespace=True)

    def validate(self, attrs):
        from .firebase_auth import FirebaseAuthUnavailable, InvalidFirebaseToken, verify_firebase_id_token

        user = self.context['request'].user
        try:
            claims = verify_firebase_id_token(attrs['id_token'])
        except InvalidFirebaseToken:
            raise PhoneVerificationError(
                'INVALID_FIREBASE_TOKEN', 'We could not confirm your phone number. Please request a new code.',
            )
        except FirebaseAuthUnavailable:
            raise PhoneVerificationError(
                'FIREBASE_AUTH_UNAVAILABLE',
                'Phone verification is temporarily unavailable. Please try again shortly.',
                status_code=503,
            )

        firebase_uid = claims.get('uid') or claims.get('sub')
        if not user.firebase_uid:
            raise PhoneVerificationError(
                'FIREBASE_NOT_LINKED',
                'Please log out and log in again, then verify your phone number.',
                status_code=409,
            )
        if firebase_uid != user.firebase_uid:
            raise PhoneVerificationError(
                'FIREBASE_ACCOUNT_MISMATCH',
                'This phone verification belongs to a different sign-in. Please log out and log in again.',
                status_code=409,
            )

        phone_claim = claims.get('phone_number')
        if not phone_claim:
            raise PhoneVerificationError(
                'PHONE_NOT_VERIFIED', 'Your phone number is not verified yet. Please enter the code we sent.',
            )
        phone = normalize_ph_mobile(phone_claim)
        if phone is None:
            raise PhoneVerificationError(
                'INVALID_PHONE_NUMBER', 'Please enter a valid Philippine mobile number.',
            )
        attrs['phone'] = phone
        return attrs

    def save(self, **kwargs):
        from django.utils import timezone

        user = self.context['request'].user
        user.phone = self.validated_data['phone']
        user.phone_verified = True
        user.phone_verified_at = timezone.now()
        user.save(update_fields=['phone', 'phone_verified', 'phone_verified_at', 'updated_at'])
        return user


class FollowAccountSerializer(serializers.Serializer):
    """
    One row of a followers / following list. Public, so deliberately narrow
    (the same projection reviews use): display name, avatar and the shop link,
    never email, phone, role details or anything else on the account.

    Expects the queryset from accounts.follows (seller_profile selected, the
    viewer's own follow state annotated as ``viewer_follows``).
    """
    id = serializers.IntegerField(read_only=True)
    name = serializers.SerializerMethodField()
    profile_image = serializers.SerializerMethodField()
    seller_id = serializers.SerializerMethodField()
    is_verified_seller = serializers.SerializerMethodField()
    is_following = serializers.SerializerMethodField()
    is_self = serializers.SerializerMethodField()

    def _shop(self, obj):
        from .follows import approved_shop
        return approved_shop(obj)

    def get_name(self, obj):
        from .follows import display_name
        return display_name(obj)

    def get_profile_image(self, obj):
        # A shop is recognised by its shop photo; anyone else by their own.
        shop = self._shop(obj)
        image = shop.shop_image if shop is not None and shop.shop_image else obj.profile_image
        if not image:
            return None
        request = self.context.get('request')
        url = image.url
        return request.build_absolute_uri(url) if request and url.startswith('/') else url

    def get_seller_id(self, obj):
        shop = self._shop(obj)
        return shop.pk if shop is not None else None

    def get_is_verified_seller(self, obj):
        # Same rule as the shop page's Verified badge (StoreTrustMixin).
        return self._shop(obj) is not None and obj.is_active

    def get_is_following(self, obj):
        return bool(getattr(obj, 'viewer_follows', False))

    def get_is_self(self, obj):
        request = self.context.get('request')
        user = getattr(request, 'user', None)
        return bool(user and user.is_authenticated and user.pk == obj.pk)
