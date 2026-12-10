import json

from django.shortcuts import get_object_or_404
from django.utils.decorators import method_decorator
from django.views.decorators.csrf import csrf_exempt
from rest_framework import permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from orders.models import Order

from . import client, services
from .models import DeliveryBooking

NOT_YET = {'error_code': 'DELIVERY_NOT_AVAILABLE', 'detail': client.DeliveryUnavailable.message}


def booking_json(b):
    return {
        'id': b.pk, 'order_id': b.order_id, 'seller_id': b.seller_id, 'mode': b.mode, 'status': b.status,
        'delivery_id': b.delivery_id, 'tracking_url': b.tracking_url,
        'quoted_fare': None if b.quoted_fare is None else str(b.quoted_fare),
        'fare_amount': None if b.fare_amount is None else str(b.fare_amount),
        'delivery_fare': None if b.delivery_fare is None else str(b.delivery_fare),
        'service_fee': None if b.service_fee is None else str(b.service_fee),
        'fee_payment': b.fee_payment,
        'rider': b.rider, 'failure_reason': b.failure_reason, 'created_at': b.created_at.isoformat(),
        # Own vehicle: BagsakAni's fee on the fare, in pesos (the sale fee is separate).
        'own_vehicle_fee': str(b.own_vehicle_fee_amount) if b.mode == DeliveryBooking.Mode.OWN_VEHICLE else None,
        # Confirm first: coordinator (waiting for Accept) / payment (accepted) / '' (sent to the rider).
        'confirm_first': b.confirm_first, 'hold': b.hold,
        'confirm_by': b.confirm_by.isoformat() if b.confirm_by else None,
        'window_from': b.window_from.isoformat() if b.window_from else None,
        'window_to': b.window_to.isoformat() if b.window_to else None,
        'service': b.service,
    }


def pin_json(order, booking):
    """
    For the buyer only. Ordered for someone else: the PIN is for the
    recipient, so the app offers a ready text message to send it from the
    buyer's own phone (no paid SMS) instead of showing the code.
    """
    from urllib.parse import quote

    if not booking.delivery_pin or not booking.is_live:
        return {'pin': None, 'pin_for': None, 'pin_sms_link': ''}
    if order.for_someone_else:
        body = (f'BagsakAni: your order {order.order_number} is coming. Give this code to the rider '
                f'when you receive it: {booking.delivery_pin}')
        return {'pin': None, 'pin_for': 'recipient', 'recipient_name': order.recipient_name,
                'pin_sms_link': f'sms:{order.recipient_phone}?body={quote(body)}'}
    return {'pin': booking.delivery_pin, 'pin_for': 'buyer', 'pin_sms_link': ''}


def _call(fn):
    try:
        return fn()
    except client.DeliveryUnavailable:
        return Response(NOT_YET, status=status.HTTP_503_SERVICE_UNAVAILABLE)
    except services.BookingError as e:
        return Response({'detail': e.message}, status=e.status)
    except client.DeliveryError as e:
        code = e.status if e.status in (400, 403, 404, 409) else status.HTTP_502_BAD_GATEWAY
        return Response({'detail': e.message}, status=code)


def _seller_order(request, order_id):
    seller = getattr(request.user, 'seller_profile', None)
    if seller is None:
        return None, None
    order = Order.objects.filter(pk=order_id, items__seller=seller).distinct().first()
    return seller, order


class DeliveryStatusView(APIView):
    """GET /api/delivery/status/ : is delivery booking switched on?"""
    permission_classes = [permissions.AllowAny]

    def get(self, request):
        return Response({'available': client.is_configured(), 'modes': DeliveryBooking.Mode.values})


class DeliveryQuoteView(APIView):
    """POST /api/delivery/orders/<order_id>/quote/ {mode} (farmer)"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, order_id):
        seller, order = _seller_order(request, order_id)
        if order is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        mode = request.data.get('mode') or DeliveryBooking.Mode.OPEN_RIDER
        return _call(lambda: Response(services.quote_for(order, seller, mode)))


class DeliveryBookView(APIView):
    """POST /api/delivery/orders/<order_id>/book/ {mode: OWN_VEHICLE|OPEN_RIDER} (farmer)"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, order_id):
        seller, order = _seller_order(request, order_id)
        if order is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        mode = request.data.get('mode') or DeliveryBooking.Mode.OPEN_RIDER

        def go():
            booking, created = services.book_for(order, seller, mode)
            return Response(booking_json(booking), status=status.HTTP_201_CREATED if created else status.HTTP_200_OK)
        return _call(go)


