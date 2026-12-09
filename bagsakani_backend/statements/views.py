"""
Statement of Account API.

Sellers (``/api/statements/``) see only their own statements: every query
is filtered by the caller's SellerProfile, and another seller's statement
answers 404. Admins (``/api/admin/statements/``) see every seller and are
the only ones who can change payout status, record adjustments or trigger
generation; each of those writes an audit-log entry.
"""
from datetime import date

from django.core import signing
from django.db.models import Q
from django.http import HttpResponse
from django.shortcuts import get_object_or_404
from django.urls import reverse
from django.utils import timezone
from rest_framework import permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.permissions import IsAdminRole

from . import exports, services
from .models import (
    FinancialAdjustment,
    FinancialAuditLog,
    SellerStatement,
    StatementGenerationRun,
)
from .pdf import statement_pdf
from .serializers import (
    AdjustmentInputSerializer,
    AdjustmentSerializer,
    AuditLogSerializer,
    CurrentWeekSerializer,
    GenerationRunSerializer,
    StatementDetailSerializer,
    StatementSummarySerializer,
)

PDF_LINK_SALT = 'statements.pdf-link'
PDF_LINK_MAX_AGE_SECONDS = 300
NOT_A_SELLER = 'Only seller accounts have a Statement of Account.'


def _seller_or_none(user):
    return getattr(user, 'seller_profile', None)


def _pdf_response(statement, inline=False):
    response = HttpResponse(statement_pdf(statement), content_type='application/pdf')
    disposition = 'inline' if inline else 'attachment'
    response['Content-Disposition'] = f'{disposition}; filename="{statement.statement_number}.pdf"'
    response['Cache-Control'] = 'private, no-store'
    return response


def _detail_queryset():
    return SellerStatement.objects.prefetch_related('items')


# ---------------------------------------------------------------------------
# Seller
# ---------------------------------------------------------------------------

class SellerStatementListView(APIView):
    """GET /api/statements/?year=2026 -- the caller's statements, newest first, plus the running week."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = _seller_or_none(request.user)
        if seller is None:
            return Response({'detail': NOT_A_SELLER}, status=status.HTTP_403_FORBIDDEN)
        services.safe_catch_up()
        rows = SellerStatement.objects.filter(seller=seller)
        year = request.query_params.get('year')
        if year and year.isdigit():
            rows = rows.filter(period_start__year=int(year))
        return Response({
            'current_week': CurrentWeekSerializer(services.current_week_preview(seller)).data,
            'results': StatementSummarySerializer(rows, many=True).data,
        })


class SellerCurrentWeekView(APIView):
    """GET /api/statements/current/ -- this week so far (Pending, not stored)."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = _seller_or_none(request.user)
        if seller is None:
            return Response({'detail': NOT_A_SELLER}, status=status.HTTP_403_FORBIDDEN)
        return Response(CurrentWeekSerializer(services.current_week_preview(seller)).data)


class SellerStatementDetailView(APIView):
    """GET /api/statements/<id>/ -- one of the caller's statements with every transaction."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, id):
        seller = _seller_or_none(request.user)
        if seller is None:
            return Response({'detail': NOT_A_SELLER}, status=status.HTTP_403_FORBIDDEN)
        statement = get_object_or_404(_detail_queryset(), pk=id, seller=seller)
        return Response(StatementDetailSerializer(statement).data)


class SellerStatementPdfView(APIView):
    """GET /api/statements/<id>/pdf/ -- the PDF, with the usual Bearer token."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, id):
        seller = _seller_or_none(request.user)
        if seller is None:
            return Response({'detail': NOT_A_SELLER}, status=status.HTTP_403_FORBIDDEN)
        return _pdf_response(get_object_or_404(_detail_queryset(), pk=id, seller=seller))


class StatementPdfLinkView(APIView):
    """
    POST /api/statements/<id>/pdf-link/ -- a 5-minute download link the
    browser can open (it cannot send the Bearer token). The link holds a
    signed reference only; ownership is checked again when it is opened.
    """
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        user = request.user
        if user.is_admin_user:
            statement = get_object_or_404(SellerStatement, pk=id)
        else:
            seller = _seller_or_none(user)
            if seller is None:
                return Response({'detail': NOT_A_SELLER}, status=status.HTTP_403_FORBIDDEN)
            statement = get_object_or_404(SellerStatement, pk=id, seller=seller)
        token = signing.dumps({'u': user.pk, 's': statement.pk}, salt=PDF_LINK_SALT)
        url = request.build_absolute_uri(reverse('statement_pdf_download')) + f'?t={token}'
        return Response({'url': url, 'expires_in': PDF_LINK_MAX_AGE_SECONDS})


