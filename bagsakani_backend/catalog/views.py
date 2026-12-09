from django.utils.decorators import method_decorator
from django.views.decorators.cache import cache_control
from rest_framework import generics
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import Commodity
from .serializers import CommoditySerializer
from .units import UNITS

CACHE = cache_control(public=True, max_age=3600)


@method_decorator(CACHE, name='get')
class CommodityListView(generics.ListAPIView):
    """
    GET /api/catalog/commodities/[?sector=CROPS|FISHERIES|LIVESTOCK]

    The whole active catalogue in one unpaginated list (about a hundred rows),
    so the app can cache it and work offline.
    """
    serializer_class = CommoditySerializer
    permission_classes = [AllowAny]
    authentication_classes = []
    pagination_class = None

    def get_queryset(self):
        qs = Commodity.objects.filter(is_active=True).prefetch_related('substitutes')
        sector = (self.request.query_params.get('sector') or '').strip().upper()
        if sector:
            qs = qs.filter(sector=sector)
        return qs


@method_decorator(CACHE, name='get')
class UnitListView(APIView):
    """GET /api/catalog/units/ -> [{code, name_en, name_fil}]"""
    permission_classes = [AllowAny]
    authentication_classes = []

    def get(self, request):
        return Response([{'code': code, 'name_en': l['en'], 'name_fil': l['fil']} for code, l in UNITS.items()])