class OrderDeliveriesView(APIView):
    """GET /api/delivery/orders/<order_id>/ : bookings the buyer or that farmer may see"""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, order_id):
        order = Order.objects.filter(pk=order_id).first()
        if order is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        qs = DeliveryBooking.objects.filter(order=order)
        if order.user_id != request.user.pk:
            seller = getattr(request.user, 'seller_profile', None)
            if seller is None or not order.items.filter(seller=seller).exists():
                return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
            qs = qs.filter(seller=seller)
            return Response([booking_json(b) for b in qs])
        return Response([dict(booking_json(b), **pin_json(order, b)) for b in qs])


class OrderGoodsPhotosView(APIView):
    """
    GET /api/delivery/orders/<order_id>/goods-photos/ : the rider's photos of the goods
    at pickup and hand-over, with times, for the order's buyer, a farmer in the order
    (their own delivery only) or staff. Links are signed and short-lived; ask again
    after ``expires_at``. Always 200 with an empty list when there is no delivery.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, order_id):
        order = Order.objects.filter(pk=order_id).first()
        if order is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        user = request.user
        qs = DeliveryBooking.objects.filter(order=order)
        staff = user.is_staff or getattr(user, 'is_admin_user', False)
        if order.user_id != user.pk and not staff:
            seller = getattr(user, 'seller_profile', None)
            if seller is None or not order.items.filter(seller=seller).exists():
                return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
            qs = qs.filter(seller=seller)
        out = []
        for b in qs.exclude(status='cancelled').exclude(delivery_id__isnull=True).order_by('created_at'):
            photos = services.goods_photos_for(b)
            out.append({'booking_id': b.pk, 'seller_id': b.seller_id, 'mode': b.mode, 'status': b.status,
                        **photos})
        return Response({'deliveries': out})


class DeliveryCancelView(APIView):
    """POST /api/delivery/bookings/<id>/cancel/ {reason} (farmer)"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        seller = getattr(request.user, 'seller_profile', None)
        booking = get_object_or_404(DeliveryBooking, pk=id, seller=seller) if seller else None
        if booking is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        return _call(lambda: Response(booking_json(services.cancel_for(booking, request.data.get('reason', '')))))


@method_decorator(csrf_exempt, name='dispatch')
class DeliveryWebhookView(APIView):
    """POST /api/delivery/webhook/ : signed pushes from BagsakAni Delivery."""
    permission_classes = [permissions.AllowAny]
    authentication_classes = []
    throttle_classes = []

    def post(self, request):
        raw = request.body
        if not client.verify_signature(request.headers.get('X-SmartPath-Signature', ''), raw):
            return Response({'detail': 'bad signature'}, status=status.HTTP_401_UNAUTHORIZED)
        try:
            event = json.loads(raw or b'{}')
        except ValueError:
            return Response({'detail': 'bad json'}, status=status.HTTP_400_BAD_REQUEST)
        if event.get('event') == 'ping':
            return Response({'ok': True, 'pong': True})
        result = services.apply_event(event, request.headers.get('X-SmartPath-Notification-Id'))
        return Response({'ok': True, 'result': result})


class PartnerSettlementView(APIView):
    """
    GET  /api/delivery/settlement/?from=YYYY-MM-DD&to=YYYY-MM-DD&kind=WEEK|MONTH&compare=1
    POST /api/delivery/settlement/ {from, to, kind, reference} -> mark remitted
    Staff only. Matches BagsakAni Delivery's GET settlement.
    """
    permission_classes = [permissions.IsAdminUser]

    def get(self, request):
        from . import settlement
        from .models import PartnerSettlement

        try:
            kind, start, end = settlement.parse_period(
                request.query_params.get('from'),
                request.query_params.get('to'),
                request.query_params.get('kind', 'WEEK'),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)

        compare = request.query_params.get('compare') == '1'
        report = settlement.compute_settlement(start, end, fetch_remote=compare)
        record = PartnerSettlement.objects.filter(
            period_kind=kind, period_start=start, period_end=end
        ).first()
        report['period_kind'] = kind
        report['status'] = record.status if record else PartnerSettlement.Status.DRAFT
        report['remittance_reference'] = record.remittance_reference if record else ''
        report['remitted_at'] = record.remitted_at.isoformat() if (record and record.remitted_at) else None
        return Response(report)

    def post(self, request):
        from . import settlement

        try:
            kind, start, end = settlement.parse_period(
                request.data.get('from'),
                request.data.get('to'),
                request.data.get('kind', 'WEEK'),
            )
            record, report = settlement.mark_remitted(
                kind, start, end,
                request.data.get('reference', ''),
                staff_label=getattr(request.user, 'email', '') or str(request.user),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)

        return Response({
            'id': record.pk,
            'period_kind': record.period_kind,
            'from': record.period_start.isoformat(),
            'to': record.period_end.isoformat(),
            'status': record.status,
            'remittance_reference': record.remittance_reference,
            'remitted_at': record.remitted_at.isoformat() if record.remitted_at else None,
            'to_remit': str(record.to_remit),
            'report': report,
        })


