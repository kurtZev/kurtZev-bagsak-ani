from django.db import models
from django.db.models.functions import Lower
from django.contrib.auth.models import (
    AbstractBaseUser,
    PermissionsMixin,
    BaseUserManager,
)


class UserManager(BaseUserManager):
    """
    Custom user model manager where email is the unique identifier
    for authentication instead of usernames.
    """

    def create_user(self, email, name, password=None, role=None, **extra_fields):
        if not email:
            raise ValueError('The Email field must be set.')
        if not name:
            raise ValueError('The Name field must be set.')

        email = self.normalize_email(email).strip().lower()
        if role is None:
            role = User.Role.BUYER

        extra_fields.setdefault('is_active', True)

        user = self.model(
            email=email,
            name=name.strip(),
            role=role,
            **extra_fields
        )
        if password:
            user.set_password(password)
        else:
            user.set_unusable_password()

        user.save(using=self._db)
        return user

    def create_superuser(self, email, name, password=None, **extra_fields):
        extra_fields.setdefault('is_staff', True)
        extra_fields.setdefault('is_superuser', True)
        extra_fields.setdefault('is_active', True)
        extra_fields.setdefault('is_verified', True)
        extra_fields.setdefault('role', User.Role.ADMIN)

        if extra_fields.get('is_staff') is not True:
            raise ValueError('Superuser must have is_staff=True.')
        if extra_fields.get('is_superuser') is not True:
            raise ValueError('Superuser must have is_superuser=True.')

        return self.create_user(email, name, password, **extra_fields)


