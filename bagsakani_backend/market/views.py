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
            'suki_commission_percent': str(cfg.suki_commission_percent),
            'suki_min_completed_orders': cfg.suki_min_completed_orders,
            'hold_default_minutes': cfg.hold_default_minutes,
            'hold_max_hours': cfg.hold_max_hours,
            'no_show_limit': cfg.no_show_limit,
            'preorder_deposit_percent': str(cfg.preorder_deposit_percent),
            'buyer_cancel_forfeit_hours': cfg.buyer_cancel_forfeit_hours,
            'offer_response_minutes': cfg.offer_response_minutes,
            'subscription_required': False,
        })


def _int_param(request, name):
    try:
        return int(request.query_params.get(name, ''))
    except (TypeError, ValueError):
        return None


class CommissionPreviewView(APIView):
    """
    GET /api/market/commission-preview/?amount=1000 -> {amount, rate, commission, you_receive, suki}

    With ``buyer_id`` (a signed-in farmer asking about one buyer) or
    ``seller_id`` (a signed-in buyer asking about one farm) the suki rate is
    used when that pair is suki. Anyone else gets the normal rate.
    """
    permission_classes = [permissions.AllowAny]

    def _rate(self, request):
        from accounts.models import User
        from sellers.models import SellerProfile

        from .suki import rate_for

        user = request.user if request.user and request.user.is_authenticated else None
        if user is None:
            return None, False
        buyer_id = _int_param(request, 'buyer_id')
        own_shop = getattr(user, 'seller_profile', None)
        if buyer_id is not None and own_shop is not None:
            buyer = User.objects.filter(pk=buyer_id).first()
            return rate_for(buyer, own_shop) if buyer else (None, False)
        seller_id = _int_param(request, 'seller_id')
        if seller_id is not None:
            seller = SellerProfile.objects.filter(pk=seller_id).first()
            return rate_for(user, seller) if seller else (None, False)
        return None, False

    def get(self, request):
        try:
            amount = Decimal(str(request.query_params.get('amount', '')))
        except (InvalidOperation, ValueError):
            return Response({'detail': 'Enter an amount in pesos.'}, status=status.HTTP_400_BAD_REQUEST)
        if amount < 0 or amount > Decimal('10000000'):
            return Response({'detail': 'Enter an amount in pesos.'}, status=status.HTTP_400_BAD_REQUEST)
        rate, suki = self._rate(request)
        rate, commission, net = split(amount, rate)
        return Response({
            'amount': str(amount.quantize(Decimal('0.01'))),
            'rate': str(rate),
            'commission': str(commission),
            'you_receive': str(net),
            'suki': suki,
            'text': (f'Sale ₱{amount:,.2f} · BagsakAni {rate.normalize():f}%{" (suki)" if suki else ""}: '
                     f'₱{commission:,.2f} · You receive ₱{net:,.2f}'),
        })


