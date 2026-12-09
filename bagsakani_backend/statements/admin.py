"""
Financial Records in the BagsakAni admin.

* Seller statements: search, filter by week / status / unpaid, PDF per
  statement, CSV exports, mark paid / revert (each audited).
* Weekly summary: the platform's totals for any week, plus the form that
  generates missing statements or retries a failed run.
* Adjustments, audit log, generation runs and financial settings.

Statement figures are read-only everywhere: only the services module
writes them, and finalized statements refuse changes at the model level.
"""
from datetime import timedelta

from django import forms
from django.contrib import admin, messages

from accounts.roles import MoneyAdminMixin
from django.core.exceptions import PermissionDenied
from django.http import HttpResponse
from django.shortcuts import get_object_or_404, redirect
from django.template.response import TemplateResponse
from django.urls import path, reverse
from django.utils import timezone
from django.utils.html import format_html

from admin_ui.display import ACCEPT, REJECT, SECONDARY, action_buttons, status_badge

from . import exports, services
from .models import (
    FinancialAdjustment,
    FinancialAuditLog,
    FinancialSettings,
    SalesRecord,
    SellerStatement,
    SellerStatementItem,
    StatementGenerationRun,
)
from .pdf import statement_pdf

_TONE = {'FINALIZED': 'PENDING', 'PAID': 'COMPLETED', 'PENDING': 'NOT_STARTED'}


class _ReadOnlyAdmin(admin.ModelAdmin):
    def get_readonly_fields(self, request, obj=None):
        return [f.name for f in self.model._meta.fields]

    def has_add_permission(self, request):
        return False

    def has_delete_permission(self, request, obj=None):
        return False


class StatementItemInline(admin.TabularInline):
    model = SellerStatementItem
    extra = 0
    can_delete = False
    fields = ('item_type', 'transaction_at', 'order_number', 'description', 'quantity', 'unit', 'unit_price',
              'order_status', 'is_late', 'gross_amount', 'fee_amount', 'net_amount')
    readonly_fields = fields

    def has_add_permission(self, request, obj=None):
        return False


class UnpaidFilter(admin.SimpleListFilter):
    title = 'payout'
    parameter_name = 'payout'

    def lookups(self, request, model_admin):
        return (('unpaid', 'Not yet paid'), ('paid', 'Paid'))

    def queryset(self, request, queryset):
        if self.value() == 'unpaid':
            return queryset.exclude(status=SellerStatement.Status.PAID)
        if self.value() == 'paid':
            return queryset.filter(status=SellerStatement.Status.PAID)
        return queryset


class WeekFilter(admin.SimpleListFilter):
    title = 'week'
    parameter_name = 'week'

    def lookups(self, request, model_admin):
        weeks = SellerStatement.objects.order_by('-period_start').values_list('period_start', flat=True).distinct()[:12]
        return [(str(w), f'{w:%b %d} – {w + timedelta(days=6):%b %d, %Y}') for w in weeks]

    def queryset(self, request, queryset):
        return queryset.filter(period_start=self.value()) if self.value() else queryset