class User(AbstractBaseUser, PermissionsMixin):
    """
    Custom User model supporting BUYER, SELLER, and ADMIN roles.
    Uses email as the unique authentication identifier.
    """

    class Role(models.TextChoices):
        BUYER = 'BUYER', 'Buyer'
        SELLER = 'SELLER', 'Seller'
        ADMIN = 'ADMIN', 'Admin'

    name = models.CharField(max_length=255)
    email = models.EmailField(unique=True, db_index=True)
    phone = models.CharField(max_length=20, blank=True, null=True)
    # True once the number is confirmed: by staff in the admin or by the
    # agriculture office on a producer case (they call the person; no paid
    # SMS), or -- older accounts -- Firebase Phone Authentication. Never set
    # from app data. Changing ``phone`` to another number clears it (save()).
    phone_verified = models.BooleanField(default=False)
    phone_verified_at = models.DateTimeField(null=True, blank=True)
    profile_image = models.ImageField(upload_to='profiles/', blank=True, null=True)
    # Given at sign-up, which requires 18+ (accounts.age). NULL for accounts
    # created before the rule.
    birth_date = models.DateField(null=True, blank=True)
    role = models.CharField(
        max_length=20,
        choices=Role.choices,
        default=Role.BUYER
    )
    is_active = models.BooleanField(default=True)
    is_verified = models.BooleanField(default=False)
    is_staff = models.BooleanField(default=False)
    # The Firebase Authentication account that signs in as this user. Set
    # only by the /api/auth/firebase/ exchange after ownership is proven, and
    # never moved to another user. NULL until the account is linked.
    firebase_uid = models.CharField(
        max_length=128,
        unique=True,
        null=True,
        blank=True,
        db_index=True,
    )
    # The Supabase Auth user (its ``sub``) that signs in as this user, through
    # /api/auth/supabase/. Set only after Supabase proved the email (or on the
    # account's creation there), never moved to another user. NULL until linked.
    supabase_uid = models.CharField(
        max_length=64,
        unique=True,
        null=True,
        blank=True,
        db_index=True,
    )
    # Sessions (JWTs) issued before this moment are refused, e.g. after a
    # password reset. NULL: nothing revoked. See config.authentication.
    sessions_revoked_at = models.DateTimeField(null=True, blank=True)
    # Set when the user deleted the account (accounts.deletion): the row is
    # kept for orders, reviews and payments, emptied of personal data.
    deleted_at = models.DateTimeField(null=True, blank=True)
    # "How it works" guides (accounts.guides): {"done": {id: date}, "later": {role: date}}.
    guides = models.JSONField(default=dict, blank=True, db_default=models.Value({}, output_field=models.JSONField()))
    # The password is a temporary one the owner set (bootstrap_site): until
    # the user chooses their own, the admin only opens "Change password" and
    # the API answers 403 password_change_required (accounts.password_change).
    # Cleared when the user changes or resets the password.
    must_change_password = models.BooleanField(
        default=False, db_default=False,
        help_text='Set when the owner gave this account a temporary password; '
                  'cleared once the person chooses their own.',
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    objects = UserManager()

    USERNAME_FIELD = 'email'
    REQUIRED_FIELDS = ['name']

    class Meta:
        verbose_name = 'User'
        verbose_name_plural = 'Users'
        ordering = ['-created_at']
        constraints = [
            # `unique=True` alone is case-sensitive in PostgreSQL, so
            # Ana@x.com and ana@x.com could otherwise be two accounts.
            models.UniqueConstraint(Lower('email'), name='accounts_user_email_ci_unique'),
        ]

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        # The address whose ownership is_verified refers to.
        # __dict__, not self.email: a deferred field would cost a query here.
        self._loaded_email = self.__dict__.get('email') if self.pk else None
        # The number and verification time phone_verified refers to.
        self._loaded_phone = self.__dict__.get('phone') if self.pk else None
        self._loaded_phone_verified_at = self.__dict__.get('phone_verified_at') if self.pk else None

    def save(self, *args, **kwargs):
        if self.email:
            self.email = self.email.strip().lower()
        # A verified address cannot be swapped for an unproven one: changing
        # the email (only possible from the admin) requires verifying again.
        if self._loaded_email is not None and self.email != self._loaded_email and self.is_verified:
            self.is_verified = False
            update_fields = kwargs.get('update_fields')
            if update_fields is not None and 'email' in update_fields:
                kwargs['update_fields'] = set(update_fields) | {'is_verified'}
        # Same for the phone: another number (not just another spelling of
        # it) must be verified again -- unless this save is the verification.
        if self.phone_verified and self.pk and self._phone_changed() \
                and self.phone_verified_at == self._loaded_phone_verified_at:
            self.phone_verified = False
            self.phone_verified_at = None
            update_fields = kwargs.get('update_fields')
            if update_fields is not None and 'phone' in update_fields:
                kwargs['update_fields'] = set(update_fields) | {'phone_verified', 'phone_verified_at'}
        super().save(*args, **kwargs)
        self._loaded_email = self.email
        self._loaded_phone = self.phone
        self._loaded_phone_verified_at = self.phone_verified_at

    def _phone_changed(self):
        from .phone_numbers import normalize_ph_mobile

        old, new = self._loaded_phone or '', self.phone or ''
        if old == new:
            return False
        return normalize_ph_mobile(old) is None or normalize_ph_mobile(old) != normalize_ph_mobile(new)

    def __str__(self):
        return f"{self.email} ({self.role})"

    # Account states, derived from is_active / is_verified (no extra column).
    ACTIVE = 'ACTIVE'
    PENDING_VERIFICATION = 'PENDING_VERIFICATION'
    DISABLED = 'DISABLED'

    @property
    def account_status(self):
        """
        ACTIVE: email verified. PENDING_VERIFICATION: created but the
        sign-up verification link was not opened yet; the account still logs
        in normally with its password. DISABLED: switched off by an admin.
        Pending accounts are never deleted or handed over automatically; no
        expiration policy exists yet.
        """
        if not self.is_active:
            return self.DISABLED
        return self.ACTIVE if self.is_verified else self.PENDING_VERIFICATION

    @property
    def is_buyer(self):
        """All authenticated users retain buyer capabilities."""
        return True

    @property
    def has_seller_profile(self):
        return hasattr(self, 'seller_profile')

    @property
    def is_seller(self):
        """Account has seller capabilities if it has an approved SellerProfile."""
        return hasattr(self, 'seller_profile') and self.seller_profile.is_approved

    @property
    def seller_status(self):
        if hasattr(self, 'seller_profile'):
            return self.seller_profile.status
        return 'NONE'

    @property
    def is_admin_user(self):
        return self.role == self.Role.ADMIN or self.is_staff or self.is_superuser


class EmailVerificationCode(models.Model):
    """
    The current one-time code proving someone can read an inbox -- one row
    per address and purpose, replaced whenever a new code is sent.

    Only a keyed hash of the code is stored (see accounts.email_codes); the
    code itself exists only in the email.
    """

    class Purpose(models.TextChoices):
        # Before an account exists: sign-up.
        REGISTER = 'REGISTER', 'Registration'
        # An existing account whose email is not verified yet.
        LOGIN = 'LOGIN', 'Existing account'
        # Forgot password: proves the inbox of an existing account.
        PASSWORD_RESET = 'PASSWORD_RESET', 'Password reset'

    email = models.EmailField(db_index=True)
    purpose = models.CharField(max_length=16, choices=Purpose.choices)
    code_hash = models.CharField(max_length=128, blank=True)
    attempts = models.PositiveSmallIntegerField(default=0)
    issued_at = models.DateTimeField()
    expires_at = models.DateTimeField()
    # Set once the code was entered correctly; the code is then spent.
    verified_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        verbose_name = 'Email verification code'
        verbose_name_plural = 'Email verification codes'
        constraints = [
            models.UniqueConstraint(fields=['email', 'purpose'], name='accounts_email_code_unique_purpose'),
        ]

    def __str__(self):
        return f"{self.email} ({self.purpose})"


class AppliedSecret(models.Model):
    """
    Which value of a start-up secret was last applied, so each new value is
    applied once and a restart with the same value changes nothing (e.g.
    BAGSAKANI_SUPERADMIN_PASSWORD in bootstrap_site: a password the owner
    chose later is never overwritten by the old secret).

    Only a salted one-way hash (Django's make_password) is kept, never the
    value itself.
    """
    name = models.CharField(max_length=100, unique=True)
    fingerprint = models.CharField(max_length=255)
    applied_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = 'Applied start-up secret'
        verbose_name_plural = 'Applied start-up secrets'

    def __str__(self):
        return self.name


class BuyerLocation(models.Model):
    """
    Stores buyer real-time GPS location when permission is granted.
    Used internally by the recommendation & notification system.
    NEVER exposed to sellers.
    """
    user = models.OneToOneField(
        User,
        on_delete=models.CASCADE,
        related_name='recent_location',
        db_index=True
    )
    latitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        help_text='Buyer latest latitude'
    )
    longitude = models.DecimalField(
        max_digits=10,
        decimal_places=6,
        help_text='Buyer latest longitude'
    )
    accuracy = models.FloatField(
        null=True,
        blank=True,
        help_text='GPS accuracy in meters'
    )
    municipality = models.CharField(
        max_length=100,
        blank=True,
        default='',
        db_index=True,
        help_text='Resolved or selected 4th District municipality'
    )
    is_within_service_area = models.BooleanField(
        default=True,
        db_index=True,
        help_text='Whether buyer coordinates or address fall within 4th District of Iloilo'
    )
    updated_at = models.DateTimeField(
        auto_now=True,
        db_index=True
    )

    class Meta:
        verbose_name = 'Buyer Location'
        verbose_name_plural = 'Buyer Locations'

    def __str__(self):
        return f"{self.user.email} Location ({self.updated_at})"


