from django.conf import settings
from django.contrib import admin, messages

from accounts.roles import MoneyAdminMixin
from django.core.exceptions import PermissionDenied
from django.shortcuts import get_object_or_404, redirect
from django.template.response import TemplateResponse
from django.urls import path, reverse
from django.utils.html import format_html, format_html_join
from django.utils.translation import gettext_lazy as _

from admin_ui.display import ACCEPT, REJECT, action_buttons, model_status_badge

from .buyer_services import (
    BuyerSubscriptionError,
    approve_buyer_request,
    cancel_buyer_subscription,
    reject_buyer_request,
)
from . import plans
from .models import (
    AIScanUsage,
    BuyerPlan,
    BuyerSubscription,
    BuyerSubscriptionRequest,
    SellerSubscription,
    SubscriptionPaymentAccount,
    SubscriptionRequest,
    TrialRedemption,
)
from .services import (
    APPROVE_WITHOUT_RECEIPT_PERMISSION,
    SubscriptionRequestError,
    approve_subscription_request,
    approve_without_receipt,
    reject_subscription_request,
)


@admin.register(SellerSubscription)
class SellerSubscriptionAdmin(MoneyAdminMixin, admin.ModelAdmin):
    """
    The entitlement each user currently holds. Plan, term, trial and usage are
    read-only here: paid plans are granted only by approving a Subscription
    Request, so every activation has a reviewer and a timestamp. The one
    editable value is ``bonus_ai_scans`` (extra scans an admin grants).
    """
    list_display = (
        'get_user_email',
        'plan_name',
        'current_plan',
        'price',
        'status_badge',
        'start_date',
        'end_date',
        'trial_ends_at',
        'products_usage',
        'ai_scans_allowed',
        'ai_scans_used',
        'ai_scans_remaining',
        'bonus_ai_scans',
        'credits_usage',
        'locations_usage',
        'latest_payment',
    )
    list_filter = ('plan_id', 'status', 'start_date')
    search_fields = ('user__email', 'user__name', 'plan_name')
    ordering = ('-created_at',)

    fieldsets = (
        (_('User & Plan'), {
            'fields': ('user', 'plan_id', 'plan_name', 'current_plan', 'price', 'status')
        }),
        (_('Billing & Cycle Dates'), {
            'fields': ('start_date', 'end_date', 'usage_period_start')
        }),
        (_('14-day Trial'), {
            'fields': ('trial_started_at', 'trial_ends_at')
        }),
        (_('Usage (live, from the ledgers)'), {
            'fields': ('products_usage', 'ai_scan_usage', 'ai_scan_period', 'bonus_ai_scans',
                       'locations_usage', 'credits_usage', 'latest_payment')
        }),
        (_('Plan configuration (subscriptions/plans.py)'), {
            'classes': ('collapse',),
            'fields': ('plan_matrix',)
        }),
        (_('Timestamps'), {
            'fields': ('created_at', 'updated_at')
        }),
    )
    readonly_fields = (
        'user', 'plan_id', 'plan_name', 'current_plan', 'price', 'status', 'start_date', 'end_date',
        'usage_period_start', 'trial_started_at', 'trial_ends_at',
        'products_usage', 'ai_scan_usage', 'ai_scan_period', 'locations_usage', 'credits_usage',
        'latest_payment', 'plan_matrix', 'created_at', 'updated_at',
    )
    exclude = ('promotions_used', 'featured_products_used')

    # The AI freshness check is off (owner 2026-12-09: not accurate). While it
    # is off, Admin shows no AI-scan columns or fields either.
    _AI_FIELDS = ('ai_scans_allowed', 'ai_scans_used', 'ai_scans_remaining', 'bonus_ai_scans',
                  'ai_scan_usage', 'ai_scan_period')

    def get_list_display(self, request):
        shown = super().get_list_display(request)
        if settings.AI_FRESHNESS_ENABLED:
            return shown
        return tuple(f for f in shown if f not in self._AI_FIELDS)

    def get_fieldsets(self, request, obj=None):
        sets = super().get_fieldsets(request, obj)
        if settings.AI_FRESHNESS_ENABLED:
            return sets
        return [(name, {**opts, 'fields': tuple(f for f in opts['fields'] if f not in self._AI_FIELDS)})
                for name, opts in sets]

    def has_add_permission(self, request):
        return False

    @admin.display(description='User Email', ordering='user__email')
    def get_user_email(self, obj):
        return obj.user.email

    @admin.display(description='Applies now')
    def current_plan(self, obj):
        return obj.config['name']

    @admin.display(description='Status', ordering='status')
    def status_badge(self, obj):
        return model_status_badge(obj)

    def _summary(self, obj):
        from .entitlements import usage_summary

        # Cached on the row, not on this admin (which lives as long as the
        # process), so every page load shows live numbers.
        if not hasattr(obj, '_usage_summary'):
            obj._usage_summary = usage_summary(obj.user)
        return obj._usage_summary

    @admin.display(description='Products')
    def products_usage(self, obj):
        s = self._summary(obj)
        return f"{s['usage']['products']} / {s['limits']['max_products']}"

    @admin.display(description='AI scans')
    def ai_scan_usage(self, obj):
        s = self._summary(obj)
        u = s['usage']
        return (
            f"{u['ai_scans_used']} / {s['limits']['ai_scans']} used, {u['ai_scans_remaining']} remaining "
            f"(+{u['ai_scans_bonus']} bonus; {u['ai_scans_not_charged']} failed/unusable, not charged)"
        )

    @admin.display(description='AI scans allowed')
    def ai_scans_allowed(self, obj):
        s = self._summary(obj)
        return f"{s['limits']['ai_scans']} {s['limits']['ai_scan_period_label']}".strip()

    @admin.display(description='AI used')
    def ai_scans_used(self, obj):
        return self._summary(obj)['usage']['ai_scans_used']

    @admin.display(description='AI left')
    def ai_scans_remaining(self, obj):
        return self._summary(obj)['usage']['ai_scans_remaining']

    @admin.display(description='AI scan period')
    def ai_scan_period(self, obj):
        u = self._summary(obj)['usage']
        start, end = u['ai_scan_period_start'], u['ai_scan_period_end']
        if not start:
            return '-'
        return f"{start[:10]} to {end[:10] if end else '-'}"

    @admin.display(description='Latest payment')
    def latest_payment(self, obj):
        req = obj.user.subscription_requests.order_by('-submitted_at', '-id').first()
        if req is None:
            return '-'
        return (
            f"{req.get_plan_id_display()} PHP {req.price}, ref {req.payment_reference or '-'}, "
            f"{req.get_status_display()} / payment {req.get_payment_status_display()}"
        )

    @admin.display(description='All plans')
    def plan_matrix(self, obj):
        header = ('Plan', 'Price', 'Term (days)', 'Active products', 'AI scans', 'Promote', 'Feature', 'Locations')
        rows = [
            (
                cfg['name'], cfg['price'], cfg['duration_days'] or '-', cfg['max_products'],
                f"{cfg['ai_scan_limit']} {cfg.get('ai_scan_period_label', '')}".strip(),
                cfg['promo_limit'], cfg['featured_limit'], cfg['max_locations'],
            )
            for cfg in plans.PLANS.values()
        ]
        return format_html(
            '<table><thead><tr>{}</tr></thead><tbody>{}</tbody></table>',
            format_html_join('', '<th>{}</th>', ((h,) for h in header)),
            format_html_join('', '<tr>' + '<td>{}</td>' * len(header) + '</tr>', rows),
        )

    @admin.display(description='Locations')
    def locations_usage(self, obj):
        s = self._summary(obj)
        return f"{s['usage']['locations']} / {s['limits']['max_locations']}"

    @admin.display(description='Promotions / featured this cycle')
    def credits_usage(self, obj):
        s = self._summary(obj)
        return (
            f"{s['usage']['promotions_used']} / {s['limits']['promotions']} promoted, "
            f"{s['usage']['featured_used']} / {s['limits']['featured']} featured"
        )