@admin.register(SellerStatement)
class SellerStatementAdmin(MoneyAdminMixin, _ReadOnlyAdmin):
    list_display = ('statement_number', 'seller_name', 'seller_id', 'period', 'status_badge',
                    'completed_sales_count', 'gross_sales', 'platform_fees', 'refunds_adjustments',
                    'net_earnings', 'paid_at', 'row_actions')
    list_filter = (WeekFilter, 'status', UnpaidFilter, ('period_start', admin.DateFieldListFilter))
    search_fields = ('statement_number', 'seller_name', 'seller_owner_name')
    date_hierarchy = 'period_start'
    inlines = [StatementItemInline]
    actions = ['export_statements_csv', 'export_transactions_csv']
    change_list_template = 'admin/statements/sellerstatement/change_list.html'
    list_per_page = 50

    def get_search_results(self, request, queryset, search_term):
        queryset, distinct = super().get_search_results(request, queryset, search_term)
        term = search_term.strip()
        if term.isdigit():
            queryset |= self.model.objects.filter(seller_id=int(term)) | self.model.objects.filter(
                seller_account_id=int(term))
        return queryset, distinct

    def changelist_view(self, request, extra_context=None):
        services.safe_catch_up()
        return super().changelist_view(request, extra_context)

    @admin.display(description='Period', ordering='period_start')
    def period(self, obj):
        return f'{obj.period_start:%b %d} – {obj.period_end:%b %d, %Y}'

    @admin.display(description='Status', ordering='status')
    def status_badge(self, obj):
        return status_badge(_TONE.get(obj.status, obj.status), obj.get_status_display())

    @admin.display(description='Actions')
    def row_actions(self, obj):
        pdf = (reverse('admin:statements_sellerstatement_pdf', args=[obj.pk]), 'PDF', SECONDARY)
        payout = reverse('admin:statements_sellerstatement_payout', args=[obj.pk])
        if obj.status == SellerStatement.Status.FINALIZED:
            return action_buttons(pdf, (payout, 'Mark paid', ACCEPT))
        if obj.status == SellerStatement.Status.PAID:
            return action_buttons(pdf, (payout, 'Revert', REJECT))
        return action_buttons(pdf)

    def get_urls(self):
        view = self.admin_site.admin_view
        return [
            path('weekly-summary/', view(self.weekly_summary_view), name='statements_sellerstatement_summary'),
            path('<int:pk>/pdf/', view(self.pdf_view), name='statements_sellerstatement_pdf'),
            path('<int:pk>/payout/', view(self.payout_view), name='statements_sellerstatement_payout'),
        ] + super().get_urls()

    # ── Views ─────────────────────────────────────────────────────────────

    def pdf_view(self, request, pk):
        if not self.has_view_permission(request):
            raise PermissionDenied
        statement = get_object_or_404(SellerStatement.objects.prefetch_related('items'), pk=pk)
        response = HttpResponse(statement_pdf(statement), content_type='application/pdf')
        response['Content-Disposition'] = f'inline; filename="{statement.statement_number}.pdf"'
        return response

    def payout_view(self, request, pk):
        if not request.user.has_perm('statements.change_sellerstatement'):
            raise PermissionDenied
        statement = get_object_or_404(SellerStatement, pk=pk)
        if request.method == 'POST':
            try:
                if statement.status == SellerStatement.Status.PAID:
                    services.revert_payment(pk, request.user, reason=request.POST.get('reason', ''), request=request)
                    self.message_user(request, f'{statement.statement_number} is unpaid again.')
                else:
                    services.mark_paid(pk, request.user, reference=request.POST.get('reference', ''),
                                       note=request.POST.get('note', ''), request=request)
                    self.message_user(request, f'{statement.statement_number} marked as paid.')
                return redirect('admin:statements_sellerstatement_changelist')
            except services.StatementError as exc:
                self.message_user(request, str(exc), messages.ERROR)
        context = {
            **self.admin_site.each_context(request),
            'opts': self.model._meta,
            'title': f'Payout – {statement.statement_number}',
            'statement': statement,
        }
        return TemplateResponse(request, 'admin/statements/sellerstatement/payout.html', context)

    def weekly_summary_view(self, request):
        if not self.has_view_permission(request):
            raise PermissionDenied
        if request.method == 'POST':
            if not request.user.has_perm('statements.add_statementgenerationrun') and not request.user.is_superuser:
                raise PermissionDenied
            try:
                week = services.parse_week(request.POST.get('week'))
                if week is None:
                    raise services.StatementError('Choose a week.')
                seller = None
                if request.POST.get('seller_id', '').strip():
                    from sellers.models import SellerProfile
                    seller = SellerProfile.objects.filter(pk=request.POST['seller_id'].strip()).first()
                    if seller is None:
                        raise services.StatementError('No seller with that ID.')
                services._audit(FinancialAuditLog.Action.GENERATION_REQUESTED, request.user, request=request,
                                seller_id=seller.pk if seller else None, details={'period_start': str(week)})
                run = services.generate_for_week(week, trigger=StatementGenerationRun.Trigger.MANUAL,
                                                 user=request.user, seller=seller)
                level = messages.SUCCESS if run.status == run.Status.SUCCESS else messages.WARNING
                self.message_user(request, f'Week of {week}: {run.created_count} created, {run.skipped_count} '
                                           f'already existed or had nothing to report, {run.failed_count} failed.', level)
                return redirect(f"{reverse('admin:statements_sellerstatement_summary')}?week={week}")
            except services.StatementError as exc:
                self.message_user(request, str(exc), messages.ERROR)

        services.safe_catch_up()
        try:
            week = services.parse_week(request.GET.get('week')) or services.last_completed_week_start()
        except services.StatementError:
            week = services.last_completed_week_start()
        monday, sunday, _s, _e = services.week_bounds(week)
        rows = SellerStatement.objects.filter(period_start=monday)
        changelist = reverse('admin:statements_sellerstatement_changelist')
        context = {
            **self.admin_site.each_context(request),
            'opts': self.model._meta,
            'title': 'Weekly financial summary',
            'monday': monday,
            'sunday': sunday,
            'previous_week': monday - timedelta(days=7),
            'next_week': monday + timedelta(days=7) if monday < services.last_completed_week_start() else None,
            'summary': services.platform_summary(rows),
            'statements_url': f'{changelist}?week={monday}',
            'unpaid_url': f'{changelist}?week={monday}&payout=unpaid',
            'runs': StatementGenerationRun.objects.all()[:10],
            'current_week': services.week_start_for(timezone.now()),
        }
        return TemplateResponse(request, 'admin/statements/sellerstatement/weekly_summary.html', context)

    # ── Exports ───────────────────────────────────────────────────────────

    def _csv(self, request, queryset, detailed):
        queryset = queryset.prefetch_related('items')
        body = exports.transactions_csv(queryset) if detailed else exports.statements_csv(queryset)
        services._audit(FinancialAuditLog.Action.EXPORTED, request.user, request=request, details={
            'kind': 'transactions' if detailed else 'statements', 'statements': queryset.count(), 'source': 'admin',
        })
        response = HttpResponse(body, content_type='text/csv; charset=utf-8')
        name = 'transactions' if detailed else 'statements'
        response['Content-Disposition'] = f'attachment; filename="bagsakani-{name}-{timezone.localtime():%Y%m%d-%H%M}.csv"'
        return response

    @admin.action(description='Export selected statements to CSV (Excel)')
    def export_statements_csv(self, request, queryset):
        return self._csv(request, queryset, detailed=False)

    @admin.action(description='Export transactions of selected statements to CSV (Excel)')
    def export_transactions_csv(self, request, queryset):
        return self._csv(request, queryset, detailed=True)


