from django.contrib import admin, messages
from django.core.exceptions import PermissionDenied
from django.shortcuts import get_object_or_404, redirect
from django.template.response import TemplateResponse
from django.urls import path, reverse
from django.utils.html import format_html
from django.utils.translation import gettext_lazy as _

from .models import AIScanUsage, SellerSubscription, SubscriptionRequest, TrialRedemption
from .services import (
    SubscriptionRequestError,
    approve_subscription_request,
    reject_subscription_request,
)


@admin.register(SellerSubscription)
class SellerSubscriptionAdmin(admin.ModelAdmin):
    """
    The entitlement each user currently holds. Plan, term, trial and usage are
    read-only here: paid plans are granted only by approving a Subscription
    Request, so every activation has a reviewer and a timestamp.
    """
    list_display = (
        'get_user_email',
        'plan_name',
        'current_plan',
        'price',
        'status',
        'start_date',
        'end_date',
        'trial_ends_at',
        'products_usage',
        'ai_scan_usage',
        'locations_usage',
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
            'fields': ('products_usage', 'ai_scan_usage', 'locations_usage', 'credits_usage')
        }),
        (_('Timestamps'), {
            'fields': ('created_at', 'updated_at')
        }),
    )
    readonly_fields = (
        'user', 'plan_id', 'plan_name', 'current_plan', 'price', 'status', 'start_date', 'end_date',
        'usage_period_start', 'trial_started_at', 'trial_ends_at',
        'products_usage', 'ai_scan_usage', 'locations_usage', 'credits_usage',
        'created_at', 'updated_at',
    )
    exclude = ('promotions_used', 'featured_products_used')

    def has_add_permission(self, request):
        return False

    @admin.display(description='User Email', ordering='user__email')
    def get_user_email(self, obj):
        return obj.user.email

    @admin.display(description='Applies now')
    def current_plan(self, obj):
        return obj.config['name']

    def _summary(self, obj):
        from .entitlements import usage_summary

        cache = getattr(self, '_summary_cache', {})
        if obj.pk not in cache:
            cache[obj.pk] = usage_summary(obj.user)
            self._summary_cache = cache
        return cache[obj.pk]

    @admin.display(description='Products')
    def products_usage(self, obj):
        s = self._summary(obj)
        return f"{s['usage']['products']} / {s['limits']['max_products']}"

    @admin.display(description='AI scans')
    def ai_scan_usage(self, obj):
        s = self._summary(obj)
        return f"{s['usage']['ai_scans_used']} / {s['limits']['ai_scans']}"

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
class TrialRedemptionAdmin(admin.ModelAdmin):
    """Who has used their one trial. Read-only: deleting a row would re-open the trial."""
    list_display = ('email', 'user', 'started_at', 'ends_at')
    search_fields = ('email',)
    readonly_fields = ('email', 'user', 'started_at', 'ends_at', 'created_at')

    def has_add_permission(self, request):
        return False

    def has_delete_permission(self, request, obj=None):
        return False


@admin.register(AIScanUsage)
class AIScanUsageAdmin(admin.ModelAdmin):
    """Every AI freshness analysis charged to a plan, with its result."""
    list_display = ('user', 'plan_id', 'kind', 'status', 'freshness_status', 'freshness_score', 'product', 'created_at')
    list_filter = ('plan_id', 'kind', 'status', 'freshness_status')
    search_fields = ('user__email', 'product__name')
    readonly_fields = [f.name for f in AIScanUsage._meta.fields]

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False