class SukiStatusView(APIView):
    """
    GET /api/market/suki/?seller_id=12 : is the signed-in buyer this farm's suki?
    {is_suki, completed_orders, orders_needed, orders_to_go, suki_rate, normal_rate}
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        from sellers.models import SellerProfile

        from .suki import status as suki_status

        seller_id = _int_param(request, 'seller_id')
        seller = SellerProfile.objects.filter(pk=seller_id).first() if seller_id is not None else None
        if seller is None:
            return Response({'detail': 'Choose a farm.'}, status=status.HTTP_400_BAD_REQUEST)
        return Response(suki_status(request.user, seller))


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


class RecommendedProductsView(APIView):
    """GET /api/market/recommended/ — personalized products based on BuyerProfile."""
    permission_classes = [permissions.IsAuthenticated]

    _KEYWORDS = {
        'vegetables': ('vegetable', 'gulay', 'tomato', 'eggplant', 'okra', 'squash', 'onion', 'garlic', 'leafy', 'crops'),
        'fruits': ('fruit', 'mango', 'banana', 'papaya', 'calamansi', 'watermelon', 'pineapple'),
        'live_animals': ('live', 'hog', 'pig', 'piglet', 'chicken', 'goat', 'cattle', 'duck', 'livestock'),
        'fish': ('fish', 'bangus', 'tilapia', 'seafood', 'shrimp', 'crab', 'squid', 'fisheries'),
        'rice_grains': ('rice', 'palay', 'corn', 'grain', 'grains', 'monggo', 'beans'),
        'eggs_dairy': ('egg', 'eggs', 'milk', 'dairy', 'salted egg'),
    }
    _BULK_UNITS = frozenset({'sako', 'crate', 'kaing', 'banyera', 'tray'})

    def get(self, request):
        from products.models import Product
        from products.serializers import ProductSerializer
        from products.services.visibility import fresh_and_allowed

        profile = BuyerProfile.for_user(request.user)
        prefs = [str(x).strip().lower() for x in (profile.preferred_categories or []) if x]
        wants_bulk = profile.buying_style == BuyerProfile.BuyingStyle.BULK or profile.is_bulk_buyer

        qs = (
            fresh_and_allowed(Product.objects.filter(is_available=True))
            .exclude(seller__user=request.user)
            .select_related('seller', 'category', 'commodity')
            .prefetch_related('images', 'bulk_prices')[:80]
        )

        scored = []
        for p in qs:
            score = 0
            haystack = ' '.join([
                p.name or '',
                getattr(p.category, 'name', '') or '',
                getattr(p.commodity, 'name', '') or '',
                getattr(p.commodity, 'group', '') or '',
                getattr(p.commodity, 'sector', '') or '',
            ]).lower()
            for pref in prefs:
                kws = self._KEYWORDS.get(pref, (pref,))
                if any(k in haystack for k in kws):
                    score += 10
            if wants_bulk and ((p.unit or '').lower() in self._BULK_UNITS or p.bulk_prices.exists()):
                score += 5
            if p.bagsak_price is not None:
                score += 2
            scored.append((score, p.id, p))

        scored.sort(key=lambda row: (-row[0], -row[1]))
        top = [row[2] for row in scored[:12]]
        return Response({
            'buyer_type': profile.buyer_type,
            'buyer_type_display': profile.get_buyer_type_display(),
            'preferred_categories': profile.preferred_categories or [],
            'buying_style': profile.buying_style,
            'onboarding_completed': profile.onboarding_completed,
            'results': ProductSerializer(top, many=True, context={'request': request}).data,
        })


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
        # Online sales BagsakAni still holds until the buyer has the goods.
        from escrow.models import OrderEscrow
        from orders.models import OrderItem

        held = OrderItem.objects.filter(
            seller=seller, order__escrow__state=OrderEscrow.State.PAID_HELD, order__payment_method='ONLINE',
        ).aggregate(s=Sum('seller_net'))['s'] or Decimal('0.00')
        from .sellers import is_paused

        return Response({
            'balance': str(Decimal(total).quantize(Decimal('0.01'))),
            'held': str(Decimal(held).quantize(Decimal('0.01'))),
            'listings_paused': is_paused(seller),
            'entries': BalanceEntrySerializer(entries, many=True).data,
        })


class TrustView(APIView):
    """GET /api/market/trust/ : what this buyer may do without paying first, in plain words."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        from .trust import summary

        return Response(summary(request.user))


class SellerOrderNoShowView(APIView):
    """POST /api/market/orders/<id>/no-show/ {note?} : the farmer waited at pickup / meet-up; nobody came."""
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, id):
        from django.shortcuts import get_object_or_404

        from orders.models import Order

        from .noshow import NoShowError, seller_marks_no_show

        seller = getattr(request.user, 'seller_profile', None)
        if seller is None:
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        order = get_object_or_404(Order, pk=id)
        try:
            seller_marks_no_show(order, seller, str(request.data.get('note', ''))[:200])
        except NoShowError as e:
            return Response({'detail': e.message}, status=e.status)
        order.refresh_from_db()
        return Response({'order_id': order.pk, 'status': order.status, 'cancelled_by': order.cancelled_by,
                         'message': 'Noted. The goods are back in your stock.'})


