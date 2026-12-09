from django.conf import settings
from django.shortcuts import get_object_or_404
from django.utils.decorators import method_decorator
from django.views.decorators.cache import cache_control
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from catalog.models import Commodity

from .areas import AreaError, from_point, resolve_code
from .services import price_summary


def area_from_query(params):
    """
    Area from ?municipality=, ?province= or ?region= (PSGC codes) or ?lat=&lng=.
    Returns (area or None, error message or None).
    """
    for key in ('municipality', 'province', 'region'):
        code = (params.get(key) or '').strip()
        if code:
            try:
                return resolve_code(code), None
            except AreaError as exc:
                return None, str(exc)
    lat, lng = params.get('lat'), params.get('lng')
    if lat or lng:
        try:
            area = from_point(float(lat), float(lng))
        except (TypeError, ValueError):
            return None, 'lat and lng must be numbers.'
        if area is None:
            return None, 'That location could not be matched to a town; send ?municipality=<PSGC code>.'
        return area, None
    # No place sent: BagsakAni's own market (Iloilo), so the price guide always
    # has a market price to split the gap with. Empty setting = no default.
    default = getattr(settings, 'PRICES_DEFAULT_AREA_CODE', '')
    if default:
        try:
            return resolve_code(default), None
        except AreaError:
            pass
    return None, None


@method_decorator(cache_control(public=True, max_age=900), name='get')
class CommodityPriceView(APIView):
    """
    GET /api/prices/<commodity_code>/?municipality=<PSGC>   (or province= / region= / lat=&lng=)

    {commodity, area, retail, farmgate, marketplace, suggested_farm_price, ceiling, stale}
    Each price names its level (MUNICIPALITY / PROVINCE / REGION / NATIONAL),
    publisher, date and a ready-to-show label. Without a location, retail is
    null and `regional_retail` lists the latest DA price of every region.
    """
    permission_classes = [AllowAny]
    authentication_classes = []

    def get(self, request, code):
        commodity = get_object_or_404(Commodity, code=code, is_active=True)
        area, error = area_from_query(request.query_params)
        if error:
            return Response({'detail': error}, status=400)
        return Response(price_summary(commodity, area))