class StatementPdfDownloadView(APIView):
    """GET /api/statements/pdf/?t=<signed link>"""
    permission_classes = [permissions.AllowAny]
    authentication_classes = []

    def get(self, request):
        from django.contrib.auth import get_user_model

        User = get_user_model()
        try:
            payload = signing.loads(request.query_params.get('t', ''), salt=PDF_LINK_SALT,
                                    max_age=PDF_LINK_MAX_AGE_SECONDS)
            user = User.objects.get(pk=payload['u'], is_active=True)
            statement = _detail_queryset().get(pk=payload['s'])
        except (signing.BadSignature, KeyError, TypeError, User.DoesNotExist, SellerStatement.DoesNotExist):
            return Response({'detail': 'This download link is invalid or has expired.'}, status=403)
        seller = _seller_or_none(user)
        if not user.is_admin_user and (seller is None or statement.seller_id != seller.pk):
            return Response({'detail': 'This download link is invalid or has expired.'}, status=403)
        return _pdf_response(statement, inline=True)


# ---------------------------------------------------------------------------
# Admin
# ---------------------------------------------------------------------------

def filter_statements(queryset, params):
    """Search and filters shared by the admin list, summary and export."""
    q = (params.get('q') or params.get('search') or '').strip()
    if q:
        condition = Q(seller_name__icontains=q) | Q(statement_number__icontains=q) | Q(
            seller_owner_name__icontains=q)
        if q.isdigit():
            condition |= Q(seller_id=int(q)) | Q(seller_account_id=int(q))
        queryset = queryset.filter(condition)
    if params.get('seller_id', '').isdigit():
        queryset = queryset.filter(seller_id=int(params['seller_id']))
    week = services.parse_week(params.get('week'))
    if week:
        queryset = queryset.filter(period_start=week)
    for key, lookup in (('date_from', 'period_end__gte'), ('date_to', 'period_start__lte')):
        if params.get(key):
            try:
                queryset = queryset.filter(**{lookup: date.fromisoformat(params[key])})
            except ValueError:
                raise services.StatementError(f'{key} must be a date like 2026-11-23.')
    status_value = (params.get('status') or '').upper()
    if status_value in SellerStatement.Status.values:
        queryset = queryset.filter(status=status_value)
    if params.get('unpaid') in ('1', 'true', 'yes'):
        queryset = queryset.exclude(status=SellerStatement.Status.PAID)
    return queryset


class _AdminView(APIView):
    permission_classes = [permissions.IsAuthenticated, IsAdminRole]

    def initial(self, request, *args, **kwargs):
        super().initial(request, *args, **kwargs)
        # Marking paid, reverting, generating and adjusting are money:
        # SmartPath support may read statements but not change them.
        from accounts.roles import SUPPORT_SAYS, refuse_money_write
        if refuse_money_write(request):
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied(SUPPORT_SAYS)

    def handle_exception(self, exc):
        if isinstance(exc, services.StatementError):
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)
        return super().handle_exception(exc)


class AdminStatementListView(_AdminView):
    """GET /api/admin/statements/?q=&week=&date_from=&date_to=&status=&unpaid=1&limit=&offset="""

    def get(self, request):
        services.safe_catch_up()
        rows = filter_statements(SellerStatement.objects.all(), request.query_params)
        try:
            limit = min(max(int(request.query_params.get('limit', 50)), 1), 200)
            offset = max(int(request.query_params.get('offset', 0)), 0)
        except ValueError:
            limit, offset = 50, 0
        return Response({
            'count': rows.count(),
            'summary': services.platform_summary(rows),
            'results': StatementSummarySerializer(rows[offset:offset + limit], many=True).data,
        })


class AdminStatementSummaryView(_AdminView):
    """GET /api/admin/statements/summary/?week=2026-11-23 (defaults to last finished week)."""

    def get(self, request):
        services.safe_catch_up()
        week = services.parse_week(request.query_params.get('week')) or services.last_completed_week_start()
        monday, sunday, _s, _e = services.week_bounds(week)
        rows = SellerStatement.objects.filter(period_start=monday)
        return Response({'period_start': monday, 'period_end': sunday, **services.platform_summary(rows)})


