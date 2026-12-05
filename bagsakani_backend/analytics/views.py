from django.http import HttpResponse
from rest_framework import permissions
from rest_framework.response import Response
from rest_framework.views import APIView

from subscriptions import errors, plans
from subscriptions.entitlements import require_approved_seller, require_feature

from . import services


class SalesSummaryView(APIView):
    """
    GET /api/analytics/sales-summary/
    Basic sales summary — every approved seller, every plan.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = require_approved_seller(request.user)
        return Response(services.basic_sales_summary(seller))


class StoreAnalyticsView(APIView):
    """
    GET /api/analytics/store/?days=30
    Advanced store analytics — Pro and Premium only, checked on the server.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = require_approved_seller(request.user)
        require_feature(request.user, plans.ADVANCED_ANALYTICS)
        try:
            days = int(request.query_params.get('days', 30))
        except (TypeError, ValueError):
            days = 30
        days = max(1, min(days, 90))
        return Response(services.advanced_store_analytics(seller, days=days))


REPORT_LINK_SALT = 'analytics.sales-report-link'
REPORT_LINK_MAX_AGE_SECONDS = 300


class SalesReportLinkView(APIView):
    """
    POST /api/analytics/sales-report/link/  {"start": "...", "end": "..."}
    Returns a one-off download URL valid for 5 minutes, so the app can hand
    the CSV to the browser / system downloader, which cannot send the Bearer
    token. The link carries only a signed, expiring reference — never the
    access token — and Premium is checked again when it is opened.
    """
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        from django.core import signing
        from django.urls import reverse

        require_approved_seller(request.user)
        require_feature(request.user, plans.SALES_REPORT, error_code=errors.REPORT_DOWNLOAD_NOT_AVAILABLE)
        try:
            services.parse_report_range(request.data.get('start'), request.data.get('end'))
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=400)
        token = signing.dumps(
            {'u': request.user.pk, 's': request.data.get('start') or '', 'e': request.data.get('end') or ''},
            salt=REPORT_LINK_SALT,
        )
        url = request.build_absolute_uri(reverse('analytics_sales_report_download')) + f'?t={token}'
        return Response({'url': url, 'expires_in': REPORT_LINK_MAX_AGE_SECONDS})


class SalesReportDownloadView(APIView):
    """GET /api/analytics/sales-report/download/?t=<signed link> — the CSV behind a link."""
    permission_classes = [permissions.AllowAny]
    authentication_classes = []

    def get(self, request):
        from django.contrib.auth import get_user_model
        from django.core import signing

        try:
            payload = signing.loads(request.query_params.get('t', ''), salt=REPORT_LINK_SALT,
                                    max_age=REPORT_LINK_MAX_AGE_SECONDS)
            user = get_user_model().objects.get(pk=payload['u'], is_active=True)
        except (signing.BadSignature, KeyError, TypeError, get_user_model().DoesNotExist):
            return Response({'detail': 'This download link is invalid or has expired.'}, status=403)

        seller = require_approved_seller(user)
        require_feature(user, plans.SALES_REPORT, error_code=errors.REPORT_DOWNLOAD_NOT_AVAILABLE)
        start, end, start_date, end_date = services.parse_report_range(payload.get('s'), payload.get('e'))
        report = services.sales_report(seller, start, end, start_date, end_date)
        response = HttpResponse(services.sales_report_csv(report), content_type='text/csv; charset=utf-8')
        response['Content-Disposition'] = (
            f'attachment; filename="bagsakani-sales-{start_date:%Y%m%d}-{end_date:%Y%m%d}.csv"'
        )
        return response


class SalesReportView(APIView):
    """
    GET /api/analytics/sales-report/?start=2026-09-01&end=2026-09-30&export=csv
    Downloadable sales report — Premium only (REPORT_DOWNLOAD_NOT_AVAILABLE
    otherwise). ``export=csv`` (default) returns a file; ``export=json``
    returns the same report for in-app preview.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = require_approved_seller(request.user)
        require_feature(request.user, plans.SALES_REPORT, error_code=errors.REPORT_DOWNLOAD_NOT_AVAILABLE)
        try:
            start, end, start_date, end_date = services.parse_report_range(
                request.query_params.get('start'), request.query_params.get('end'),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=400)

        report = services.sales_report(seller, start, end, start_date, end_date)
        # `format` is reserved by DRF's content negotiation, hence `export`.
        export = (request.query_params.get('export') or 'csv').lower()
        if export == 'json':
            return Response(report)
        response = HttpResponse(services.sales_report_csv(report), content_type='text/csv; charset=utf-8')
        filename = f'bagsakani-sales-{start_date:%Y%m%d}-{end_date:%Y%m%d}.csv'
        response['Content-Disposition'] = f'attachment; filename="{filename}"'
        return response
