from django.shortcuts import get_object_or_404
from rest_framework import generics, permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from products.models import Product

from . import services
from .models import Hold, PreOrder
from .serializers import (
    CheckoutSerializer, HoldCreateSerializer, HoldSerializer, PreOrderCreateSerializer, PreOrderSerializer,
    SellerPreOrderSerializer,
)


def _err(e):
    code = status.HTTP_402_PAYMENT_REQUIRED if e.code == 'payment_required' else status.HTTP_409_CONFLICT
    return Response({'detail': e.message, 'field': e.field, 'code': e.code}, status=code)


def _seller(user):
    return getattr(user, 'seller_profile', None) if hasattr(user, 'seller_profile') else None


class HoldListCreateView(APIView):
    """
    GET /api/reservations/holds/ (mine) · POST {product_id, quantity, pickup_at?}
    When the buyer's trust level asks for a deposit the new hold is
    AWAITING_DEPOSIT and the answer carries ``payment`` (the PayMongo page).
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        services.release_expired_holds(buyer=request.user)
        holds = Hold.objects.filter(buyer=request.user).select_related('product__seller')[:100]
        return Response(HoldSerializer(holds, many=True).data)

    def post(self, request):
        s = HoldCreateSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        if not Product.objects.filter(pk=s.validated_data['product_id']).exists():
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            hold = services.create_hold(request.user, s.validated_data['product_id'], s.validated_data['quantity'],
                                        s.validated_data.get('pickup_at'))
        except services.ReservationError as e:
            return _err(e)
        data = HoldSerializer(hold).data
        if hold.status == Hold.Status.AWAITING_DEPOSIT:
            from escrow import client
            from escrow.services import EscrowError, ensure_hold_checkout, payment_json

            try:
                data['payment'] = payment_json(ensure_hold_checkout(hold))
            except (client.PaymentUnavailable, client.PaymentError, EscrowError) as e:
                data['payment'] = {'status': 'NOT_STARTED', 'checkout_url': '',
                                   'detail': getattr(e, 'message', 'Could not open the payment page.'),
                                   'retry_url': f'/api/payments/holds/{hold.pk}/checkout/'}
        return Response(data, status=status.HTTP_201_CREATED)


class HoldCancelView(APIView):
    """POST /api/reservations/holds/<id>/cancel/ (buyer)"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        hold = get_object_or_404(Hold, pk=id, buyer=request.user)
        try:
            hold = services.cancel_hold(hold)
        except services.ReservationError as e:
            return _err(e)
        return Response(HoldSerializer(hold).data)


class HoldCheckoutView(APIView):
    """POST /api/reservations/holds/<id>/checkout/ {checkout fields} (buyer) -> order"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        hold = get_object_or_404(Hold, pk=id, buyer=request.user)
        s = CheckoutSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        try:
            hold = services.checkout_hold(hold, s.to_checkout())
        except services.ReservationError as e:
            return _err(e)
        return Response(HoldSerializer(hold).data)


class SellerHoldListView(APIView):
    """GET /api/reservations/seller/holds/ (farmer: reservations on my products)"""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = _seller(request.user)
        if seller is None:
            return Response([])
        services.release_expired_holds()
        holds = Hold.objects.filter(product__seller=seller).select_related('product__seller')[:200]
        return Response(HoldSerializer(holds, many=True).data)


class _SellerHoldAction(APIView):
    permission_classes = [permissions.IsAuthenticated]
    action = None

    def post(self, request, id):
        seller = _seller(request.user)
        hold = get_object_or_404(Hold, pk=id, product__seller=seller) if seller else None
        if hold is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            hold = type(self).action(hold)
        except services.ReservationError as e:
            return _err(e)
        return Response(HoldSerializer(hold).data)


class SellerHoldPickedUpView(_SellerHoldAction):
    """POST /api/reservations/seller/holds/<id>/picked-up/  (buyer came and paid cash)"""
    action = staticmethod(services.seller_picked_up)


class SellerHoldNoShowView(_SellerHoldAction):
    """POST /api/reservations/seller/holds/<id>/no-show/"""
    action = staticmethod(services.mark_no_show)


class PreOrderListCreateView(APIView):
    """GET /api/reservations/preorders/ (mine) · POST {product_id, quantity, payment_reference?, checkout fields}"""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        rows = PreOrder.objects.filter(buyer=request.user).select_related('product__seller', 'order')[:100]
        return Response(PreOrderSerializer(rows, many=True).data)

    def post(self, request):
        s = PreOrderCreateSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        if not Product.objects.filter(pk=s.validated_data['product_id']).exists():
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            p = services.create_preorder(request.user, s.validated_data['product_id'], s.validated_data['quantity'],
                                         s.to_checkout(), s.validated_data.get('payment_reference', ''))
        except services.ReservationError as e:
            return _err(e)
        data = PreOrderSerializer(p).data
        if p.status == PreOrder.Status.DEPOSIT_PENDING and not p.payment_reference:
            # Online deposit when it is on; otherwise the old GCash reference + staff check.
            from escrow import client
            from escrow.services import EscrowError, ensure_preorder_checkout, online_available, payment_json

            if online_available():
                try:
                    data['payment'] = payment_json(ensure_preorder_checkout(p))
                except (client.PaymentUnavailable, client.PaymentError, EscrowError) as e:
                    data['payment'] = {'status': 'NOT_STARTED', 'checkout_url': '',
                                       'detail': getattr(e, 'message', 'Could not open the payment page.'),
                                       'retry_url': f'/api/payments/preorders/{p.pk}/checkout/'}
        return Response(data, status=status.HTTP_201_CREATED)


class PreOrderPayView(APIView):
    """POST /api/reservations/preorders/<id>/pay/ {payment_reference}"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        p = get_object_or_404(PreOrder, pk=id, buyer=request.user)
        try:
            p = services.submit_deposit_payment(p, request.data.get('payment_reference', ''))
        except services.ReservationError as e:
            return _err(e)
        return Response(PreOrderSerializer(p).data)


