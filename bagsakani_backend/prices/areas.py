"""
Where a price applies: PSGC region / province / city-or-municipality codes.

Codes are the 10-digit PSGC; 9-digit (pre-2019) codes are accepted on input.
They are plain strings, not foreign keys: the official PSGC tables live in
another app. Until that app exists, the bundled prices/data/psgc_areas.json
(17 regions, 81 provinces, 1,634 cities and municipalities) answers. Point
settings.PRICES_AREA_RESOLVER at a function(code) -> Area | None to use the
official tables instead.

The bundled list predates the 2024 Negros Island Region: Negros Occidental is
under Western Visayas and Negros Oriental / Siquijor under Central Visayas.
"""
import json
import re
import unicodedata
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

from django.conf import settings
from django.utils.module_loading import import_string

DATA_FILE = Path(__file__).resolve().parent / 'data' / 'psgc_areas.json'

NATIONAL = 'NATIONAL'


class AreaError(ValueError):
    pass


@dataclass(frozen=True)
class Area:
    region_code: str = ''
    region_name: str = ''
    province_code: str = ''
    province_name: str = ''
    municipality_code: str = ''
    municipality_name: str = ''

    def as_dict(self):
        return {
            'municipality_code': self.municipality_code or None,
            'municipality': self.municipality_name or None,
            'province_code': self.province_code or None,
            'province': self.province_name or None,
            'region_code': self.region_code or None,
            'region': self.region_name or None,
        }


@lru_cache(maxsize=1)
def _data():
    data = json.loads(DATA_FILE.read_text(encoding='utf-8'))
    nine = {}
    for code, (_name, _prov, _reg, old) in data['places'].items():
        nine[old] = code
    for code, (_name, _reg, old) in data['provinces'].items():
        nine[old] = code
    data['nine'] = nine
    return data


@lru_cache(maxsize=8192)  # pure: static data, frozen Area
def normalise(name):
    """'Dueñas' -> 'duenas', 'Passi City' / 'City of Passi' -> 'passi'."""
    text = unicodedata.normalize('NFKD', name or '').encode('ascii', 'ignore').decode().lower()
    text = re.sub(r'\b[a-z]?\d+/|\b[a-z]/', ' ', text)  # PSA footnote marks: "2/", "a/"
    text = re.sub(r'^city of\s+|\s+city$', '', text.strip())
    text = re.sub(r'[^a-z0-9]+', ' ', text)
    return ' '.join(text.split())


def ten_digit(code):
    code = (code or '').strip()
    if re.fullmatch(r'\d{10}', code):
        return code
    if re.fullmatch(r'\d{9}', code):
        known = _data()['nine'].get(code)
        if known:
            return known
        if code.endswith('0000000'):  # a 9-digit region code: RR0000000
            return code[:2] + '00000000'
    raise AreaError(f'"{code}" is not a PSGC code.')


def region_name(code):
    entry = _data()['regions'].get(code)
    return entry[0] if entry else ''


def _bundled(code):
    data = _data()
    if code in data['places']:
        name, province, region, _old = data['places'][code]
        return Area(region, region_name(region), province,
                    data['provinces'][province][0] if province else '', code, name)
    if code in data['provinces']:
        name, region, _old = data['provinces'][code]
        return Area(region, region_name(region), code, name)
    if code in data['regions']:
        return Area(code, region_name(code))
    return None


def resolve_code(code):
    """Area for a region, province or city/municipality PSGC code."""
    code = ten_digit(code)
    hook = getattr(settings, 'PRICES_AREA_RESOLVER', '')
    if hook:
        area = import_string(hook)(code)
        if area is not None:
            return area
    area = _bundled(code)
    if area is None:
        raise AreaError(f'Unknown PSGC code {code}.')
    return area


@lru_cache(maxsize=8192)  # pure: static data, frozen Area
def find_province(name, region_code=''):
    """10-digit province code for a province name, or ''."""
    wanted = normalise(name)
    if not wanted:
        return ''
    for code, (pname, region, _old) in _data()['provinces'].items():
        if normalise(pname) == wanted and (not region_code or region == region_code):
            return code
    return ''


@lru_cache(maxsize=8192)  # pure: static data, frozen Area
def find_place(name, province_name='', region_code=''):
    """Area for a town/city name ('Passi City', 'Dueñas'), or None if unknown or ambiguous."""
    wanted = normalise(name)
    if not wanted:
        return None
    province_code = find_province(province_name, region_code) if province_name else ''
    hits = [
        code for code, (pname, province, region, _old) in _data()['places'].items()
        if normalise(pname) == wanted
        and (not province_code or province == province_code)
        and (not region_code or region == region_code)
    ]
    return _bundled(hits[0]) if len(hits) == 1 else None


def from_point(lat, lng):
    """
    Area for a coordinate, or None. Only towns with boundary polygons on file
    (config.district4_boundaries) can be found; everywhere else the client
    sends the PSGC code of the user's town.
    """
    try:
        from config.district4_boundaries import is_within_4th_district
    except ImportError:  # pragma: no cover
        return None
    inside, town = is_within_4th_district(float(lat), float(lng))
    if not inside or not town:
        return None
    return find_place(town, 'Iloilo')


def for_product(product):
    """Area of a listing from its town/province text, or None."""
    town = (getattr(product, 'municipality', '') or getattr(product, 'city', '') or '').strip()
    province = (getattr(product, 'province', '') or '').strip()
    if town:
        area = find_place(town, province)
        if area:
            return area
    if province:
        code = find_province(province)
        if code:
            return _bundled(code)
    return None
