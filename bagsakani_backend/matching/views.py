from django.shortcuts import get_object_or_404
from rest_framework import generics, permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from products.models import Product

from .models import MatchOffer, Need
from .serializers import DecideSerializer, NeedSerializer, OfferForSellerSerializer
from .services import demand, needs as need_actions
from .services.matcher import OfferStateError, accept_offer, decline_offer, run_for_need


def _seller(user):
    from sellers.models import SellerProfile

    try:
        return user.seller_profile
    except SellerProfile.DoesNotExist:
        return None


class NeedListCreateView(generics.ListCreateAPIView):
    """GET/POST /api/matching/needs/   ?status=OPEN&live=1"""
    serializer_class = NeedSerializer
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = None

    def get_queryset(self):
        qs = Need.objects.filter(buyer=self.request.user).select_related('commodity')
        if self.request.query_params.get('live') in ('1', 'true'):
            qs = qs.filter(status__in=Need.LIVE_STATUSES)
        st = self.request.query_params.get('status')
        if st:
            qs = qs.filter(status=st)
        return qs.order_by('-created_at')

    def perform_create(self, serializer):
        from rest_framework.exceptions import ValidationError

        from market import geo
        from market.models import BuyerProfile

        data = {}
        profile = BuyerProfile.objects.filter(user=self.request.user).first()
        if serializer.validated_data.get('latitude') is None and profile and profile.latitude is not None:
            data = {'latitude': profile.latitude, 'longitude': profile.longitude,
                    'address': serializer.validated_data.get('address') or profile.address}
        if not serializer.validated_data.get('psgc_code') and profile and profile.psgc_code:
            data['psgc_code'] = profile.psgc_code
        code = serializer.validated_data.get('psgc_code') or data.get('psgc_code', '')
        if not geo.is_open_municipality(code):
            raise ValidationError({'psgc_code': 'BagsakAni is not open in your town yet. We will tell you when it opens.'})
        serializer.save(buyer=self.request.user, **data)


class NeedDetailView(generics.RetrieveAPIView):
    serializer_class = NeedSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_queryset(self):
        return Need.objects.filter(buyer=self.request.user)

    def get_object(self):
        need = super().get_object()
        if need.is_live:
            run_for_need(need)   # lazily expire stale offers and try again
            need.refresh_from_db()
        return need


class NeedDecideView(APIView):
    """POST /api/matching/needs/<id>/decide/ {choice, + checkout fields when taking}"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        need = get_object_or_404(Need, pk=id, buyer=request.user)
        s = DecideSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        try:
            need, order = need_actions.decide(need, s.validated_data['choice'], s.validated_data)
        except need_actions.NeedActionError as e:
            return Response({'detail': e.message, 'field': e.field}, status=status.HTTP_409_CONFLICT)
        body = {
            'need': NeedSerializer(need, context={'request': request}).data,
            'order_id': order.pk if order else None,
            'order_number': order.order_number if order else None,
        }
        if order is not None and order.status == order.Status.TO_PAY:
            from orders.views import OrderListCreateView

            body['payment'] = OrderListCreateView._start_payment(order)
        return Response(body)


class NeedCancelView(APIView):
    """POST /api/matching/needs/<id>/cancel/ {stop_series: bool}"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        need = get_object_or_404(Need, pk=id, buyer=request.user)
        stop = str(request.data.get('stop_series', '')).lower() in ('1', 'true', 'yes')
        need = need_actions.cancel(need, stop_series=stop)
        return Response(NeedSerializer(need, context={'request': request}).data)


class SellerOfferListView(generics.ListAPIView):
    """GET /api/matching/offers/?status=OFFERED  (the farmer's match requests)"""
    serializer_class = OfferForSellerSerializer
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = None

    def get_queryset(self):
        seller = _seller(self.request.user)
        if seller is None:
            return MatchOffer.objects.none()
        qs = MatchOffer.objects.filter(seller=seller).select_related('product__commodity', 'need__buyer')
        st = self.request.query_params.get('status')
        if st:
            qs = qs.filter(status=st)
        return qs.order_by('-created_at')


class _OfferAnswerView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def _offer(self, request, id):
        seller = _seller(request.user)
        return get_object_or_404(MatchOffer, pk=id, seller=seller) if seller else None


class OfferAcceptView(_OfferAnswerView):
    """POST /api/matching/offers/<id>/accept/"""

    def post(self, request, id):
        offer = self._offer(request, id)
        if offer is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            offer = accept_offer(offer)
        except OfferStateError as e:
            return Response({'detail': str(e)}, status=status.HTTP_409_CONFLICT)
        return Response(OfferForSellerSerializer(offer).data)


class OfferDeclineView(_OfferAnswerView):
    """POST /api/matching/offers/<id>/decline/ {reason}"""

    def post(self, request, id):
        offer = self._offer(request, id)
        if offer is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            offer = decline_offer(offer, request.data.get('reason', ''))
        except OfferStateError as e:
            return Response({'detail': str(e)}, status=status.HTTP_409_CONFLICT)
        return Response(OfferForSellerSerializer(offer).data)


class DemandNearMeView(APIView):
    """GET /api/matching/demand/?radius_km=15&days=7  (farmer)"""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = _seller(request.user)
        if seller is None:
            return Response({'results': []})
        try:
            days = max(1, min(30, int(request.query_params.get('days', 7))))
        except ValueError:
            days = 7
        radius = request.query_params.get('radius_km')
        scope = request.query_params.get('scope', 'near')
        if scope not in ('near', 'municipality', 'province'):
            scope = 'near'
        return Response({'scope': scope, 'results': demand.open_demand_near(seller, radius, days, scope=scope)})


class WhereToSellView(APIView):
    """GET /api/matching/products/<id>/where-to-sell/  (farmer, own listing)"""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, id):
        seller = _seller(request.user)
        product = get_object_or_404(Product, pk=id, seller=seller) if seller else None
        if product is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        return Response({'results': demand.where_to_sell(product)})