class PartnerSettlementExportView(APIView):
    """
    GET /api/delivery/settlement/export/?format=csv|pdf&from=&to=&kind=
    Staff only.
    """
    permission_classes = [permissions.IsAdminUser]

    def get(self, request):
        from django.http import HttpResponse
        from . import settlement
        from .models import PartnerSettlement

        try:
            kind, start, end = settlement.parse_period(
                request.query_params.get('from'),
                request.query_params.get('to'),
                request.query_params.get('kind', 'WEEK'),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)

        report = settlement.compute_settlement(start, end)
        record = PartnerSettlement.objects.filter(
            period_kind=kind, period_start=start, period_end=end
        ).first()
        fmt = (request.query_params.get('file_format') or request.query_params.get('fmt') or 'csv').lower()
        if fmt == 'pdf':
            resp = HttpResponse(settlement.settlement_pdf(report, record), content_type='application/pdf')
            resp['Content-Disposition'] = f'attachment; filename="bagsakani-delivery-settlement-{start}-{end}.pdf"'
            return resp
        resp = HttpResponse(settlement.settlement_csv(report, record), content_type='text/csv; charset=utf-8')
        resp['Content-Disposition'] = f'attachment; filename="bagsakani-delivery-settlement-{start}-{end}.csv"'
        return resp


class PickupInsteadView(APIView):
    """POST /api/delivery/orders/<order_id>/pickup-instead/ {seller_id} (buyer, before she pays)"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, order_id):
        from . import flow

        order = Order.objects.filter(pk=order_id, user=request.user).first()
        if order is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            seller_id = int(request.data.get('seller_id'))
        except (TypeError, ValueError):
            return Response({'detail': 'Choose the farm.'}, status=status.HTTP_400_BAD_REQUEST)
        from escrow.models import Payment

        if Payment.objects.filter(order=order, status=Payment.Status.PENDING, proof_submitted_at__isnull=False).exists():
            return Response({'detail': 'You already sent your payment. Ask BagsakAni to change it.'},
                            status=status.HTTP_409_CONFLICT)

        def go():
            flow.pickup_instead(order, seller_id, request.user)
            from orders.serializers import OrderSerializer

            order.refresh_from_db()
            return Response(OrderSerializer(order, context={'request': request}).data)
        return _call(go)


class MyDeliveriesLinkView(APIView):
    """
    POST /api/delivery/my-deliveries-link/ (farmer with an own-vehicle seat):
    a one-time sign-in link to the BagsakAni Delivery website, where he
    accepts his deliveries and sets the time (one website for every
    subscriber; owner 2026-12-10).
    """
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        seller = getattr(request.user, 'seller_profile', None)
        if seller is None:
            return Response({'detail': 'For farmers only.'}, status=status.HTTP_403_FORBIDDEN)
        return _call(lambda: Response(services.login_link_for(seller)))

    def get(self, request):
        seller = getattr(request.user, 'seller_profile', None)
        has_seat = seller is not None and services.own_vehicle_seat(seller) is not None
        waiting = 0
        if has_seat:
            waiting = DeliveryBooking.objects.filter(seller=seller, confirm_first=True, hold='coordinator',
                                                     mode=DeliveryBooking.Mode.OWN_VEHICLE).count()
        return Response({'available': has_seat and client.is_configured(), 'has_seat': has_seat,
                         'to_accept': waiting})


class RiderInviteView(APIView):
    """POST /api/delivery/rider-invite/ (farmer with an own-vehicle seat): his code for the Rider app."""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        seller = getattr(request.user, 'seller_profile', None)
        if seller is None:
            return Response({'detail': 'For farmers only.'}, status=status.HTTP_403_FORBIDDEN)
        return _call(lambda: Response(services.rider_invite_for(seller)))
