from django.shortcuts import get_object_or_404
from django.utils.decorators import method_decorator
from django.views.decorators.cache import cache_control
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from catalog.models import Commodity

from .services import price_summary


@method_decorator(cache_control(public=True, max_age=900), name='get')
class CommodityPriceView(APIView):
    """
    GET /api/prices/<commodity_code>/[?area=Iloilo]

    {commodity, da_retail, farmgate, suggested_farm_price, ceiling, stale}
    `area` (province or town) includes a ceiling/price freeze declared there.
    """
    permission_classes = [AllowAny]
    authentication_classes = []

    def get(self, request, code):
        commodity = get_object_or_404(Commodity, code=code, is_active=True)
        area = (request.query_params.get('area') or '').strip()
        return Response(price_summary(commodity, areas=(area,) if area else ()))