@admin.register(TrialRedemption)
class TrialRedemptionAdmin(MoneyAdminMixin, admin.ModelAdmin):
    """Who has used their one trial. Read-only: deleting a row would re-open the trial."""
    list_display = ('email', 'user', 'started_at', 'ends_at')
    search_fields = ('email',)
    readonly_fields = ('email', 'user', 'started_at', 'ends_at', 'created_at')

    def has_add_permission(self, request):
        return False

    def has_delete_permission(self, request, obj=None):
        return False


@admin.register(AIScanUsage)
class AIScanUsageAdmin(MoneyAdminMixin, admin.ModelAdmin):
    """Every AI freshness analysis charged to a plan, with its result."""
    list_display = ('user', 'plan_id', 'kind', 'status_badge', 'freshness_status', 'freshness_score', 'product',
                    'created_at')
    list_filter = ('plan_id', 'kind', 'status', 'freshness_status')
    search_fields = ('user__email', 'product__name')
    readonly_fields = [f.name for f in AIScanUsage._meta.fields]

    @admin.display(description='Status', ordering='status')
    def status_badge(self, obj):
        return model_status_badge(obj)

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False


class _RequestReviewMixin:
    """
    Approve / reject pages and bulk actions for a subscription request admin.

    Subclasses set ``approve_request(obj, admin)``, ``reject_request(obj,
    admin, reason)`` and ``review_errors``; the service functions stay the
    only code that changes a request's status.
    """
    review_template = 'admin/subscriptions/subscriptionrequest/review.html'
    review_errors = ()
    # Whether rejecting needs a reason (shown to the user).
    rejection_reason_required = False
    actions = ['approve_selected_requests', 'reject_selected_requests']

    def approve_request(self, obj, admin_user):
        raise NotImplementedError

    def reject_request(self, obj, admin_user, reason):
        raise NotImplementedError

    @admin.display(description='Actions')
    def review_actions(self, obj):
        if obj.status != 'PENDING':
            return '-'
        return action_buttons(
            (reverse(self._review_url_name('approve'), args=[obj.pk]), 'Approve', ACCEPT),
            (reverse(self._review_url_name('reject'), args=[obj.pk]), 'Reject', REJECT),
        )

    @admin.display(description='Status', ordering='status')
    def status_badge(self, obj):
        return model_status_badge(obj)

    # ── Per-row review pages ────────────────────────────────────────────

    def get_urls(self):
        custom = [
            path(
                '<int:pk>/approve/',
                self.admin_site.admin_view(self.approve_view),
                name=self._review_url_name('approve', namespaced=False),
            ),
            path(
                '<int:pk>/reject/',
                self.admin_site.admin_view(self.reject_view),
                name=self._review_url_name('reject', namespaced=False),
            ),
        ]
        return custom + super().get_urls()

    def _review_url_name(self, action, namespaced=True):
        opts = self.model._meta
        name = f'{opts.app_label}_{opts.model_name}_{action}'
        return f'admin:{name}' if namespaced else name

    def approve_view(self, request, pk):
        return self._review_view(request, pk, mode='approve')

    def reject_view(self, request, pk):
        return self._review_view(request, pk, mode='reject')

    def _review_view(self, request, pk, mode):
        if not self.has_change_permission(request):
            raise PermissionDenied
        obj = get_object_or_404(self.model.objects.select_related('user'), pk=pk)

        if request.method == 'POST':
            field = 'override_reason' if mode == 'approve_no_receipt' else 'rejection_reason'
            self._apply(request, [obj], mode, request.POST.get(field, ''))
            return redirect(self._review_url_name('changelist'))

        return self._render_review(request, [obj], mode, form_action='')

    # ── Bulk actions (with the same confirmation page) ──────────────────

    @admin.action(description=_('Approve selected'), permissions=['change'])
    def approve_selected_requests(self, request, queryset):
        return self._bulk(request, queryset, 'approve', 'approve_selected_requests')

    @admin.action(description=_('Reject selected'), permissions=['change'])
    def reject_selected_requests(self, request, queryset):
        return self._bulk(request, queryset, 'reject', 'reject_selected_requests')

    def _bulk(self, request, queryset, mode, action_name):
        if request.POST.get('confirm') == 'yes':
            self._apply(request, list(queryset), mode, request.POST.get('rejection_reason', ''))
            return None  # back to the refreshed changelist
        return self._render_review(request, list(queryset), mode, action_name=action_name)

    def _render_review(self, request, objects, mode, form_action=None, action_name=None):
        plural = 's' if len(objects) > 1 else ''
        titles = {
            'approve': f'Approve subscription request{plural}',
            'approve_no_receipt': 'Approve without receipt',
            'reject': f'Reject subscription request{plural}',
        }
        context = {
            **self.admin_site.each_context(request),
            'title': titles[mode],
            'opts': self.model._meta,
            'mode': mode,
            'objects': objects,
            'pending': [o for o in objects if o.status == 'PENDING'],
            'action_name': action_name,
            'action_checkbox_name': admin.helpers.ACTION_CHECKBOX_NAME,
            'form_action': form_action,
            'reason_required': self.rejection_reason_required,
        }
        return TemplateResponse(request, self.review_template, context)

    def _apply(self, request, objects, mode, reason):
        done = 0
        for obj in objects:
            try:
                if mode == 'approve':
                    self.approve_request(obj, request.user)
                elif mode == 'approve_no_receipt':
                    self.approve_request_without_receipt(obj, request.user, reason)
                else:
                    self.reject_request(obj, request.user, reason)
                done += 1
            except self.review_errors as exc:
                # Say why, e.g. not pending any more or an amount mismatch.
                verb = 'reject' if mode == 'reject' else 'approve'
                self.message_user(
                    request, f'Unable to {verb} the request from {obj.user.email}: {exc}', messages.ERROR,
                )

        verb = 'rejected' if mode == 'reject' else 'approved'
        if done == 1:
            self.message_user(request, f'Subscription request {verb} successfully.', messages.SUCCESS)
        elif done:
            self.message_user(request, f'{done} subscription requests {verb} successfully.', messages.SUCCESS)

    # ── Receipt (private bucket, signed short-lived URLs) ───────────────

    def _receipt_url(self, obj):
        if not obj.receipt:
            return None
        try:
            return obj.receipt.url
        except Exception:
            return None

    @admin.display(description='Receipt')
    def receipt_thumbnail(self, obj):
        url = self._receipt_url(obj)
        if not url:
            return format_html('<span class="ba-muted">{}</span>', 'Not provided')
        return format_html(
            '<a href="{0}" target="_blank" rel="noopener" class="ba-thumb" title="Open receipt">'
            '<img src="{0}" alt="Receipt" /></a>',
            url,
        )

    @admin.display(description='Payment receipt')
    def receipt_preview(self, obj):
        url = self._receipt_url(obj)
        if not url:
            return 'Not provided'
        return format_html(
            '<a href="{0}" target="_blank" rel="noopener" class="ba-preview">'
            '<img src="{0}" alt="Payment receipt" /></a>'
            '<a href="{0}" target="_blank" rel="noopener">Open full size ↗</a>',
            url,
        )


