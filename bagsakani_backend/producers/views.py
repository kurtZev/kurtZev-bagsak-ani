from rest_framework import generics, status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from . import services
from .models import Barangay, Municipality, Province, Region
from .serializers import (
    BarangaySerializer,
    MunicipalitySerializer,
    ProvinceSerializer,
    RegionSerializer,
    ProducerVerificationCreateSerializer,
    status_payload,
)


class RegionListView(generics.ListAPIView):
    """GET /api/producers/regions/ : all PSGC regions."""
    permission_classes = [AllowAny]
    serializer_class = RegionSerializer
    pagination_class = None
    queryset = Region.objects.all()


class ProvinceListView(generics.ListAPIView):
    """GET /api/producers/provinces/?region=<id> : PSGC provinces."""
    permission_classes = [AllowAny]
    serializer_class = ProvinceSerializer
    pagination_class = None

    def get_queryset(self):
        qs = Province.objects.all()
        region = self.request.query_params.get('region')
        if region and region.isdigit():
            qs = qs.filter(region_id=region)
        return qs


class MunicipalityListView(generics.ListAPIView):
    """
    GET /api/producers/municipalities/ : towns OPEN for producers.
    Filters: ?province_id=, ?region_id=, ?q= (name), ?province=<name> (older app builds).
    ?all=1 lists closed towns too (for buyer addresses / pickers).
    """
    permission_classes = [AllowAny]
    serializer_class = MunicipalitySerializer
    pagination_class = None

    def get_queryset(self):
        p = self.request.query_params
        qs = Municipality.objects.exclude(psgc_code='')
        if p.get('all') != '1':
            qs = qs.filter(is_active=True)
        if (p.get('province_id') or '').isdigit():
            qs = qs.filter(psgc_province_id=p['province_id'])
        if (p.get('region_id') or '').isdigit():
            qs = qs.filter(psgc_region_id=p['region_id'])
        if p.get('province'):
            qs = qs.filter(province__iexact=p['province'])
        if p.get('q'):
            qs = qs.filter(name__icontains=p['q'].strip())
        if p.get('all') == '1' and not any(p.get(k) for k in ('province_id', 'region_id', 'province', 'q')):
            return qs.none()  # 1,600+ towns: ask for an area or a search first
        return qs.order_by('province', 'name')


class BarangayListView(generics.ListAPIView):
    """GET /api/producers/barangays/?municipality=<id>[&q=] : PSGC barangays of one town."""
    permission_classes = [AllowAny]
    serializer_class = BarangaySerializer
    pagination_class = None

    def get_queryset(self):
        town = self.request.query_params.get('municipality') or ''
        if not town.isdigit():
            return Barangay.objects.none()
        qs = Barangay.objects.filter(municipality_id=town)
        q = (self.request.query_params.get('q') or '').strip()
        if q:
            qs = qs.filter(name__icontains=q)
        return qs.order_by('name')


class MyVerificationView(APIView):
    """
    GET  /api/producers/verification/ : my status + latest case.
    POST /api/producers/verification/ : send papers (multipart).
    """
    permission_classes = [IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser, JSONParser]

    def get(self, request):
        return Response(status_payload(request.user))

    def post(self, request):
        seller = getattr(request.user, 'seller_profile', None)
        if seller is None:
            return Response(
                {'detail': 'Open your farm store first (Sell > Start selling), then send your papers.',
                 'code': 'NO_SELLER_PROFILE'},
                status=status.HTTP_409_CONFLICT,
            )
        if seller.status == seller.Status.CLOSED:
            return Response({'detail': 'This store is closed.', 'code': 'STORE_CLOSED'}, status=status.HTTP_409_CONFLICT)
        serializer = ProducerVerificationCreateSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            services.submit(request.user, seller, serializer.validated_data)
        except services.InvalidAction as exc:
            return Response({'detail': str(exc), 'code': 'ALREADY_SUBMITTED'}, status=status.HTTP_409_CONFLICT)
        return Response(status_payload(request.user), status=status.HTTP_201_CREATED)


class VerificationStatusView(APIView):
    """GET /api/producers/status/ : same payload as GET verification/ (slim alias for polling)."""
    permission_classes = [IsAuthenticated]

    def get(self, request):
        return Response(status_payload(request.user))


HOW_TO_REGISTER = {
    'en': {
        'title': 'How to get your RSBSA or FishR number',
        'steps': [
            'Go to your Municipal Agriculture Office (MAO) at the town hall.',
            'Say you want to register in RSBSA (farmers and livestock raisers) or FishR (fisherfolk).',
            'Bring one valid ID and a 2x2 photo. Some offices also ask for a barangay certification '
            'or proof of the land you farm (tax declaration, lease, or a letter from the owner).',
            'Fill in the form; the office staff can help you.',
            'Registration is free.',
            'When you get your number, open BagsakAni and send it in Sell > Get verified.',
        ],
        'note': 'Requirements can differ per town. Ask your MAO.',
    },
    'fil': {
        'title': 'Paano makakuha ng RSBSA o FishR number',
        'steps': [
            'Pumunta sa Municipal Agriculture Office (MAO) sa munisipyo.',
            'Sabihin na gusto mong magparehistro sa RSBSA (magsasaka at nag-aalaga ng hayop) o FishR (mangingisda).',
            'Magdala ng isang valid ID at 2x2 na litrato. May mga opisina na humihingi rin ng barangay '
            'certification o patunay ng lupang sinasaka mo.',
            'Sagutan ang form; tutulungan ka ng mga tauhan.',
            'Libre ang pagpaparehistro.',
            'Kapag may number ka na, buksan ang BagsakAni at ipadala ito sa Magbenta > Magpa-verify.',
        ],
        'note': 'Maaaring magkaiba ang hinihingi sa bawat bayan. Magtanong sa iyong MAO.',
    },
}


class HowToRegisterView(APIView):
    """GET /api/producers/how-to-register/?lang=en|fil"""
    permission_classes = [AllowAny]

    def get(self, request):
        lang = request.query_params.get('lang', 'en')
        return Response(HOW_TO_REGISTER.get(lang, HOW_TO_REGISTER['en']))


class AssistedStoreView(APIView):
    """
    GET  /api/producers/assisted/<code>/          : the store the MAO started (farmer, signed in)
    POST /api/producers/assisted/<code>/confirm/  : "Yes, this is my store" -> made under this account
    """
    permission_classes = [IsAuthenticated]
    throttle_scope = 'sales_record'

    def get(self, request, code):
        from . import assisted

        try:
            return Response(assisted.preview(assisted.find(code)))
        except assisted.AssistedError as e:
            return Response({'detail': str(e)}, status=e.status)

    def post(self, request, code):
        from . import assisted

        try:
            store = assisted.confirm(code, request.user)
        except assisted.AssistedError as e:
            return Response({'detail': str(e)}, status=e.status)
        return Response({**assisted.preview(store), 'seller_id': store.seller_id,
                         'seller_status': store.seller.status if store.seller else None})
