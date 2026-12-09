"""
Where things are, nationally, by PSGC code (Philippine Standard Geographic
Code, 10 digits: RR PPP MM BBB = region, province, city/municipality,
barangay). Nothing here is tied to one district or region.

Checked against the PSA 3Q-2026 file (producers/data/psgc_3Q-2026.csv.gz):
    Dingle, Iloilo              0603016000   barangay Abangay 0603016001
    City of Iloilo (HUC)        0631000000   barangay 0631000001
    Buenavista, Guimaras        0607901000   province Guimaras 0607900000

Codes are compared by prefix:
    region        code[:2]
    province      code[:5]
    municipality  code[:7]
    barangay      code[:10]
with two corrections from the producers geography tables when they are
loaded (import_psgc):
- A highly urbanized / independent city has its own province digits (City
  of Iloilo 06310 vs Iloilo 06030). For "same province" it counts in its
  geographic province (Municipality.province, e.g. "Iloilo").
- Manila's sub-municipality barangays (1380601001, Tondo) belong to the City
  of Manila (1380600000), not to a town 1380601000.
Without the tables (or for a code not in them) plain prefixes are used.

Lookups hit the database; pass the same ``cache`` dict to calls made in one
loop (the matcher does) so each code is resolved once.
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


def _town(code, cache):
    """producers.Municipality for a code (barangay or town), or None."""
    code = clean(code)
    if not code:
        return None
    key = ('town', code)
    if cache is not None and key in cache:
        return cache[key]
    from producers.models import Barangay, Municipality

    town = None
    if not code.endswith('000'):
        bgy = (Barangay.objects.filter(code=code)
               .select_related('municipality__psgc_province', 'municipality__psgc_region').first())
        town = bgy.municipality if bgy else None
    if town is None:
        qs = Municipality.objects.select_related('psgc_province', 'psgc_region')
        town = qs.filter(psgc_code=municipality_code(code)).first()
        if town is None:  # a sub-municipality (Manila): the city is RRPPP00000
            town = qs.filter(psgc_code=code[:5] + '00000').first()
    if cache is not None:
        cache[key] = town
    return town


def _province_key(town, cache):
    """The 5-digit province a town sits in, geographically."""
    if town.psgc_province_id:
        return town.psgc_province.code[:5]
    key = ('prov', town.pk)
    if cache is not None and key in cache:
        return cache[key]
    from producers.models import Province

    found = None
    if town.province:
        qs = Province.objects.filter(name__iexact=town.province)
        if town.psgc_region_id:
            qs = qs.filter(region_id=town.psgc_region_id)
        found = qs.first()
    value = found.code[:5] if found else clean(town.psgc_code)[:5]
    if cache is not None:
        cache[key] = value
    return value


def place(code, cache=None):
    """{'region','province','municipality','barangay'} keys for a code, or None."""
    code = clean(code)
    if not code:
        return None
    town = _town(code, cache)
    if town is None or not clean(town.psgc_code):
        return {level: code[:n] for level, n in _PREFIX.items()}
    tcode = clean(town.psgc_code)
    return {
        'region': tcode[:2],
        'province': _province_key(town, cache),
        'municipality': tcode,
        'barangay': code,
    }


def same_area(a, b, level, cache=None):
    pa, pb = place(a, cache), place(b, cache)
    return bool(pa and pb and pa[level] == pb[level])


def scope_between(a, b, cache=None):
    """The innermost area two places share, or None when either code is unknown."""
    pa, pb = place(a, cache), place(b, cache)
    if not pa or not pb:
        return None
    if pa['barangay'] == pb['barangay'] and not pa['barangay'].endswith('000'):
        return 'barangay'
    for level in ('municipality', 'province', 'region'):
        if pa[level] == pb[level]:
            return level
    return 'beyond'


def _open_areas():
    return [a.strip() for a in getattr(settings, 'BAGSAKANI_OPEN_AREAS', []) if a and a.strip()]


def is_open_municipality(code, cache=None):
    """
    Is BagsakAni open in this place?
    1. settings.BAGSAKANI_OPEN_AREAS (PSGC prefixes: a region "06", a
       province "06030", a town "0603016") opens a place outright.
    2. Otherwise the town's producers Municipality.is_active decides (the
       rollout switch the MAO / admin turns on).
    3. A town not in the table: open when BAGSAKANI_OPEN_AREAS is empty,
       closed when it lists other areas.
    An unknown/empty code is treated as open; it is checked again once the
    person sets their place.
    """
    code = clean(code)
    if not code:
        return True
    areas = _open_areas()
    if any(code.startswith(a) for a in areas):
        return True
    town = _town(code, cache)
    if town is not None:
        return bool(town.is_active)
    return not areas


def seller_code(seller, cache=None):
    """
    The farmer's PSGC code: the barangay (else town) of their newest cleared
    producer verification; else any PSGC field on the seller itself.
    """
    user_id = getattr(seller, 'user_id', None)
    key = ('seller', getattr(seller, 'pk', None))
    if cache is not None and key in cache:
        return cache[key]
    value = ''
    if user_id:
        from producers.services import current_clearance

        _, verification = current_clearance(seller.user)
        if verification is not None:
            if verification.barangay_ref_id:
                value = clean(verification.barangay_ref.code)
            if not value and verification.municipality_id:
                value = clean(verification.municipality.psgc_code)
    if not value:
        for attr in ('psgc_code', 'barangay_code', 'municipality_code'):
            value = clean(getattr(seller, attr, ''))
            if value:
                break
    if not value:
        municipality = getattr(seller, 'municipality', None)
        for attr in ('psgc_code', 'code'):
            value = clean(getattr(municipality, attr, '')) if municipality is not None else ''
            if value:
                break
    if cache is not None:
        cache[key] = value
    return value
