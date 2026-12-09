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
        # Staff tick "phone verified" after calling or meeting the person
        # (there is no paid SMS check). The time is filled in on save.
        (_('Phone verification'), {'fields': ('phone_verified', 'phone_verified_at')}),
        (_('Sign-in links'), {'fields': ('supabase_uid', 'firebase_uid')}),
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
        'created_at', 'updated_at', 'last_login', 'phone_verified_at', 'firebase_uid', 'supabase_uid',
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

    # SmartPath support may help people (name, phone check, sign-in links) but
    # never changes who has which rights, and cannot open a super admin's account.
    _RIGHTS = ('is_active', 'is_staff', 'is_superuser', 'groups', 'user_permissions', 'role', 'password')

    def get_readonly_fields(self, request, obj=None):
        from .roles import is_support

        fields = tuple(super().get_readonly_fields(request, obj))
        if is_support(request.user):
            fields += tuple(f for f in self._RIGHTS if f not in fields)
        return fields

    def has_change_permission(self, request, obj=None):
        from .roles import is_support

        if obj is not None and obj.is_superuser and is_support(request.user):
            return False
        return super().has_change_permission(request, obj)

    def has_add_permission(self, request):
        from .roles import is_support

        return False if is_support(request.user) else super().has_add_permission(request)

    def save_model(self, request, obj, form, change):
        from django.utils import timezone

        if 'phone_verified' in form.changed_data:
            if obj.phone_verified and obj.phone:
                obj.phone_verified_at = timezone.now()
            else:
                obj.phone_verified = False
                obj.phone_verified_at = None
        super().save_model(request, obj, form, change)