class Follow(models.Model):
    """
    One BagsakAni account following another: ``follower`` -> ``following``.

    Following a shop is following the account that owns it (SellerProfile is
    one-to-one with User), so buyers and sellers share this one relationship.
    The rows *are* the counts: followers and following figures are always
    counted from here, never stored, so they cannot drift. The constraints
    make a duplicate follow or a self-follow impossible in the database too.
    """

    follower = models.ForeignKey(
        User,
        on_delete=models.CASCADE,
        related_name='following_links',
    )
    following = models.ForeignKey(
        User,
        on_delete=models.CASCADE,
        related_name='follower_links',
    )
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        verbose_name = 'Follow'
        verbose_name_plural = 'Follows'
        ordering = ['-created_at', '-id']
        constraints = [
            models.UniqueConstraint(fields=['follower', 'following'], name='accounts_follow_unique_pair'),
            models.CheckConstraint(
                condition=~models.Q(follower=models.F('following')),
                name='accounts_follow_not_self',
            ),
        ]
        indexes = [
            # The two list screens: newest first within one account.
            models.Index(fields=['following', '-created_at'], name='accounts_follow_followers_idx'),
            models.Index(fields=['follower', '-created_at'], name='accounts_follow_following_idx'),
        ]

    def __str__(self):
        return f"{self.follower_id} follows {self.following_id}"