class AdminStatementDetailView(_AdminView):
    def get(self, request, id):
        statement = get_object_or_404(_detail_queryset(), pk=id)
        data = StatementDetailSerializer(statement).data
        data['audit_log'] = AuditLogSerializer(statement.audit_logs.all()[:50], many=True).data
        return Response(data)


class AdminStatementPdfView(_AdminView):
    def get(self, request, id):
        return _pdf_response(get_object_or_404(_detail_queryset(), pk=id))


class AdminMarkPaidView(_AdminView):
    """POST /api/admin/statements/<id>/mark-paid/ {"reference": "...", "note": "..."}"""
    throttle_scope = 'statement_admin'

    def post(self, request, id):
        get_object_or_404(SellerStatement, pk=id)
        statement = services.mark_paid(id, request.user, reference=request.data.get('reference', ''),
                                       note=request.data.get('note', ''), request=request)
        return Response(StatementSummarySerializer(statement).data)


class AdminRevertPaymentView(_AdminView):
    """POST /api/admin/statements/<id>/revert-payment/ {"reason": "..."}"""
    throttle_scope = 'statement_admin'

    def post(self, request, id):
        get_object_or_404(SellerStatement, pk=id)
        statement = services.revert_payment(id, request.user, reason=request.data.get('reason', ''),
                                            request=request)
        return Response(StatementSummarySerializer(statement).data)


class AdminStatementExportView(_AdminView):
    """GET /api/admin/statements/export/?detail=transactions&<same filters as the list>"""

    def get(self, request):
        rows = filter_statements(SellerStatement.objects.all(), request.query_params).prefetch_related('items')
        detailed = request.query_params.get('detail') == 'transactions'
        body = exports.transactions_csv(rows) if detailed else exports.statements_csv(rows)
        services._audit(FinancialAuditLog.Action.EXPORTED, request.user, request=request, details={
            'kind': 'transactions' if detailed else 'statements',
            'filters': {k: v for k, v in request.query_params.items()}, 'statements': rows.count(),
        })
        stamp = timezone.localtime().strftime('%Y%m%d-%H%M')
        response = HttpResponse(body, content_type='text/csv; charset=utf-8')
        response['Content-Disposition'] = (
            f'attachment; filename="bagsakani-{"transactions" if detailed else "statements"}-{stamp}.csv"'
        )
        return response


class AdminGenerateView(_AdminView):
    """
    POST /api/admin/statements/generate/ {"week": "2026-11-23", "seller_id": 12}

    Generates the week's missing statements (or one seller's). Existing
    statements are never touched, so this is the safe retry for a failed or
    missed run.
    """
    throttle_scope = 'statement_admin'

    def post(self, request):
        from sellers.models import SellerProfile

        week = services.parse_week(request.data.get('week'))
        if week is None:
            return Response({'detail': 'Choose the week to generate.'}, status=status.HTTP_400_BAD_REQUEST)
        seller = None
        if request.data.get('seller_id'):
            seller = get_object_or_404(SellerProfile, pk=request.data['seller_id'])
        services._audit(FinancialAuditLog.Action.GENERATION_REQUESTED, request.user, request=request,
                        seller_id=seller.pk if seller else None, details={'period_start': str(week)})
        run = services.generate_for_week(week, trigger=StatementGenerationRun.Trigger.MANUAL,
                                         user=request.user, seller=seller)
        return Response(GenerationRunSerializer(run).data, status=status.HTTP_201_CREATED)


class AdminGenerationRunListView(_AdminView):
    def get(self, request):
        return Response(GenerationRunSerializer(StatementGenerationRun.objects.all()[:100], many=True).data)


class AdminAdjustmentListCreateView(_AdminView):
    """GET/POST /api/admin/statements/adjustments/"""
    throttle_scope = 'statement_admin'

    def get(self, request):
        rows = FinancialAdjustment.objects.select_related('applied_statement', 'source_statement')
        if request.query_params.get('seller_id', '').isdigit():
            rows = rows.filter(seller_id=int(request.query_params['seller_id']))
        if request.query_params.get('pending') in ('1', 'true'):
            rows = rows.filter(applied_statement__isnull=True)
        return Response(AdjustmentSerializer(rows[:200], many=True).data)

    def post(self, request):
        from orders.models import OrderItem
        from sellers.models import SellerProfile

        data = AdjustmentInputSerializer(data=request.data)
        data.is_valid(raise_exception=True)
        values = data.validated_data
        seller = get_object_or_404(SellerProfile, pk=values['seller_id'])
        order_item = None
        if values.get('order_item_id'):
            order_item = get_object_or_404(OrderItem.objects.select_related('order'), pk=values['order_item_id'])
        adjustment = services.create_adjustment(
            seller=seller, kind=values['kind'], gross_amount=values['amount'], reason=values['reason'],
            user=request.user, order_item=order_item, request=request,
        )
        return Response(AdjustmentSerializer(adjustment).data, status=status.HTTP_201_CREATED)


