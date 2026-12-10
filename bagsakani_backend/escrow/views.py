import json
import logging

from django.shortcuts import get_object_or_404
from django.views.decorators.csrf import csrf_exempt
from rest_framework import permissions, serializers, status
from rest_framework.decorators import api_view, authentication_classes, permission_classes, throttle_classes
from rest_framework.parsers import FormParser, MultiPartParser
from rest_framework.response import Response
from rest_framework.views import APIView

from config.upload_validation import validate_image_upload

from . import client, services, transfer
from .models import Dispute, Payment, WebhookEvent

logger = logging.getLogger(__name__)


def _error(e):
    if isinstance(e, client.PaymentUnavailable):
        return Response({'detail': e.message, 'code': 'ONLINE_PAYMENT_OFF'}, status=status.HTTP_503_SERVICE_UNAVAILABLE)
    if isinstance(e, client.PaymentError):
        return Response({'detail': e.message, 'code': 'PAYMENT_PROVIDER'}, status=status.HTTP_502_BAD_GATEWAY)
    return Response({'detail': e.message, 'code': getattr(e, 'code', 'invalid')}, status=e.status)


ERRORS = (client.PaymentUnavailable, client.PaymentError, services.EscrowError, transfer.ProofError)


class PaymentMethodsView(APIView):
    """GET /api/payments/methods/ — what this buyer can use right now, in plain words."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        from market import trust

        t = trust.summary(request.user)
        online = services.online_available()
        by_transfer = online and not client.is_configured()
        methods = []
        if by_transfer:
            pay_to = transfer.pay_to(request)
            methods.append({'code': 'ONLINE', 'channel': 'transfer',
                            'label': f"Pay to account ({pay_to['provider']})", 'pay_to': pay_to})
        elif online:
            methods += [
                {'code': 'ONLINE', 'channel': 'qrph', 'label': 'QR Ph (any bank or e-wallet)'},
                {'code': 'ONLINE', 'channel': 'gcash', 'label': 'GCash'},
                {'code': 'ONLINE', 'channel': 'paymaya', 'label': 'Maya'},
            ]
        if t['cod_allowed']:
            methods.append({'code': 'COD', 'channel': 'cash', 'label': 'Cash when you receive it',
                            'limit': t['cod_limit']})
        return Response({
            'online_available': online,
            'online_message': '' if online else 'Online payment is not available yet.',
            'methods': methods,
            'cod_allowed': t['cod_allowed'],
            'cod_limit': t['cod_limit'],
            'trust_level': t['level'],
            'needs_prepay_reasons': t['needs_prepay_reasons'],
            'held_money_note': 'BagsakAni keeps online payments until you receive your order. '
                               'The farmer is paid after that.',
            'pay_to': transfer.pay_to(request) if by_transfer else None,
        })


def _buyer_order(request, id):
    from orders.models import Order

    return get_object_or_404(Order, pk=id, user=request.user)


class OrderCheckoutView(APIView):
    """POST /api/payments/orders/<id>/checkout/ — (re)open the payment page of a TO_PAY order."""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        order = _buyer_order(request, id)
        try:
            p = services.ensure_order_checkout(order)
        except ERRORS as e:
            return _error(e)
        return Response({'payment': services.payment_json(p, request), 'money': services.order_money(order)})


class OrderMoneyView(APIView):
    """GET /api/payments/orders/<id>/ — held-money state; asks PayMongo about a pending payment."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, id):
        from orders.models import Order

        order = get_object_or_404(Order, pk=id)
        is_buyer = order.user_id == request.user.pk
        is_seller = order.items.filter(seller__user=request.user).exists()
        if not (is_buyer or is_seller or getattr(request.user, 'is_admin_user', False)):
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        if is_buyer:
            for p in Payment.objects.filter(order=order, status=Payment.Status.PENDING):
                services.refresh_from_provider(p)
            order.refresh_from_db()
        return Response({'order_id': order.pk, 'status': order.status, 'money': services.order_money(order)})


