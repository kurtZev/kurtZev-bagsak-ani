from django.contrib import admin

from .models import (
    MAOStaff, Municipality, ProducerSettings, ProducerVerification, ProducerVerificationEvent,
    RegistryEntry, RegistryImport,
)


@admin.register(Municipality)
class MunicipalityAdmin(admin.ModelAdmin):
    list_display = ('name', 'province', 'kind', 'is_active')
    list_filter = ('province', 'kind', 'is_active')
    search_fields = ('name',)


@admin.register(MAOStaff)
class MAOStaffAdmin(admin.ModelAdmin):
    list_display = ('user', 'municipality', 'role', 'is_active', 'created_at')
    list_filter = ('is_active', 'role', 'municipality__province')
    raw_id_fields = ('user', 'invited_by')


class EventInline(admin.TabularInline):
    model = ProducerVerificationEvent
    extra = 0
    can_delete = False
    readonly_fields = ('created_at', 'actor', 'actor_role', 'action', 'from_status', 'to_status', 'note')

    def has_add_permission(self, request, obj=None):
        return False


@admin.register(ProducerVerification)
class ProducerVerificationAdmin(admin.ModelAdmin):
    """Read-only here: decisions go through /ops/producers/ so the history and seller status stay in step."""
    list_display = ('full_name', 'municipality', 'id_type', 'status', 'route', 'registry_match', 'submitted_at')
    list_filter = ('status', 'route', 'id_type', 'registry_match', 'municipality__province')
    search_fields = ('full_name', 'user__email', 'reference_last4')
    inlines = [EventInline]

    def has_change_permission(self, request, obj=None):
        return False

    def has_add_permission(self, request):
        return False


@admin.register(RegistryImport)
class RegistryImportAdmin(admin.ModelAdmin):
    list_display = ('created_at', 'municipality', 'registry_type', 'source', 'rows_total', 'rows_created', 'rows_updated')
    readonly_fields = [f.name for f in RegistryImport._meta.fields]


@admin.register(RegistryEntry)
class RegistryEntryAdmin(admin.ModelAdmin):
    list_display = ('full_name', 'registry_type', 'reference_number', 'barangay', 'municipality')
    list_filter = ('registry_type', 'municipality__province')
    search_fields = ('full_name', 'reference_number')


admin.site.register(ProducerSettings)