class PreOrderCancelView(APIView):
    """POST /api/reservations/preorders/<id>/cancel/"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        p = get_object_or_404(PreOrder, pk=id, buyer=request.user)
        try:
            p = services.buyer_cancel_preorder(p)
        except services.ReservationError as e:
            return _err(e)
        return Response(PreOrderSerializer(p).data)


class PreOrderVerifyDepositView(APIView):
    """POST /api/reservations/preorders/<id>/verify-deposit/  (staff only)"""
    permission_classes = [permissions.IsAdminUser]

    def post(self, request, id):
        p = get_object_or_404(PreOrder, pk=id)
        try:
            p = services.verify_deposit(p, request.user)
        except services.ReservationError as e:
            return _err(e)
        return Response(PreOrderSerializer(p).data)


class SellerPreOrderListView(APIView):
    """GET /api/reservations/seller/preorders/?product=<id>"""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = _seller(request.user)
        if seller is None:
            return Response([])
        rows = PreOrder.objects.filter(product__seller=seller).select_related('product__seller', 'order')
        if request.query_params.get('product'):
            rows = rows.filter(product_id=request.query_params['product'])
        return Response(SellerPreOrderSerializer(rows[:200], many=True).data)


class HarvestConfirmView(APIView):
    """POST /api/reservations/harvest/<product_id>/confirm/ {actual_quantity}  (farmer)"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, product_id):
        seller = _seller(request.user)
        product = get_object_or_404(Product, pk=product_id, seller=seller) if seller else None
        if product is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            outcome = services.confirm_harvest(product, request.data.get('actual_quantity', ''))
        except services.ReservationError as e:
            return _err(e)
        except Exception as e:  # bad number
            from decimal import InvalidOperation
            if isinstance(e, InvalidOperation):
                return Response({'detail': 'Enter how much you harvested.'}, status=status.HTTP_400_BAD_REQUEST)
            raise
        rows = PreOrder.objects.filter(product=product, expected_harvest_date=outcome.expected_harvest_date)
        return Response({'result': outcome.result, 'actual_quantity': str(outcome.actual_quantity),
                         'preorders': SellerPreOrderSerializer(rows, many=True).data})


class HarvestFailView(APIView):
    """POST /api/reservations/harvest/<product_id>/fail/ {note?}  (farmer)"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, product_id):
        seller = _seller(request.user)
        product = get_object_or_404(Product, pk=product_id, seller=seller) if seller else None
        if product is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            outcome = services.farmer_cannot_deliver(product, request.data.get('note', ''))
        except services.ReservationError as e:
            return _err(e)
        rows = PreOrder.objects.filter(product=product, expected_harvest_date=outcome.expected_harvest_date)
        return Response({'result': outcome.result, 'preorders': SellerPreOrderSerializer(rows, many=True).data})
