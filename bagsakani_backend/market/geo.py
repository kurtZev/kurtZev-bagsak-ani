"""
Where things are, nationally, by PSGC code (Philippine Standard Geographic
Code, 10 digits: RR PPP MM BBB = region, province, city/municipality,
barangay). Nothing here is tied to one district or region.

Codes are compared by prefix:
    region        code[:2]
    province      code[:5]
    municipality  code[:7]
    barangay      code[:10]
A municipality-level code ends in 000 (no barangay); it still matches its
region, province and municipality.
"""
from django.conf import settings

SCOPES = ('barangay', 'municipality', 'province', 'region', 'beyond')
_PREFIX = {'region': 2, 'province': 5, 'municipality': 7, 'barangay': 10}
LABELS = {'barangay': 'Same barangay', 'municipality': 'Same town', 'province': 'Same province',
          'region': 'Same region', 'beyond': 'Outside your region'}


def clean(code):
    code = ''.join(ch for ch in str(code or '') if ch.isdigit())
    return code if len(code) == 10 else ''


def prefix(code, level):
    code = clean(code)
    return code[:_PREFIX[level]] if code else ''


def municipality_code(code):
    code = clean(code)
    return (code[:7] + '000') if code else ''


def scope_between(a, b):
    """The innermost area two places share, or None when either code is unknown."""
    a, b = clean(a), clean(b)
    if not a or not b:
        return None
    if a == b and not a.endswith('000'):
        return 'barangay'
    for level in ('municipality', 'province', 'region'):
        if a[:_PREFIX[level]] == b[:_PREFIX[level]]:
            return level
    return 'beyond'


def is_open_municipality(code):
    """
    Is BagsakAni open in this place? settings.BAGSAKANI_OPEN_AREAS is a list
    of PSGC prefixes (a region "06", a province "06300", a town "0630002");
    empty = open everywhere. An unknown code is treated as open (it is
    checked again once the person sets their place).

    TODO(producers merge): answer from producers' Municipality.is_active
    (PSGC geography), keeping this signature.
    """
    areas = [a.strip() for a in getattr(settings, 'BAGSAKANI_OPEN_AREAS', []) if a and a.strip()]
    code = clean(code)
    if not areas or not code:
        return True
    return any(code.startswith(a) for a in areas)


def seller_code(seller):
    """
    The farmer's PSGC code. TODO(producers merge): read the producers
    builder's field (municipality / barangay PSGC on the seller or their
    verification); until then any of these attribute names is used.
    """
    for attr in ('psgc_code', 'barangay_code', 'municipality_code'):
        value = clean(getattr(seller, attr, ''))
        if value:
            return value
    municipality = getattr(seller, 'municipality', None)
    for attr in ('psgc_code', 'code'):
        value = clean(getattr(municipality, attr, '')) if municipality is not None else ''
        if value:
            return value
    return ''
