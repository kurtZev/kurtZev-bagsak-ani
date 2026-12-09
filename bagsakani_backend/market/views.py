from decimal import Decimal, InvalidOperation

from django.db import transaction
from django.db.models import Sum
from rest_framework import permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from .commission import split
from .models import BuyerProfile, MarketSettings, SellerBalanceEntry, StarterItem
from .serializers import BalanceEntrySerializer, BuyerProfileSerializer, StarterItemSerializer, StarterUseSerializer


class MarketRulesView(APIView):
    """GET /api/market/rules/ : the numbers the app shows (commission, holds, deposit)."""
    permission_classes = [permissions.AllowAny]

    def get(self, request):
        cfg = MarketSettings.get()
        return Response({
            'seller_commission_percent': str(cfg.seller_commission_percent),
            'rider_commission_percent': str(cfg.rider_commission_percent),
            'hold_default_minutes': cfg.hold_default_minutes,
            'hold_max_hours': cfg.hold_max_hours,
            'no_show_limit': cfg.no_show_limit,
            'preorder_deposit_percent': str(cfg.preorder_deposit_percent),
            'buyer_cancel_forfeit_hours': cfg.buyer_cancel_forfeit_hours,
            'offer_response_minutes': cfg.offer_response_minutes,
            'subscription_required': False,
        })


class CommissionPreviewView(APIView):
    """GET /api/market/commission-preview/?amount=1000 -> {amount, rate, commission, you_receive}"""
    permission_classes = [permissions.AllowAny]

    def get(self, request):
        try:
            amount = Decimal(str(request.query_params.get('amount', '')))
        except (InvalidOperation, ValueError):
            return Response({'detail': 'Enter an amount in pesos.'}, status=status.HTTP_400_BAD_REQUEST)
        if amount < 0 or amount > Decimal('10000000'):
            return Response({'detail': 'Enter an amount in pesos.'}, status=status.HTTP_400_BAD_REQUEST)
        rate, commission, net = split(amount)
        return Response({
            'amount': str(amount.quantize(Decimal('0.01'))),
            'rate': str(rate),
            'commission': str(commission),
            'you_receive': str(net),
            'text': f'Sale ₱{amount:,.2f} · BagsakAni {rate.normalize():f}%: ₱{commission:,.2f} · You receive ₱{net:,.2f}',
        })


class BuyerProfileView(APIView):
    """GET/PUT /api/market/buyer-profile/"""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        return Response(BuyerProfileSerializer(BuyerProfile.for_user(request.user)).data)

    def put(self, request):
        profile = BuyerProfile.for_user(request.user)
        s = BuyerProfileSerializer(profile, data=request.data, partial=True)
        s.is_valid(raise_exception=True)
        s.save()
        return Response(s.data)

    patch = put


class StarterListView(APIView):
    """GET /api/market/starter-list/?buyer_type=CARINDERIA (defaults to the buyer's own type)"""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        buyer_type = request.query_params.get('buyer_type') or BuyerProfile.for_user(request.user).buyer_type
        items = StarterItem.objects.filter(buyer_type=buyer_type, commodity__is_active=True).select_related('commodity')
        return Response({'buyer_type': buyer_type, 'items': StarterItemSerializer(items, many=True).data})


class StarterUseView(APIView):
    """POST /api/market/starter-list/use/ {needed_by, delivery?, items: [{starter_item_id, quantity?}]} -> needs"""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        from matching.models import Need
        from matching.serializers import NeedSerializer

        s = StarterUseSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        profile = BuyerProfile.for_user(request.user)
        from .geo import is_open_municipality

        if not is_open_municipality(profile.psgc_code):
            return Response({'psgc_code': ['BagsakAni is not open in your town yet. We will tell you when it opens.']},
                            status=status.HTTP_400_BAD_REQUEST)
        delivery = s.validated_data.get('delivery') or (
            'PICKUP' if profile.delivery_preference == BuyerProfile.DeliveryPreference.PICKUP else 'DELIVERY')
        created = []
        with transaction.atomic():
            for row in s.validated_data['items']:
                item = StarterItem.objects.filter(pk=row['starter_item_id']).select_related('commodity').first()
                if item is None:
                    continue
                payload = {
                    'commodity': item.commodity.code,
                    'quantity': row.get('quantity') or item.quantity,
                    'unit': item.unit,
                    'frequency': item.frequency,
                    'needed_by': s.validated_data['needed_by'],
                    'delivery': delivery,
                }
                ns = NeedSerializer(data=payload, context={'request': request})
                ns.is_valid(raise_exception=True)
                extra = {}
                if profile.latitude is not None:
                    extra = {'latitude': profile.latitude, 'longitude': profile.longitude, 'address': profile.address}
                if profile.psgc_code:
                    extra['psgc_code'] = profile.psgc_code
                created.append(ns.save(buyer=request.user, **extra))
        return Response({'needs': NeedSerializer(created, many=True).data}, status=status.HTTP_201_CREATED)


class SellerBalanceView(APIView):
    """GET /api/market/balance/ : the farmer's ledger. balance < 0 = owed to BagsakAni."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = getattr(request.user, 'seller_profile', None)
        if seller is None:
            return Response({'balance': '0.00', 'entries': []})
        entries = SellerBalanceEntry.objects.filter(seller=seller).select_related('order')[:100]
        total = SellerBalanceEntry.objects.filter(seller=seller).aggregate(s=Sum('amount'))['s'] or Decimal('0.00')
        return Response({'balance': str(Decimal(total).quantize(Decimal('0.01'))), 'entries': BalanceEntrySerializer(entries, many=True).data})
