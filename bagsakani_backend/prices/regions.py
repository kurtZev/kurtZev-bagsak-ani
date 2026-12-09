"""
Which DA regional field offices publish a machine-readable daily price index,
where, and in which layout. Checked by hand on 2026-12-09; see README.md for
the regions that publish only pictures or nothing.

Each entry: key -> {region_code (PSGC), label, fetch, parser, ...}
  fetch 'da_national'  the PDF linked from www.da.gov.ph/price-monitoring/
  fetch 'drive'        newest dated PDF in a public Google Drive folder tree
  fetch 'page_drive'   newest dated PDF in any Drive folder linked from a page
Folder ids can be overridden with settings.PRICES_DA_DRIVE_FOLDERS = {key: id}.
"""
import re

from django.conf import settings

from .areas import find_place, find_province, normalise

REGION_LABELS = {
    '1300000000': 'Metro Manila (NCR)',
    '1400000000': 'Cordillera (CAR)',
    '0100000000': 'Ilocos Region',
    '0200000000': 'Cagayan Valley',
    '0300000000': 'Central Luzon',
    '0400000000': 'CALABARZON',
    '1700000000': 'MIMAROPA',
    '0500000000': 'Bicol Region',
    '0600000000': 'Western Visayas',
    '0700000000': 'Central Visayas',
    '0800000000': 'Eastern Visayas',
    '0900000000': 'Zamboanga Peninsula',
    '1000000000': 'Northern Mindanao',
    '1100000000': 'Davao Region',
    '1200000000': 'SOCCSKSARGEN',
    '1600000000': 'Caraga',
    '1900000000': 'BARMM',
}

DA_SOURCES = {
    'da_ncr': {
        'region_code': '1300000000', 'label': 'DA Metro Manila (NCR)', 'fetch': 'da_national',
        'parser': 'dpi', 'market': 'NCR wet markets',
    },
    'da_car': {
        'region_code': '1400000000', 'label': 'DA Cordillera (CAR)', 'fetch': 'drive',
        'folder': '1AvyHySx13HSFqEtPmGqdtVlJluHpz5Mr', 'parser': 'car', 'market': 'Cordillera (CAR)',
    },
    'da_r2': {
        'region_code': '0200000000', 'label': 'DA Cagayan Valley', 'fetch': 'page_drive',
        'page': 'https://cagayanvalley.da.gov.ph/da-cagayan-valley-daily-price-index/',
        'parser': 'dpi_numbered', 'market': 'Cagayan Valley',
    },
    'da_r3': {
        'region_code': '0300000000', 'label': 'DA Central Luzon', 'fetch': 'drive',
        'folder': '1neYWwUFuLTkgRyASWgtrNAS-YhYMWXt8', 'parser': 'dpi', 'market': 'Central Luzon',
    },
    'da_r4b': {
        'region_code': '1700000000', 'label': 'DA MIMAROPA', 'fetch': 'drive',
        'folder': '1R8xdHxL18BM0y7ZfU4EzTDGSWMlQXIFa', 'parser': 'mimaropa', 'market': 'MIMAROPA',
    },
    'da_r6': {
        'region_code': '0600000000', 'label': 'DA Western Visayas', 'fetch': 'drive',
        'folder': '1o5p4reRemVwODKtYjR25UKOf2458NQ1N', 'parser': 'r6', 'market': 'Western Visayas',
    },
}


def da_source(key):
    entry = dict(DA_SOURCES[key])
    override = (getattr(settings, 'PRICES_DA_DRIVE_FOLDERS', None) or {}).get(key)
    if override:
        entry['folder'] = override
    return entry


def da_label_for_region(region_code):
    for entry in DA_SOURCES.values():
        if entry['region_code'] == region_code:
            return entry['label']
    return 'DA'


# ── PSA geography labels -> PSGC ───────────────────────────────────────────

_PSA_REGION_KEYS = {
    'national capital region': '1300000000', 'ncr': '1300000000',
    'cordillera administrative region': '1400000000', 'car': '1400000000',
    'region i': '0100000000', 'region ii': '0200000000', 'region iii': '0300000000',
    'region iv a': '0400000000', 'mimaropa region': '1700000000', 'region v': '0500000000',
    'region vi': '0600000000', 'region vii': '0700000000', 'region viii': '0800000000',
    'region ix': '0900000000', 'region x': '1000000000', 'region xi': '1100000000',
    'region xii': '1200000000', 'region xiii': '1600000000',
    'bangsamoro autonomous region in muslim mindanao': '1900000000', 'barmm': '1900000000',
}


def psa_region_code(label):
    """'..REGION VI (WESTERN VISAYAS)' -> '0600000000'; None for NIR (not in the bundled PSGC)."""
    text = normalise(re.sub(r'\(.*?\)', ' ', label.lstrip('.')))
    if text in _PSA_REGION_KEYS:
        return _PSA_REGION_KEYS[text]
    inner = re.search(r'\(([^)]*)\)', label)
    if inner and normalise(inner[1]) in _PSA_REGION_KEYS:
        return _PSA_REGION_KEYS[normalise(inner[1])]
    return None


def psa_geo_map(geo_var):
    """
    {value: place} for a PSA geography variable. Depth comes from the leading
    dots: 0 PHILIPPINES, 2 region, 4 province, 6 city. Places we cannot code
    (the Negros Island Region block, which repeats provinces already listed
    under their old regions) are left out rather than guessed.
    """
    out, region = {}, None
    for value, label in zip(geo_var['values'], geo_var['valueTexts']):
        depth = len(label) - len(label.lstrip('.'))
        name = re.sub(r'\s+\S*\d/$|\s+[a-z]/$', '', label.lstrip('.').strip())
        place = {'name': name, 'region_code': '', 'province_code': '', 'municipality_code': ''}
        if depth == 0:
            region = None
            out[value] = dict(place, level='NATIONAL', name='Philippines')
            continue
        if depth <= 2:
            region = psa_region_code(label)
            if region:
                out[value] = dict(place, level='REGION', name=REGION_LABELS.get(region, name), region_code=region)
            continue
        if not region:
            continue
        province = find_province(name, region)
        if province:
            out[value] = dict(place, level='PROVINCE', region_code=region, province_code=province)
            continue
        town = find_place(name, region_code=region)
        if town:
            out[value] = dict(place, level='MUNICIPALITY', region_code=region,
                              province_code=town.province_code, municipality_code=town.municipality_code)
    return out