class FinancialAdjustmentForm(forms.ModelForm):
    class Meta:
        model = FinancialAdjustment
        fields = ('seller', 'kind', 'order_item', 'gross_amount', 'reason')
        labels = {'gross_amount': 'Amount (PHP)'}
        help_texts = {
            'gross_amount': 'Refunds are always recorded as a deduction. For a correction, enter a negative '
                            'amount to deduct or a positive amount to add.',
            'order_item': 'Optional. The order line this is about.',
        }

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.fields['kind'].choices = [
            (k.value, k.label) for k in (FinancialAdjustment.Kind.REFUND, FinancialAdjustment.Kind.DISPUTE,
                                         FinancialAdjustment.Kind.CORRECTION)
        ]

    def clean(self):
        data = super().clean()
        if self.errors:
            return data
        try:
            services.prepare_adjustment(
                seller=data['seller'], kind=data['kind'], gross_amount=data.get('gross_amount'),
                reason=data.get('reason'), order_item=data.get('order_item'),
            )
        except services.StatementError as exc:
            raise forms.ValidationError(str(exc))
        return data


@admin.register(FinancialAdjustment)
class FinancialAdjustmentAdmin(MoneyAdminMixin, admin.ModelAdmin):
    """Record refunds, disputes and corrections; they go into the seller's next statement."""
    form = FinancialAdjustmentForm
    list_display = ('effective_at', 'seller', 'kind', 'order_number', 'gross_amount', 'fee_amount',
                    'applied_statement', 'created_by')
    list_filter = ('kind', ('applied_statement', admin.EmptyFieldListFilter))
    search_fields = ('seller__shop_name', 'order_number', 'reason')
    raw_id_fields = ('seller', 'order_item')

    def get_readonly_fields(self, request, obj=None):
        return [f.name for f in self.model._meta.fields] if obj is not None else ()

    def get_fields(self, request, obj=None):
        if obj is not None:
            return [f.name for f in self.model._meta.fields]
        return ('seller', 'kind', 'order_item', 'gross_amount', 'reason')

    def has_change_permission(self, request, obj=None):
        return False if obj is not None else super().has_change_permission(request, obj)

    def has_delete_permission(self, request, obj=None):
        return False

    def save_model(self, request, obj, form, change):
        created = services.create_adjustment(
            seller=obj.seller, kind=obj.kind, gross_amount=obj.gross_amount, reason=obj.reason,
            user=request.user, order_item=obj.order_item, request=request,
        )
        obj.pk = created.pk
        obj._state.adding = False


