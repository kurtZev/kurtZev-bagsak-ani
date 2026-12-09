from rest_framework import generics, status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from . import services
from .models import Municipality
from .serializers import (
    MunicipalitySerializer,
    ProducerVerificationCreateSerializer,
    status_payload,
)


class MunicipalityListView(generics.ListAPIView):
    """GET /api/producers/municipalities/ : towns open for producers."""
    permission_classes = [AllowAny]
    serializer_class = MunicipalitySerializer
    pagination_class = None

    def get_queryset(self):
        qs = Municipality.objects.filter(is_active=True)
        province = self.request.query_params.get('province')
        if province:
            qs = qs.filter(province__iexact=province)
        return qs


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