@admin.register(SubscriptionRequest)
class SubscriptionRequestAdmin(MoneyAdminMixin, _RequestReviewMixin, admin.ModelAdmin):
    """
    Subscription payments: open a GCash payment, check the receipt, reference
    number and amount against the GCash account, then approve or reject it.
    A payment without a receipt can only be approved by an admin with the
    "approve without receipt" permission, who records how it was verified.
    """
    list_display = (
        'get_user_email',
        'plan_id',
        'price',
        'current_price',
        'amount_paid_flag',
        'payment_reference',
        'receipt_thumbnail',
        'status_badge',
        'payment_status_badge',
        'submitted_at',
        'payment_date',
        'payment_method',
        'receiving_number',
        'receipt_override',
        'override_reason_short',
        'current_subscription',
        'expires_at',
        'reviewed_by',
        'review_actions',
    )
    list_filter = ('status', 'payment_status', 'receipt_override', 'plan_id', 'submitted_at')
    search_fields = ('user__email', 'user__name', 'payment_reference')
    ordering = ('-submitted_at',)
    list_select_related = ('user', 'user__subscription', 'reviewed_by')

    fieldsets = (
        (_('Request'), {
            'fields': ('user', 'plan_id', 'price', 'current_price', 'duration_days', 'status', 'submitted_at')
        }),
        (_('Payment'), {
            'fields': (
                'payment_status', 'payment_method', 'payment_reference', 'amount_paid_flag', 'payment_date',
                'receipt_preview', 'paid_to_account_name', 'paid_to_account_number',
            )
        }),
        (_('Review'), {
            'fields': (
                'reviewed_by', 'reviewed_at', 'rejection_reason', 'receipt_override', 'receipt_override_reason',
                'activated_at', 'expires_at',
            )
        }),
        (_('Notes'), {
            'fields': ('admin_note',)
        }),
        (_('Timestamps'), {
            'fields': ('created_at', 'updated_at')
        }),
    )
    # Status only changes through the approve / reject actions below.
    readonly_fields = (
        'user', 'plan_id', 'price', 'current_price', 'duration_days', 'status', 'submitted_at',
        'payment_status', 'payment_method', 'payment_reference', 'amount_paid_flag', 'payment_date',
        'receipt_preview', 'paid_to_account_name', 'paid_to_account_number',
        'reviewed_by', 'reviewed_at', 'rejection_reason', 'receipt_override', 'receipt_override_reason',
        'activated_at', 'expires_at',
        'created_at', 'updated_at',
    )
    rejection_reason_required = True

    def has_add_permission(self, request):
        return False

    def has_delete_permission(self, request, obj=None):
        # Payment records are kept for audit, rejected ones included.
        return False

    @admin.display(description='User Email', ordering='user__email')
    def get_user_email(self, obj):
        return obj.user.email

    @admin.display(description='Current plan price')
    def current_price(self, obj):
        """
        Today's price for the plan. A request submitted before a price change
        keeps, and is approved at, the price it was submitted with
        (``price``); this flags it so the admin can decide.
        """
        from .services import expected_price

        today = expected_price(obj.plan_id)
        if today == obj.price:
            return f'PHP {today}'
        return format_html(
            'PHP {} <strong>(submitted at older price PHP {})</strong>', today, obj.price,
        )

    @admin.display(description='Payment status', ordering='payment_status')
    def payment_status_badge(self, obj):
        return model_status_badge(obj, 'payment_status')

    @admin.display(description='Override reason')
    def override_reason_short(self, obj):
        text = obj.receipt_override_reason or ''
        return (text[:60] + '…') if len(text) > 60 else (text or '-')

    # ── Approve without receipt (permission-gated, reason required) ─────

    def _can_override(self, request):
        return request.user.is_staff and request.user.has_perm(APPROVE_WITHOUT_RECEIPT_PERMISSION)

    def get_urls(self):
        custom = [
            path(
                '<int:pk>/approve-without-receipt/',
                self.admin_site.admin_view(self.approve_without_receipt_view),
                name=self._review_url_name('approve_no_receipt', namespaced=False),
            ),
        ]
        return custom + super().get_urls()

    def approve_without_receipt_view(self, request, pk):
        if not self._can_override(request):
            raise PermissionDenied
        return self._review_view(request, pk, mode='approve_no_receipt')

    def approve_request_without_receipt(self, obj, admin_user, reason):
        return approve_without_receipt(obj, admin_user, reason)

    @admin.display(description='Actions')
    def review_actions(self, obj):
        if obj.status != 'PENDING':
            return '-'
        if obj.receipt:
            approve = (reverse(self._review_url_name('approve'), args=[obj.pk]), 'Approve', ACCEPT)
        else:
            approve = (
                reverse(self._review_url_name('approve_no_receipt'), args=[obj.pk]), 'Approve without receipt', ACCEPT,
                'No receipt was uploaded: needs the approve-without-receipt permission and a reason',
            )
        return action_buttons(approve, (reverse(self._review_url_name('reject'), args=[obj.pk]), 'Reject', REJECT))

    @admin.display(description='GCash receiving number', ordering='paid_to_account_number')
    def receiving_number(self, obj):
        return obj.paid_to_account_number or '-'

    @admin.display(description='Amount paid', ordering='amount_paid')
    def amount_paid_flag(self, obj):
        if obj.amount_paid is None:
            return '-'
        if obj.amount_matches:
            return f'₱{obj.amount_paid}'
        return format_html(
            '<strong class="ba-text-danger">₱{} ⚠ expected ₱{}</strong>', obj.amount_paid, obj.price,
        )

    @admin.display(description='Current subscription')
    def current_subscription(self, obj):
        try:
            sub = obj.user.subscription
        except SellerSubscription.DoesNotExist:
            return 'Free'
        if not sub.is_paid_plan_active:
            return 'Free'
        return f"{sub.config['name']} (until {sub.end_date:%Y-%m-%d})"

    review_errors = (SubscriptionRequestError,)

    def approve_request(self, obj, admin_user):
        return approve_subscription_request(obj, admin_user)

    def reject_request(self, obj, admin_user, reason):
        return reject_subscription_request(obj, admin_user, reason)


