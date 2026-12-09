from django.contrib import admin, messages
from django.http import HttpResponse
from django.shortcuts import redirect, render
from django.urls import path

from . import settlement
from .models import DeliveryBooking, PartnerSettlement, WebhookReceipt


@admin.register(DeliveryBooking)
class DeliveryBookingAdmin(admin.ModelAdmin):
    list_display = (
        'id', 'order', 'seller', 'mode', 'status', 'delivery_id',
        'delivery_fare', 'service_fee', 'quoted_fare', 'fee_payment', 'updated_at',
    )
    list_filter = ('mode', 'status', 'fee_payment')
    raw_id_fields = ('order', 'seller')


@admin.register(WebhookReceipt)
class WebhookReceiptAdmin(admin.ModelAdmin):
    list_display = ('notification_id', 'event', 'delivery_id', 'received_at')


@admin.register(PartnerSettlement)
class PartnerSettlementAdmin(admin.ModelAdmin):
    list_display = (
        'period_kind', 'period_start', 'period_end', 'jobs',
        'collected_total', 'referral_fees', 'processing_share', 'to_remit',
        'status', 'remittance_reference', 'remitted_at',
    )
    list_filter = ('period_kind', 'status')
    search_fields = ('remittance_reference',)

    def get_urls(self):
        custom = [
            path('report/', self.admin_site.admin_view(self.report_view), name='delivery_link_partner_settlement_report'),
            path('report.csv', self.admin_site.admin_view(self.report_csv_view), name='delivery_link_partner_settlement_csv'),
            path('report.pdf', self.admin_site.admin_view(self.report_pdf_view), name='delivery_link_partner_settlement_pdf'),
        ]
        return custom + super().get_urls()

    def _params(self, request):
        src = request.POST if request.method == 'POST' else request.GET
        return settlement.parse_period(src.get('from'), src.get('to'), src.get('kind', 'WEEK'))

    def report_view(self, request):
        error = ''
        compare = request.GET.get('compare') == '1'
        try:
            kind, start, end = self._params(request)
        except ValueError as exc:
            error = str(exc)
            kind, start, end = settlement.period_bounds('WEEK')

        if request.method == 'POST' and not error:
            ref = request.POST.get('reference', '').strip()
            try:
                settlement.mark_remitted(
                    kind, start, end, ref,
                    staff_label=getattr(request.user, 'email', '') or str(request.user),
                )
                messages.success(request, f'Marked {start} to {end} remitted (ref {ref}).')
                return redirect(f'{request.path}?kind={kind}&from={start.isoformat()}&to={end.isoformat()}')
            except ValueError as exc:
                error = str(exc)

        report = settlement.compute_settlement(start, end, fetch_remote=compare)
        record = PartnerSettlement.objects.filter(
            period_kind=kind, period_start=start, period_end=end
        ).first()
        context = {
            **self.admin_site.each_context(request),
            'title': 'Partner settlement (BagsakAni Delivery)',
            'kind': kind,
            'compare': compare,
            'report': report,
            'record': record,
            'error': error,
        }
        return render(request, 'admin/delivery_link/partner_settlement_report.html', context)

    def report_csv_view(self, request):
        try:
            kind, start, end = self._params(request)
        except ValueError as exc:
            return HttpResponse(str(exc), status=400)
        report = settlement.compute_settlement(start, end)
        record = PartnerSettlement.objects.filter(period_kind=kind, period_start=start, period_end=end).first()
        resp = HttpResponse(settlement.settlement_csv(report, record), content_type='text/csv; charset=utf-8')
        resp['Content-Disposition'] = f'attachment; filename="bagsakani-delivery-settlement-{start}-{end}.csv"'
        return resp

    def report_pdf_view(self, request):
        try:
            kind, start, end = self._params(request)
        except ValueError as exc:
            return HttpResponse(str(exc), status=400)
        report = settlement.compute_settlement(start, end)
        record = PartnerSettlement.objects.filter(period_kind=kind, period_start=start, period_end=end).first()
        resp = HttpResponse(settlement.settlement_pdf(report, record), content_type='application/pdf')
        resp['Content-Disposition'] = f'attachment; filename="bagsakani-delivery-settlement-{start}-{end}.pdf"'
        return resp
