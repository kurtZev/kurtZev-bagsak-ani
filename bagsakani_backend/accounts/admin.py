from django.contrib import admin

admin.site.site_header = "BagsakAni Admin"
admin.site.site_title = "BagsakAni Admin"
admin.site.index_title = "Dashboard"
from django.contrib.auth.admin import UserAdmin as BaseUserAdmin
from django.utils.translation import gettext_lazy as _

from .models import User


@admin.register(User)
class UserAdmin(BaseUserAdmin):
    """
    Admin configuration for custom User model.
    """
    list_display = (
        'email',
        'name',
        'phone',
        'phone_verified',
        'role',
        'is_verified',
        'is_active',
        'is_staff',
        'created_at',
    )
    list_filter = (
        'role',
        'is_verified',
        'phone_verified',
        'is_active',
        'is_staff',
        'is_superuser',
    )
    search_fields = ('email', 'name', 'phone')
    ordering = ('-created_at',)

    fieldsets = (
        (None, {'fields': ('email', 'password')}),
        (_('Personal info'), {'fields': ('name', 'phone', 'profile_image', 'role')}),
        # Read-only: set only when Firebase Phone Authentication verified the
        # number (/api/auth/firebase/phone/verify/).
        (_('Phone verification'), {'fields': ('phone_verified', 'phone_verified_at', 'firebase_uid')}),
        (
            _('Permissions'),
            {
                'fields': (
                    'is_active',
                    'is_verified',
                    'is_staff',
                    'is_superuser',
                    'groups',
                    'user_permissions',
                ),
            },
        ),
        (_('Important dates'), {'fields': ('last_login', 'created_at', 'updated_at')}),
    )

    readonly_fields = (
        'created_at', 'updated_at', 'last_login', 'phone_verified', 'phone_verified_at', 'firebase_uid',
    )

    add_fieldsets = (
        (
            None,
            {
                'classes': ('wide',),
                'fields': ('email', 'name', 'role', 'phone', 'password1', 'password2'),
            },
        ),
    )
