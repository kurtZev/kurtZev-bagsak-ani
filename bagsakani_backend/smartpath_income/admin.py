"""BagsakAni Admin: the SmartPath bill and the payments BagsakAni recorded."""
from django.contrib import admin, messages
from django.core.exceptions import PermissionDenied
from django.http import Http404
from django.template.response import TemplateResponse
from django.urls import path, reverse
from django.utils import timezone
from django.utils.html import format_html

from accounts.roles import MoneyAdminMixin, can_handle_money
from admin_ui.reports import csv_response

from . import bill, report
from .models import SmartPathPayment, SmartPathPaymentAccount


@admin.register(SmartPathPayment)
class SmartPathPaymentAdmin(MoneyAdminMixin, admin.ModelAdmin):
    list_display = ('month', 'amount', 'paid_on', 'reference', 'recorded_by', 'created_at', 'voided_at')
    list_filter = ('month',)
    search_fields = ('reference', 'note')
    fields = ('month', 'amount', 'paid_on', 'reference', 'note')
    actions = ['void_payment']
    change_list_template = 'admin/smartpath_income/smartpathpayment/change_list.html'

    # Recording "we paid SmartPath" is a money step: BagsakAni's own admins only.
    def has_add_permission(self, request, *args, **kwargs):
        return can_handle_money(request.user) and super().has_add_permission(request, *args, **kwargs)

    # A record is never typed over or deleted; a mistake is voided (it stays in the list).
    def has_change_permission(self, request, obj=None):
        if obj is not None:
            return False
        return can_handle_money(request.user) and super().has_change_permission(request, obj)

    def has_delete_permission(self, request, obj=None):
        return False

    def save_model(self, request, obj, form, change):
        if not change:
            obj.recorded_by = request.user
        super().save_model(request, obj, form, change)

    @admin.action(description='Void (typed by mistake): it stays in the list, no longer counted')
    def void_payment(self, request, queryset):
        if not can_handle_money(request.user):
            raise PermissionDenied
        n = queryset.filter(voided_at__isnull=True).update(voided_at=timezone.now(), voided_by=request.user)
        self.message_user(request, f'Voided {n} record(s). They stay in the list and are no longer counted.',
                          messages.SUCCESS)

    def get_actions(self, request):
        actions = super().get_actions(request)
        if not can_handle_money(request.user):
            actions.pop('void_payment', None)
        return actions

    def get_urls(self):
        own = [
            path('bill/', self.admin_site.admin_view(self.bill_view), name='smartpath_income_smartpathpayment_bill'),
            path('bill.csv', self.admin_site.admin_view(self.bill_csv), name='smartpath_income_smartpathpayment_bill_csv'),
            path('bill/<str:month>/', self.admin_site.admin_view(self.statement_view),
                 name='smartpath_income_smartpathpayment_statement'),
        ]
        return own + super().get_urls()

    def _bills(self):
        today = timezone.localdate()
        return [bill.bill_for(first) for first in bill.recent_months(today)]

    def bill_view(self, request):
        if not self.has_view_permission(request):
            raise PermissionDenied
        pct, minimum, start, pay_to = bill.terms()
        context = {
            **self.admin_site.each_context(request),
            'title': 'SmartPath bill',
            'bills': self._bills(),
            'share_percent': pct,
            'monthly_minimum': minimum,
            'share_from_label': bill.month_label(start),
            'pay_to_note': pay_to,
            'can_record': self.has_add_permission(request),
            'add_url': reverse('admin:smartpath_income_smartpathpayment_add'),
            'list_url': reverse('admin:smartpath_income_smartpathpayment_changelist'),
            'csv_url': reverse('admin:smartpath_income_smartpathpayment_bill_csv'),
            'is_superuser': request.user.is_superuser,
            'settings_url': reverse('admin:market_marketsettings_change', args=[1]),
        }
        return TemplateResponse(request, 'admin/smartpath_income/bill.html', context)

    def bill_csv(self, request):
        if not self.has_view_permission(request):
            raise PermissionDenied
        rows = [[b['month'], b['orders_completed'], b['goods_sold'],
                 (b['share_part'] if b['share_applies'] else 'not yet'),
                 ('yes' if b['minimum_applies'] else 'no'), b['share'],
                 b['seats'], b['seat_fees'], b['due'], b['paid'], b['balance']] for b in self._bills()]
        return csv_response('smartpath-bill.csv', [{
            'columns': ['Month', 'Completed orders', 'Goods sold', 'Percent of goods sold', 'Minimum applies',
                        'SmartPath share', 'Paid farmer seats',
                        'Farmer seat fees', 'Total due', 'Paid (recorded by BagsakAni)', 'Balance'],
            'rows': rows}])

    def statement_view(self, request, month):
        if not self.has_view_permission(request):
            raise PermissionDenied
        try:
            first = report.parse_month(month)
        except ValueError:
            raise Http404('Give the month as YYYY-MM.')
        return TemplateResponse(request, 'admin/smartpath_income/statement.html', {
            'b': bill.bill_for(first),
            'printed_at': timezone.localtime(),
            'back_url': reverse('admin:smartpath_income_smartpathpayment_bill'),
        })


@admin.register(SmartPathPaymentAccount)
class SmartPathPaymentAccountAdmin(admin.ModelAdmin):
    """
    Where farmers pay their SmartPath Delivery subscription: SmartPath's own
    account (owner 2026-12-10). One row; only a super admin fills or changes it.
    Everyone else with access only looks. Until it is set, the seat payment in
    the app says it is not available yet.
    """
    list_display = ('provider', 'account_name', 'account_number', 'has_qr', 'is_active', 'updated_at', 'updated_by')
    fields = ('provider', 'account_name', 'account_number', 'qr_code', 'qr_preview', 'instructions', 'is_active',
              'updated_by', 'updated_at')
    readonly_fields = ('qr_preview', 'updated_by', 'updated_at')

    @admin.display(boolean=True, description='QR code')
    def has_qr(self, obj):
        return bool(obj.qr_code)

    @admin.display(description='Current QR code')
    def qr_preview(self, obj):
        if not obj or not obj.qr_code:
            return 'No QR code uploaded'
        try:
            return format_html('<span class="ba-preview ba-preview-sm"><img src="{}" alt="QR code" /></span>',
                               obj.qr_code.url)
        except Exception:
            return 'QR code unavailable'

    def has_add_permission(self, request):
        return request.user.is_superuser and not SmartPathPaymentAccount.objects.exists()

    def has_change_permission(self, request, obj=None):
        return request.user.is_superuser

    def has_delete_permission(self, request, obj=None):
        return False

    def save_model(self, request, obj, form, change):
        obj.updated_by = request.user
        super().save_model(request, obj, form, change)