# ---------------------------------------------------------------------------
# Payment account & buyer subscriptions
# ---------------------------------------------------------------------------

@admin.register(SubscriptionPaymentAccount)
class SubscriptionPaymentAccountAdmin(MoneyAdminMixin, admin.ModelAdmin):
    """
    The GCash account subscribers pay into. One row; edit it to change the
    number or QR - the app reads it on every payment screen, so no app update
    is needed. Past payments keep the account they were sent to.
    """
    list_display = ('provider', 'account_name', 'account_number', 'has_qr', 'is_active', 'updated_at', 'updated_by')
    fields = (
        'provider', 'account_name', 'account_number', 'qr_code', 'qr_preview', 'instructions', 'is_active',
        'updated_by', 'updated_at',
    )
    readonly_fields = ('qr_preview', 'updated_by', 'updated_at')

    @admin.display(boolean=True, description='QR code')
    def has_qr(self, obj):
        return bool(obj.qr_code)

    @admin.display(description='Current QR code')
    def qr_preview(self, obj):
        if not obj or not obj.qr_code:
            return 'No QR code uploaded'
        try:
            url = obj.qr_code.url
        except Exception:
            return 'QR code unavailable'
        return format_html('<span class="ba-preview ba-preview-sm"><img src="{}" alt="GCash QR code" /></span>', url)

    def has_add_permission(self, request):
        return not SubscriptionPaymentAccount.objects.exists() and super().has_add_permission(request)

    def has_delete_permission(self, request, obj=None):
        # Untick "is active" instead.
        return False

    def save_model(self, request, obj, form, change):
        obj.updated_by = request.user
        super().save_model(request, obj, form, change)