class AdminAuditLogView(_AdminView):
    def get(self, request):
        rows = FinancialAuditLog.objects.all()
        if request.query_params.get('statement_id', '').isdigit():
            rows = rows.filter(statement_id=int(request.query_params['statement_id']))
        return Response(AuditLogSerializer(rows[:200], many=True).data)


# ---------------------------------------------------------------------------
# Sales record (farm income record) and its public check page
# ---------------------------------------------------------------------------

RECORD_LINK_SALT = 'statements.sales-record-link'


def verify_url(request):
    return request.build_absolute_uri(reverse('sales_record_verify'))


class SalesRecordView(APIView):
    """
    POST /api/statements/sales-record/ {period: MONTH|YEAR, value: '2026-11'|'2026'} (seller)
    -> the totals, the check code, the public check address and a 5-minute PDF link.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'sales_record'

    def post(self, request):
        from . import sales_record

        seller = _seller_or_none(request.user)
        if seller is None:
            return Response({'detail': NOT_A_SELLER}, status=status.HTTP_403_FORBIDDEN)
        try:
            record = sales_record.issue(seller, request.data.get('period'), request.data.get('value'),
                                        user=request.user)
        except sales_record.SalesRecordError as e:
            return Response({'detail': str(e)}, status=status.HTTP_400_BAD_REQUEST)
        token = signing.dumps({'u': request.user.pk, 'r': record.pk}, salt=RECORD_LINK_SALT)
        return Response({
            **sales_record.public_view(record),
            'gross_sales': str(record.gross_sales),
            'refunds': str(record.refunds),
            'products': record.products,
            'verify_url': verify_url(request),
            'pdf_url': request.build_absolute_uri(reverse('sales_record_pdf')) + f'?t={token}',
            'expires_in': PDF_LINK_MAX_AGE_SECONDS,
        }, status=status.HTTP_201_CREATED)


class SalesRecordPdfView(APIView):
    """GET /api/statements/sales-record/pdf/?t=<signed link> (the browser cannot send the token)."""
    permission_classes = [permissions.AllowAny]
    authentication_classes = []

    def get(self, request):
        from django.contrib.auth import get_user_model

        from .models import SalesRecord
        from .pdf import sales_record_pdf

        User = get_user_model()
        try:
            payload = signing.loads(request.query_params.get('t', ''), salt=RECORD_LINK_SALT,
                                    max_age=PDF_LINK_MAX_AGE_SECONDS)
            user = User.objects.get(pk=payload['u'], is_active=True)
            record = SalesRecord.objects.get(pk=payload['r'])
        except (signing.BadSignature, KeyError, TypeError, User.DoesNotExist, SalesRecord.DoesNotExist):
            return Response({'detail': 'This download link is invalid or has expired.'}, status=403)
        seller = _seller_or_none(user)
        if not user.is_admin_user and (seller is None or record.seller_id != seller.pk):
            return Response({'detail': 'This download link is invalid or has expired.'}, status=403)
        response = HttpResponse(sales_record_pdf(record, verify_url(request)), content_type='application/pdf')
        response['Content-Disposition'] = f'inline; filename="Sales-record-{record.code}.pdf"'
        response['Cache-Control'] = 'private, no-store'
        return response


def sales_record_verify(request):
    """
    /verify/ (public, no sign-in): type the check code from a Sales record.
    Shows only the farm name, the period and the totals.
    """
    from django.shortcuts import render

    from config.throttling import get_client_ip, hit, rate_limited_response

    from . import sales_record
    from .models import SalesRecord

    raw = (request.GET.get('code') or '').strip()
    context = {'code': raw, 'result': None, 'not_found': False}
    if raw:
        allowed, wait = hit('sales_record_verify', get_client_ip(request))
        if not allowed:
            return rate_limited_response(wait)
        code = sales_record.normalize_code(raw)
        record = SalesRecord.objects.filter(code=code).first() if code else None
        if record is None:
            context['not_found'] = True
        else:
            context['result'] = sales_record.public_view(record)
    response = render(request, 'statements/verify.html', context)
    response['Cache-Control'] = 'no-store'
    response['X-Robots-Tag'] = 'noindex'
    return response