class PaymentStatusView(APIView):
    """GET /api/payments/<id>/ — the buyer came back from the payment page."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, id):
        p = get_object_or_404(Payment, pk=id, buyer=request.user)
        p = services.refresh_from_provider(p)
        return Response(services.payment_json(p, request))


class HoldCheckoutView(APIView):
    """POST /api/payments/holds/<id>/checkout/ — pay the reservation deposit."""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        from reservations.models import Hold

        hold = get_object_or_404(Hold, pk=id, buyer=request.user)
        try:
            p = services.ensure_hold_checkout(hold)
        except ERRORS as e:
            return _error(e)
        return Response({'payment': services.payment_json(p, request)})


class PreOrderCheckoutView(APIView):
    """POST /api/payments/preorders/<id>/checkout/ — pay the pre-order deposit."""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        from reservations.models import PreOrder

        pre = get_object_or_404(PreOrder, pk=id, buyer=request.user)
        try:
            p = services.ensure_preorder_checkout(pre)
        except ERRORS as e:
            return _error(e)
        return Response({'payment': services.payment_json(p, request)})


class PaymentProofView(APIView):
    """POST /api/payments/<id>/proof/ (multipart: reference, receipt) - "I sent it". Staff confirm."""
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser]

    def post(self, request, id):
        p = get_object_or_404(Payment, pk=id, buyer=request.user)
        try:
            p = transfer.submit_proof(p, request.user, request.data.get('reference'), request.FILES.get('receipt'))
        except transfer.ProofError as e:
            return _error(e)
        from accounts.roles import is_smartpath_seat_payment

        who = 'SmartPath' if is_smartpath_seat_payment(p) else 'BagsakAni staff'
        return Response({'payment': services.payment_json(p, request),
                         'message': f'Thank you. {who} will check your payment, usually within a few hours.'})


def _seller_or_403(request):
    from sellers.models import SellerProfile

    return SellerProfile.objects.filter(user=request.user).first()


class SeatPaymentView(APIView):
    """POST /api/payments/seat/ {vehicle} - pay one month of the SmartPath Delivery subscription
    (to SmartPath's own account; 503 ONLINE_PAYMENT_OFF while SmartPath's account is not set)."""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        seller = _seller_or_403(request)
        if seller is None:
            return Response({'detail': 'Sellers only.'}, status=status.HTTP_403_FORBIDDEN)
        try:
            p = services.start_seat_payment(seller, request.data.get('vehicle') or 'motorcycle')
        except ERRORS as e:
            return _error(e)
        return Response({'payment': services.payment_json(p, request)})


class RemitView(APIView):
    """GET /api/payments/remit/ - what the farmer owes from cash sales and whether cash orders are paused.
    POST - pay it (pay to account)."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        from market import farmer_cod

        seller = _seller_or_403(request)
        if seller is None:
            return Response({'detail': 'Sellers only.'}, status=status.HTTP_403_FORBIDDEN)
        open_p = services._pending_payment(seller=seller, purpose=Payment.Purpose.REMIT)
        from market.models import MarketSettings

        return Response({**farmer_cod.status(seller), 'payment': services.payment_json(open_p, request),
                         'seat_fee': str(MarketSettings.get().delivery_seat_monthly_fee)})

    def post(self, request):
        seller = _seller_or_403(request)
        if seller is None:
            return Response({'detail': 'Sellers only.'}, status=status.HTTP_403_FORBIDDEN)
        try:
            p = services.start_remit_payment(seller)
        except ERRORS as e:
            return _error(e)
        return Response({'payment': services.payment_json(p, request)})