@admin.register(BuyerPlan)
class BuyerPlanAdmin(MoneyAdminMixin, admin.ModelAdmin):
    """
    Plans offered to buyers. The price, term, benefits and badge entered here
    are exactly what the app shows. A plan priced at 0 is the Free plan.
    """
    list_display = ('name', 'code', 'price', 'duration_days', 'badge', 'is_active', 'sort_order', 'active_subscribers')
    list_editable = ('is_active', 'sort_order')
    list_filter = ('is_active',)
    search_fields = ('name', 'code')
    prepopulated_fields = {'code': ('name',)}
    fields = ('name', 'code', 'description', 'price', 'duration_days', 'benefits', 'badge', 'is_active', 'sort_order')

    @admin.display(description='Active subscribers')
    def active_subscribers(self, obj):
        from django.utils import timezone

        return obj.subscriptions.filter(
            status=BuyerSubscription.Status.ACTIVE, end_date__gt=timezone.now(),
        ).count()

    def has_delete_permission(self, request, obj=None):
        # Plans with requests or subscriptions are protected; deactivate them instead.
        if obj is not None and (obj.requests.exists() or obj.subscriptions.exists()):
            return False
        return super().has_delete_permission(request, obj)


@admin.register(BuyerSubscription)
class BuyerSubscriptionAdmin(MoneyAdminMixin, admin.ModelAdmin):
    """Buyer plans currently held. Granted only by approving a Buyer Subscription Request."""
    list_display = ('user', 'plan', 'price', 'status_badge', 'start_date', 'end_date', 'is_currently_active')
    list_filter = ('status', 'plan')
    search_fields = ('user__email', 'user__name')
    list_select_related = ('user', 'plan')
    readonly_fields = ('user', 'plan', 'price', 'status', 'start_date', 'end_date', 'created_at', 'updated_at')
    actions = ['cancel_selected']

    def has_add_permission(self, request):
        return False

    @admin.display(boolean=True, description='Active now')
    def is_currently_active(self, obj):
        return obj.is_active

    @admin.display(description='Status', ordering='status')
    def status_badge(self, obj):
        return model_status_badge(obj)

    @admin.action(description=_('Cancel selected subscriptions now'), permissions=['change'])
    def cancel_selected(self, request, queryset):
        count = 0
        for sub in queryset.filter(status=BuyerSubscription.Status.ACTIVE):
            cancel_buyer_subscription(sub)
            count += 1
        self.message_user(request, f'{count} buyer subscription(s) cancelled.', messages.SUCCESS)


