from django.db import models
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
    profile_image = models.ImageField(upload_to='profiles/', blank=True, null=True)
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
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    objects = UserManager()

    USERNAME_FIELD = 'email'
    REQUIRED_FIELDS = ['name']

    class Meta:
        verbose_name = 'User'
        verbose_name_plural = 'Users'
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.email} ({self.role})"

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