@admin.register(SubscriptionRequest)
class SubscriptionRequestAdmin(admin.ModelAdmin):
    """
    Subscription management: review, approve or reject paid-plan requests.
    """
    list_display = (
        'get_user_email',
        'current_subscription',
        'plan_id',
        'price',
        'status',
        'submitted_at',
        'payment_method',
        'payment_reference',
        'activated_at',
        'expires_at',
        'rejection_reason',
        'reviewed_by',
        'review_actions',
    )
    list_filter = ('status', 'plan_id', 'submitted_at')
    search_fields = ('user__email', 'user__name', 'payment_reference')
    ordering = ('-submitted_at',)
    list_select_related = ('user', 'user__subscription', 'reviewed_by')
    actions = ['approve_selected_requests', 'reject_selected_requests']

    fieldsets = (
        (_('Request'), {
            'fields': ('user', 'plan_id', 'price', 'duration_days', 'status', 'submitted_at')
        }),
        (_('Payment'), {
            'fields': ('payment_method', 'payment_reference')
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
    # Status only changes through the approve / reject actions below.
    readonly_fields = (
        'user', 'plan_id', 'price', 'duration_days', 'status', 'submitted_at',
        'payment_method', 'payment_reference',
        'reviewed_by', 'reviewed_at', 'rejection_reason', 'activated_at', 'expires_at',
        'created_at', 'updated_at',
    )

    review_template = 'admin/subscriptions/subscriptionrequest/review.html'

    def has_add_permission(self, request):
        return False

    @admin.display(description='User Email', ordering='user__email')
    def get_user_email(self, obj):
        return obj.user.email

    @admin.display(description='Current subscription')
    def current_subscription(self, obj):
        try:
            sub = obj.user.subscription
        except SellerSubscription.DoesNotExist:
            return 'Free'
        if not sub.is_paid_plan_active:
            return 'Free'
        return f"{sub.config['name']} (until {sub.end_date:%Y-%m-%d})"

    @admin.display(description='Actions')
    def review_actions(self, obj):
        if obj.status != SubscriptionRequest.Status.PENDING:
            return '-'
        return format_html(
            '<a class="button" href="{}">Approve</a>&nbsp;'
            '<a class="button" style="background:#ba2121;color:#fff" href="{}">Reject</a>',
            reverse('admin:subscriptions_subscriptionrequest_approve', args=[obj.pk]),
            reverse('admin:subscriptions_subscriptionrequest_reject', args=[obj.pk]),
        )

    # ── Per-row review pages ────────────────────────────────────────────

    def get_urls(self):
        custom = [
            path(
                '<int:pk>/approve/',
                self.admin_site.admin_view(self.approve_view),
                name='subscriptions_subscriptionrequest_approve',
            ),
            path(
                '<int:pk>/reject/',
                self.admin_site.admin_view(self.reject_view),
                name='subscriptions_subscriptionrequest_reject',
            ),
        ]
        return custom + super().get_urls()

    def approve_view(self, request, pk):
        return self._review_view(request, pk, mode='approve')

    def reject_view(self, request, pk):
        return self._review_view(request, pk, mode='reject')

    def _review_view(self, request, pk, mode):
        if not self.has_change_permission(request):
            raise PermissionDenied
        obj = get_object_or_404(SubscriptionRequest.objects.select_related('user'), pk=pk)

        if request.method == 'POST':
            self._apply(request, [obj], mode, request.POST.get('rejection_reason', ''))
            return redirect('admin:subscriptions_subscriptionrequest_changelist')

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
        context = {
            **self.admin_site.each_context(request),
            'title': 'Approve subscription requests' if mode == 'approve' else 'Reject subscription requests',
            'opts': self.model._meta,
            'mode': mode,
            'objects': objects,
            'pending': [o for o in objects if o.status == SubscriptionRequest.Status.PENDING],
            'action_name': action_name,
            'action_checkbox_name': admin.helpers.ACTION_CHECKBOX_NAME,
            'form_action': form_action,
        }
        return TemplateResponse(request, self.review_template, context)

    def _apply(self, request, objects, mode, reason):
        done, skipped = 0, 0
        for obj in objects:
            try:
                if mode == 'approve':
                    approve_subscription_request(obj, request.user)
                else:
                    reject_subscription_request(obj, request.user, reason)
                done += 1
            except SubscriptionRequestError:
                skipped += 1

        verb = 'approved' if mode == 'approve' else 'rejected'
        if done:
            self.message_user(request, f'{done} subscription request(s) {verb}.', messages.SUCCESS)
        if skipped:
            self.message_user(
                request,
                f'{skipped} request(s) skipped because they were no longer pending.',
                messages.WARNING,
            )