@admin.register(BuyerSubscriptionRequest)
class BuyerSubscriptionRequestAdmin(MoneyAdminMixin, _RequestReviewMixin, admin.ModelAdmin):
    """Review buyer plan requests: check the GCash receipt, then approve or reject."""
    list_display = (
        'user',
        'plan_name',
        'price',
        'status_badge',
        'submitted_at',
        'payment_reference',
        'receipt_thumbnail',
        'expires_at',
        'reviewed_by',
        'review_actions',
    )
    list_filter = ('status', 'plan', 'submitted_at')
    search_fields = ('user__email', 'user__name', 'payment_reference')
    ordering = ('-submitted_at',)
    list_select_related = ('user', 'plan', 'reviewed_by')

    fieldsets = (
        (_('Request'), {
            'fields': ('user', 'plan', 'plan_name', 'price', 'duration_days', 'status', 'submitted_at')
        }),
        (_('Payment'), {
            'fields': (
                'payment_method', 'payment_reference', 'receipt_preview',
                'paid_to_account_name', 'paid_to_account_number',
            )
        }),
        (_('Review'), {
            'fields': ('reviewed_by', 'reviewed_at', 'rejection_reason', 'activated_at', 'expires_at')
        }),
        (_('Notes'), {
            'fields': ('admin_note',)
        }),
        (_('Timestamps'), {
            'fields': ('created_at', 'updated_at')
        }),
    )
    # Status only changes through the approve / reject actions.
    readonly_fields = (
        'user', 'plan', 'plan_name', 'price', 'duration_days', 'status', 'submitted_at',
        'payment_method', 'payment_reference', 'receipt_preview',
        'paid_to_account_name', 'paid_to_account_number',
        'reviewed_by', 'reviewed_at', 'rejection_reason', 'activated_at', 'expires_at',
        'created_at', 'updated_at',
    )
    review_errors = (BuyerSubscriptionError,)

    def approve_request(self, obj, admin_user):
        return approve_buyer_request(obj, admin_user)

    def reject_request(self, obj, admin_user, reason):
        return reject_buyer_request(obj, admin_user, reason)

    def has_add_permission(self, request):
        return False
