"""GET /api/smartpath-income/?month=YYYY-MM with header X-Income-Key.

Only SmartPath Ops calls it, with the key the owner set (Cloudflare secret
SMARTPATH_INCOME_KEY, from SmartPath Ops' tool/set_income_keys.sh). No key
set here = every call refused.
"""
import hmac
import os

from django.conf import settings
from django.http import JsonResponse
from django.views.decorators.http import require_GET

from . import report


def _key():
    return getattr(settings, 'SMARTPATH_INCOME_KEY', '') or os.getenv('SMARTPATH_INCOME_KEY', '')


@require_GET
def income(request):
    expected = _key()
    given = request.headers.get('X-Income-Key', '')
    if len(expected) < 32 or not hmac.compare_digest(given.encode(), expected.encode()):
        return JsonResponse({'error': 'Not allowed.'}, status=403)
    try:
        first = report.parse_month(request.GET.get('month', ''))
    except ValueError:
        return JsonResponse({'error': 'Give month=YYYY-MM.'}, status=400)
    resp = JsonResponse(report.build(first))
    resp['Cache-Control'] = 'no-store'
    return resp