@admin.register(FinancialAuditLog)
class FinancialAuditLogAdmin(MoneyAdminMixin, _ReadOnlyAdmin):
    list_display = ('created_at', 'action', 'actor_email', 'seller', 'statement', 'ip_address')
    list_filter = ('action',)
    search_fields = ('actor_email', 'statement__statement_number', 'seller__shop_name')
    date_hierarchy = 'created_at'

    def has_change_permission(self, request, obj=None):
        return False


@admin.register(StatementGenerationRun)
class StatementGenerationRunAdmin(MoneyAdminMixin, _ReadOnlyAdmin):
    list_display = ('started_at', 'period_start', 'trigger', 'status', 'created_count', 'skipped_count',
                    'failed_count', 'triggered_by')
    list_filter = ('status', 'trigger')

    def has_change_permission(self, request, obj=None):
        return False


@admin.register(FinancialSettings)
class FinancialSettingsAdmin(MoneyAdminMixin, admin.ModelAdmin):
    list_display = ('__str__', 'auto_generate', 'updated_at', 'updated_by')
    readonly_fields = ('updated_at', 'updated_by')
    # commission_rate_percent is retired: the fee comes from each order line.
    fields = ('auto_generate', 'payout_note', 'updated_by', 'updated_at')

    def has_add_permission(self, request):
        return not FinancialSettings.objects.exists()

    def has_delete_permission(self, request, obj=None):
        return False

    def save_model(self, request, obj, form, change):
        before = {}
        if change:
            previous = FinancialSettings.objects.filter(pk=obj.pk).first()
            if previous:
                before = {f: str(getattr(previous, f)) for f in form.changed_data}
        obj.updated_by = request.user
        super().save_model(request, obj, form, change)
        services._audit(FinancialAuditLog.Action.SETTINGS_CHANGED, request.user, request=request, details={
            'changed': {f: {'from': before.get(f), 'to': str(getattr(obj, f))} for f in form.changed_data},
        })


@admin.register(SalesRecord)
class SalesRecordAdmin(MoneyAdminMixin, admin.ModelAdmin):
    """Read-only: a Sales record is kept exactly as issued so its check code stays true."""
    list_display = ('code', 'farm_name', 'period_kind', 'period_start', 'orders_count', 'total_sales', 'created_at')
    list_filter = ('period_kind',)
    search_fields = ('code', 'farm_name', 'owner_name')
    readonly_fields = [f.name for f in SalesRecord._meta.fields]

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False

    def has_delete_permission(self, request, obj=None):
        return False
