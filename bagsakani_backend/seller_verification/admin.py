"""
Admin review of seller identity verifications (Django admin, like the
subscription payment review).

Reviewers see the outcome of every automated check, the provider references,
the name and birth date read from the ID next to the account's own details,
and any other account using the same ID or mobile number. They never see the
ID photo, the selfie, the full ID number or the full mobile number: BagsakAni
does not keep them.

Approve / Reject / Request resubmission need the
``seller_verification.review_sellerverification`` permission (superusers
have it) and go through seller_verification.services.workflow, the only code
that changes a verification's status. Records cannot be added, edited or
deleted here, so the audit trail stays intact.
"""
from datetime import date

from django.contrib import admin, messages
from django.core.exceptions import PermissionDenied
from django.shortcuts import get_object_or_404, redirect
from django.template.response import TemplateResponse
from django.urls import path, reverse
from django.utils.html import format_html, format_html_join
from django.utils.translation import gettext_lazy as _

from admin_ui.display import ACCEPT, REJECT, SECONDARY, action_buttons, model_status_badge

from .errors import ReviewError
from .models import REVIEW_PERMISSION, SellerVerification, SellerVerificationEvent
from .services import workflow

Status = SellerVerification.Status

_YES_NO = {True: '✅ Yes', False: '❌ No', None: '— Not determined'}


def _names_match(id_name, *account_names):
    """Every word of the shorter name appears in the longer one (order and case ignored)."""
    id_words = set(id_name.upper().replace(',', ' ').split())
    if not id_words:
        return None
    for name in account_names:
        words = set((name or '').upper().replace(',', ' ').split())
        if words and (words <= id_words or id_words <= words):
            return True
    return False


class SellerVerificationEventInline(admin.TabularInline):
    model = SellerVerificationEvent
    extra = 0
    can_delete = False
    fields = ('created_at', 'action', 'previous_status', 'new_status', 'actor', 'reason', 'provider_reference',
              'details')
    readonly_fields = fields
    ordering = ('created_at', 'id')

    def has_add_permission(self, request, obj=None):
        return False

    def has_change_permission(self, request, obj=None):
        return False