class SellerTaxProfileView(APIView):
    """
    GET   /api/market/tax-profile/
    PATCH /api/market/tax-profile/ (multipart or JSON: tin, bir_2303, sworn_declaration, sworn_declaration_year)
    """
    permission_classes = [permissions.IsAuthenticated]

    def _serialize(self, profile, request):
        def _url(f):
            if not f:
                return ''
            return request.build_absolute_uri(f.url) if request else f.url

        from django.utils import timezone
        from .withholding import MANILA

        year = timezone.now().astimezone(MANILA).year
        return {
            'tin': profile.tin,
            'bir_2303_url': _url(profile.bir_2303),
            'sworn_declaration_url': _url(profile.sworn_declaration),
            'sworn_declaration_year': profile.sworn_declaration_year,
            'exempt_this_year': profile.is_exempt_for_year(year),
            'withholding_enabled': MarketSettings.get().withholding_enabled,
        }

    def get(self, request):
        from .models import SellerTaxProfile

        seller = getattr(request.user, 'seller_profile', None)
        if seller is None:
            return Response({'detail': 'Only sellers have a tax profile.'}, status=status.HTTP_403_FORBIDDEN)
        profile, _ = SellerTaxProfile.objects.get_or_create(seller=seller)
        return Response(self._serialize(profile, request))

    def patch(self, request):
        from .models import SellerTaxProfile

        seller = getattr(request.user, 'seller_profile', None)
        if seller is None:
            return Response({'detail': 'Only sellers have a tax profile.'}, status=status.HTTP_403_FORBIDDEN)
        profile, _ = SellerTaxProfile.objects.get_or_create(seller=seller)
        if 'tin' in request.data:
            profile.tin = str(request.data.get('tin') or '').strip()[:32]
        if 'bir_2303' in request.FILES:
            profile.bir_2303 = request.FILES['bir_2303']
        if 'sworn_declaration' in request.FILES:
            profile.sworn_declaration = request.FILES['sworn_declaration']
        if 'sworn_declaration_year' in request.data:
            raw_yr = request.data.get('sworn_declaration_year')
            if raw_yr in (None, ''):
                profile.sworn_declaration_year = None
            else:
                try:
                    yr = int(raw_yr)
                    if yr < 2020 or yr > 2100:
                        raise ValueError()
                    profile.sworn_declaration_year = yr
                except ValueError:
                    return Response({'detail': 'Enter a valid calendar year.'}, status=status.HTTP_400_BAD_REQUEST)
        profile.save()
        return Response(self._serialize(profile, request))


class QuarterlyWithholdingView(APIView):
    """
    GET /api/market/withholding/quarterly/?year=2026&quarter=4
    GET /api/market/withholding/quarterly/?year=2026&quarter=4&fmt=csv
    Staff only. Per-seller summary for BIR Form 2307.
    """
    permission_classes = [permissions.IsAdminUser]

    def get(self, request):
        from django.http import HttpResponse
        from django.utils import timezone
        from .withholding import MANILA, quarterly_csv, quarterly_summary

        now = timezone.now().astimezone(MANILA)
        default_q = (now.month - 1) // 3 + 1
        try:
            year = int(request.query_params.get('year', now.year))
            quarter = int(request.query_params.get('quarter', default_q))
            summary = quarterly_summary(year, quarter)
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)

        if (request.query_params.get('fmt') or '').lower() == 'csv':
            resp = HttpResponse(quarterly_csv(summary), content_type='text/csv; charset=utf-8')
            resp['Content-Disposition'] = f'attachment; filename="bir-2307-summary-{year}-Q{quarter}.csv"'
            return resp
        return Response(summary)


class PickupPointsListView(APIView):
    """GET /api/market/pickup-points/?municipality=&psgc_code= : active barangay halls & sari-sari pickup points."""
    permission_classes = [permissions.AllowAny]

    def get(self, request):
        from .models import PickupPoint

        qs = PickupPoint.objects.filter(is_active=True)
        mun = (request.query_params.get('municipality') or '').strip()
        if mun:
            qs = qs.filter(municipality__icontains=mun)
        psgc = (request.query_params.get('psgc_code') or '').strip()
        if psgc:
            qs = qs.filter(psgc_code=psgc)
        return Response([
            {
                'id': p.pk,
                'name': p.name,
                'kind': p.kind,
                'address': p.address,
                'barangay': p.barangay,
                'municipality': p.municipality,
                'psgc_code': p.psgc_code,
                'latitude': float(p.latitude) if p.latitude is not None else None,
                'longitude': float(p.longitude) if p.longitude is not None else None,
                'fee_per_parcel': str(p.fee_per_parcel),
                'schedule_label': p.schedule_label,
            }
            for p in qs[:100]
        ])


class FeaturedStoresView(APIView):
    """GET /api/market/featured-stores/ : currently active boosted stores."""
    permission_classes = [permissions.AllowAny]

    def get(self, request):
        from .profit_levers import active_featured_boosts

        boosts = active_featured_boosts()
        return Response([
            {
                'boost_id': b.pk,
                'seller_id': b.seller_id,
                'shop_name': b.seller.shop_name,
                'priority': b.priority,
                'ends_at': b.ends_at.isoformat(),
            }
            for b in boosts[:50]
        ])