class DisputeInput(serializers.Serializer):
    reason = serializers.ChoiceField(choices=Dispute.Reason.choices)
    details = serializers.CharField(required=False, allow_blank=True, max_length=500)
    photo = serializers.ImageField()

    def validate_photo(self, value):
        return validate_image_upload(value, max_mb=8, field_label='Photo')

    def validate_reason(self, value):
        # Refunds are for real problems with the goods (owner 2026-12-09), not a change of mind.
        if value == Dispute.Reason.OTHER:
            raise serializers.ValidationError(
                'Refunds are for goods that arrived spoiled, damaged, wrong or short. '
                'For anything else, message the farmer.')
        return value


class OrderDisputeView(APIView):
    """POST /api/payments/orders/<id>/dispute/ (multipart: reason, photo, details) — freezes the payout."""
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser]

    def post(self, request, id):
        order = _buyer_order(request, id)
        s = DisputeInput(data=request.data)
        s.is_valid(raise_exception=True)
        try:
            d = services.open_dispute(order, request.user, s.validated_data['reason'], s.validated_data['photo'],
                                      s.validated_data.get('details', ''))
        except services.EscrowError as e:
            return _error(e)
        return Response({
            'id': d.pk, 'status': d.status, 'status_label': d.get_status_display(),
            'message': 'Thank you. The farmer is not paid until BagsakAni checks your report.',
        }, status=status.HTTP_201_CREATED)


@csrf_exempt
@api_view(['POST'])
@authentication_classes([])
@permission_classes([permissions.AllowAny])
@throttle_classes([])
def paymongo_webhook(request):
    """POST /api/payments/webhook/ — PayMongo events. Signed; each event once."""
    raw = request.body
    if not client.verify_signature(raw, request.headers.get('Paymongo-Signature', '')):
        return Response({'detail': 'bad signature'}, status=status.HTTP_401_UNAUTHORIZED)
    try:
        event = json.loads(raw.decode('utf-8'))
    except (ValueError, UnicodeDecodeError):
        return Response({'detail': 'bad body'}, status=status.HTTP_400_BAD_REQUEST)
    result = handle_event(event)
    return Response({'result': result})


def handle_event(event):
    from django.db import IntegrityError, transaction

    data = event.get('data') or {}
    event_id = data.get('id') or ''
    attrs = data.get('attributes') or {}
    kind = attrs.get('type') or ''
    resource = attrs.get('data') or {}
    if not event_id:
        return 'no id'
    try:
        with transaction.atomic():
            row = WebhookEvent.objects.create(event_id=event_id[:80], event_type=kind[:60], payload=event)
    except IntegrityError:
        return 'duplicate'
    result = _apply(kind, resource)
    WebhookEvent.objects.filter(pk=row.pk).update(result=result[:120])
    return result


def _apply(kind, resource):
    r_attrs = resource.get('attributes') or {}
    if kind == 'checkout_session.payment.paid':
        p = Payment.objects.filter(checkout_id=resource.get('id', '')).first()
        if p is None:
            ref = (r_attrs.get('metadata') or {}).get('payment_ref') or r_attrs.get('reference_number')
            p = Payment.objects.filter(reference=ref).first() if ref else None
        if p is None:
            return 'unknown checkout'
        paid = client.paid_payment(resource)
        pa = (paid or {}).get('attributes') or {}
        return services.mark_paid(p, (paid or {}).get('id', ''),
                                  r_attrs.get('payment_method_used') or (pa.get('source') or {}).get('type', ''),
                                  pa.get('amount'))
    if kind == 'payment.paid':
        ref = (r_attrs.get('metadata') or {}).get('payment_ref')
        p = Payment.objects.filter(reference=ref).first() if ref else None
        if p is None:
            return 'ignored'
        return services.mark_paid(p, resource.get('id', ''), (r_attrs.get('source') or {}).get('type', ''),
                                  r_attrs.get('amount'))
    if kind == 'payment.failed':
        return 'noted'  # the buyer can try again on the same page
    if kind.startswith('refund.'):
        return services.apply_refund_event(resource)
    return 'ignored'