@admin.register(SellerVerification)
class SellerVerificationAdmin(admin.ModelAdmin):
    review_template = 'admin/seller_verification/sellerverification/review.html'

    list_display = (
        'id', 'get_user_email', 'get_shop_name', 'status_badge', 'current_step', 'document_type',
        'check_document', 'check_face', 'check_liveness', 'check_mobile', 'possible_duplicate',
        'submitted_at', 'reviewed_by', 'review_actions',
    )
    list_filter = ('status', 'possible_duplicate', 'document_review_required', 'selfie_review_required',
                   'document_type', 'submitted_at')
    search_fields = ('user__email', 'user__name', 'seller__shop_name', 'id_analyzer_reference', 'selfie_reference')
    ordering = ('-submitted_at', '-created_at')
    list_select_related = ('user', 'seller', 'reviewed_by')
    inlines = [SellerVerificationEventInline]

    fieldsets = (
        (_('Seller'), {
            'fields': ('user', 'seller_summary', 'status', 'current_step', 'created_at', 'submitted_at'),
        }),
        (_('Government ID (ID Analyzer)'), {
            'fields': (
                'document_type', 'document_country', 'provider_document_type', 'document_outcome',
                'document_ocr_succeeded', 'document_supported_display', 'document_authenticity_display',
                'document_verified', 'document_review_required', 'document_warnings', 'document_attempts',
                'id_analyzer_reference',
            ),
        }),
        (_('Extracted from the ID'), {
            'fields': ('id_name', 'name_check', 'id_date_of_birth', 'age_display', 'id_number_last4'),
        }),
        (_('Selfie: face match and liveness (ID Analyzer)'), {
            'fields': (
                'selfie_outcome', 'face_match_verified', 'face_match_score', 'liveness_verified',
                'selfie_review_required', 'selfie_warnings', 'selfie_attempts', 'selfie_reference',
                'provider_status',
            ),
        }),
        (_('Mobile number (proves control of the number only, not ownership of the ID or SIM)'), {
            'fields': ('mobile_masked', 'mobile_verified', 'mobile_verified_at'),
        }),
        (_('Other accounts'), {
            'fields': ('possible_duplicate', 'duplicate_report', 'previous_attempts'),
        }),
        (_('Review'), {
            'fields': ('review_actions', 'reviewed_by', 'reviewed_at', 'rejection_reason', 'admin_notes'),
        }),
    )

    def get_readonly_fields(self, request, obj=None):
        return [
            f.name for f in SellerVerification._meta.fields
        ] + [
            'seller_summary', 'document_supported_display', 'document_authenticity_display', 'name_check',
            'age_display', 'mobile_masked', 'duplicate_report', 'previous_attempts', 'review_actions',
        ]

    def has_add_permission(self, request):
        return False

    def has_delete_permission(self, request, obj=None):
        # Kept for audit.
        return False

    def _can_review(self, request):
        return request.user.is_active and request.user.is_staff and request.user.has_perm(REVIEW_PERMISSION)

    # ── Columns and computed fields ──────────────────────────────────────

    @admin.display(description='User', ordering='user__email')
    def get_user_email(self, obj):
        return obj.user.email

    @admin.display(description='Shop', ordering='seller__shop_name')
    def get_shop_name(self, obj):
        return obj.seller.shop_name

    @admin.display(description='Status', ordering='status')
    def status_badge(self, obj):
        return model_status_badge(obj)

    @admin.display(description='ID', boolean=True)
    def check_document(self, obj):
        return obj.document_verified

    @admin.display(description='Face', boolean=True)
    def check_face(self, obj):
        return obj.face_match_verified

    @admin.display(description='Live', boolean=True)
    def check_liveness(self, obj):
        return obj.liveness_verified

    @admin.display(description='Mobile', boolean=True)
    def check_mobile(self, obj):
        return obj.mobile_verified

    @admin.display(description='Seller account')
    def seller_summary(self, obj):
        seller = obj.seller
        url = reverse('admin:sellers_sellerprofile_change', args=[seller.pk])
        return format_html(
            '<a href="{}">{}</a> &middot; owner: {} &middot; account name: {} &middot; application: {} '
            '&middot; identity verified: {}',
            url, seller.shop_name, seller.owner_name or '-', obj.user.name, seller.get_status_display(),
            'yes' if seller.identity_verified else 'no',
        )

    @admin.display(description='Supported document')
    def document_supported_display(self, obj):
        return _YES_NO[obj.document_supported]

    @admin.display(description='Authenticity checks passed')
    def document_authenticity_display(self, obj):
        return _YES_NO[obj.document_authenticity_passed]

    @admin.display(description='Name on ID vs. account')
    def name_check(self, obj):
        result = _names_match(obj.id_name, obj.user.name, obj.seller.owner_name)
        if result is None:
            return 'No name was read from the ID'
        return 'Matches the account / owner name' if result else '⚠️ Different from the account and owner name'

    @admin.display(description='Age')
    def age_display(self, obj):
        try:
            born = date.fromisoformat(obj.id_date_of_birth)
        except ValueError:
            return '-'
        today = date.today()
        age = today.year - born.year - ((today.month, today.day) < (born.month, born.day))
        return f'{age}' + ('  ⚠️ under 18' if age < 18 else '')

    @admin.display(description='Mobile number')
    def mobile_masked(self, obj):
        return obj.mobile_number_masked or '-'

    @admin.display(description='Same ID or mobile on another account')
    def duplicate_report(self, obj):
        matches = workflow.duplicate_matches(obj)
        if not matches:
            return 'None found'
        return format_html_join(
            '', '<div>⚠️ {} — {} (verification #{}, {})</div>',
            (
                (m['matched_on'], m['verification'].user.email, m['verification'].pk,
                 m['verification'].get_status_display())
                for m in matches
            ),
        )

    @admin.display(description='Earlier attempts by this seller')
    def previous_attempts(self, obj):
        earlier = SellerVerification.objects.filter(user_id=obj.user_id).exclude(pk=obj.pk).order_by('-created_at')
        if not earlier:
            return 'None'
        return format_html_join(
            '', '<div><a href="{}">#{}</a> {} {}</div>',
            (
                (reverse('admin:seller_verification_sellerverification_change', args=[v.pk]), v.pk,
                 v.get_status_display(), v.rejection_reason or '')
                for v in earlier
            ),
        )

    @admin.display(description='Actions')
    def review_actions(self, obj):
        def url(mode):
            return reverse(f'admin:seller_verification_sellerverification_{mode}', args=[obj.pk])

        approve = (url('approve'), 'Approve', ACCEPT) if obj.status == Status.PENDING_ADMIN_REVIEW else None
        reject = None
        if obj.status != Status.REJECTED:
            reject = (url('reject'), 'Reject' if obj.status != Status.APPROVED else 'Revoke', REJECT)
        resubmit = None
        if obj.status in (Status.IN_PROGRESS, Status.PENDING_ADMIN_REVIEW, Status.REJECTED):
            resubmit = (url('resubmit'), 'Request resubmission', SECONDARY)
        return action_buttons(approve, reject, resubmit)

    # ── Review pages ─────────────────────────────────────────────────────

    def get_urls(self):
        custom = [
            path(f'<int:pk>/{mode}/', self.admin_site.admin_view(view),
                 name=f'seller_verification_sellerverification_{mode}')
            for mode, view in (
                ('approve', self.approve_view), ('reject', self.reject_view), ('resubmit', self.resubmit_view),
            )
        ]
        return custom + super().get_urls()

    def approve_view(self, request, pk):
        return self._review(request, pk, 'approve')

    def reject_view(self, request, pk):
        return self._review(request, pk, 'reject')

    def resubmit_view(self, request, pk):
        return self._review(request, pk, 'resubmit')

    def _review(self, request, pk, mode):
        if not self._can_review(request):
            raise PermissionDenied
        obj = get_object_or_404(SellerVerification.objects.select_related('user', 'seller'), pk=pk)

        if request.method == 'POST':
            reason = request.POST.get('reason', '')
            notes = request.POST.get('admin_notes', '').strip()
            try:
                if mode == 'approve':
                    workflow.approve(obj, request.user, notes=notes)
                    self.message_user(request, f'Approved: {obj.user.email} is now a Verified Seller.', messages.SUCCESS)
                elif mode == 'reject':
                    workflow.reject(obj, request.user, reason, notes=notes)
                    self.message_user(request, f'Rejected: the verification of {obj.user.email}.', messages.SUCCESS)
                else:
                    workflow.request_resubmission(obj, request.user, reason, notes=notes)
                    self.message_user(request, f'Resubmission requested from {obj.user.email}.', messages.SUCCESS)
            except ReviewError as exc:
                verb = {'approve': 'approve', 'reject': 'reject', 'resubmit': 'request resubmission for'}[mode]
                self.message_user(request, f'Unable to {verb} this verification: {exc}', messages.ERROR)
                return redirect(reverse(f'admin:seller_verification_sellerverification_{mode}', args=[pk]))
            return redirect('admin:seller_verification_sellerverification_changelist')

        context = {
            **self.admin_site.each_context(request),
            'title': {'approve': 'Approve seller verification', 'reject': 'Reject seller verification',
                      'resubmit': 'Request resubmission'}[mode],
            'opts': self.model._meta,
            'mode': mode,
            'obj': obj,
            'duplicates': workflow.duplicate_matches(obj),
            'name_check': self.name_check(obj),
            'status_badge': model_status_badge(obj),
        }
        return TemplateResponse(request, self.review_template, context)


@admin.register(SellerVerificationEvent)
class SellerVerificationEventAdmin(admin.ModelAdmin):
    """The audit trail; read-only."""
    list_display = ('created_at', 'verification', 'action', 'previous_status', 'new_status', 'actor',
                    'provider_reference')
    list_filter = ('action', 'created_at')
    search_fields = ('verification__user__email', 'provider_reference')
    list_select_related = ('verification__user', 'actor')

    def get_readonly_fields(self, request, obj=None):
        return [f.name for f in SellerVerificationEvent._meta.fields]

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False

    def has_delete_permission(self, request, obj=None):
        return False
