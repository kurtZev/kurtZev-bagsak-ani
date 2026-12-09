"""
PSA Philippine Standard Geographic Code (PSGC) import.

Source: the quarterly "PSGC Publication Datafile" from
https://psa.gov.ph/classification/psgc (sheet "PSGC"). The site sits behind a
browser challenge, so download it in a browser. `import_psgc` reads either
that .xlsx or the compact fixture derived from it (producers/data/*.csv.gz),
which a fresh deploy uses with no network.

Coding (10 digits): RR PPP MM BBB = region, province, city/municipality,
barangay. Rules used here, all taken from the file itself:
- Region: level "Reg". Province: level "Prov".
- City / municipality: level "City" or "Mun". Its admin province is the
  "Prov" row with the same RRPPP; highly urbanized and independent component
  cities (and Metro Manila) have none. For those, the geographic province
  for display comes from the 9-digit correspondence code (e.g. City of Iloilo
  063022000 -> Iloilo, Bacolod 064501000 -> Negros Occidental).
- Barangay: level "Bgy"; its town is RRPPPMM000. Manila's sub-municipalities
  ("SubMun", e.g. Tondo I/II) are not towns: their barangays belong to the
  City of Manila (RRPPP00000).
- Rows with no level ("City of Isabela (Not a Province)", "Special
  Geographic Area") are pseudo-provinces: shown as display province only.
Idempotent by code. Names and parents are updated to the file; nothing is
deleted (rows missing from a newer file keep their older psgc_release).
"""
import csv
import gzip
import io
import os
import re
import unicodedata

from django.db import transaction

from .models import Barangay, Municipality, Province, Region
from .psgc_xlsx import read_sheet

FIXTURE_DIR = os.path.join(os.path.dirname(__file__), 'data')
FIXTURE_COLUMNS = ['code', 'level', 'name', 'city_class', 'display_province', 'urban_rural']
TOWN_LEVELS = ('City', 'Mun')

KIND_FOR = {'HUC': Municipality.Kind.HUC, 'ICC': Municipality.Kind.ICC, 'CC': Municipality.Kind.COMPONENT_CITY}


def bundled_fixture():
    files = sorted(f for f in os.listdir(FIXTURE_DIR) if f.startswith('psgc_') and f.endswith('.csv.gz'))
    if not files:
        raise FileNotFoundError('No bundled PSGC fixture in producers/data/.')
    return os.path.join(FIXTURE_DIR, files[-1])


def release_from_name(path):
    match = re.search(r'([1-4]Q)-?(\d{4})', os.path.basename(path))
    return f'{match.group(1)}-{match.group(2)}' if match else ''


# ---------------------------------------------------------------------------
# Reading
# ---------------------------------------------------------------------------

def rows_from_xlsx(path):
    """The PSGC sheet as fixture rows (see FIXTURE_COLUMNS)."""
    raw = []
    header_seen = False
    for row in read_sheet(path, 'PSGC'):
        row = row + [''] * 12
        if not header_seen:
            header_seen = row[1].strip().lower().startswith('10-digit')
            continue
        code = row[1].strip()
        if not re.fullmatch(r'\d{10}', code):
            continue
        raw.append({
            'code': code, 'name': ' '.join(row[2].split()), 'corr': row[3].strip(),
            'level': row[4].strip(), 'city_class': row[6].strip(), 'urban_rural': row[8].strip()[:1],
        })
    by_code = {r['code']: r for r in raw}
    prov_by_corr = {r['corr'][:4]: r['name'] for r in raw if r['level'] == 'Prov' and r['corr']}

    out = []
    for r in raw:
        level = r['level']
        display = ''
        if level in TOWN_LEVELS:
            admin = by_code.get(r['code'][:5] + '00000')
            if admin is not None and admin['level'] == 'Prov':
                display = admin['name']
            elif admin is not None and admin['level'] == '':
                # Pseudo-province (Special Geographic Area; "City of Isabela (Not a Province)").
                display = re.sub(r'\s*\(.*?\)', '', admin['name']).strip()
            else:
                display = prov_by_corr.get(r['corr'][:4], '')
            if not display and r['code'].startswith('13'):
                display = 'Metro Manila'
        elif level not in ('Reg', 'Prov', 'Bgy', 'SubMun'):
            continue
        out.append({
            'code': r['code'], 'level': level, 'name': r['name'], 'city_class': r['city_class'],
            'display_province': display, 'urban_rural': r['urban_rural'] if level == 'Bgy' else '',
        })
    return out


def rows_from_fixture(path):
    opener = gzip.open if path.endswith('.gz') else open
    with opener(path, 'rt', encoding='utf-8', newline='') as fh:
        return list(csv.DictReader(fh))


def read_rows(path):
    return rows_from_xlsx(path) if path.lower().endswith('.xlsx') else rows_from_fixture(path)


def write_fixture(rows, out_path):
    buf = io.StringIO()
    writer = csv.DictWriter(buf, fieldnames=FIXTURE_COLUMNS, lineterminator='\n')
    writer.writeheader()
    for r in rows:
        writer.writerow({k: r.get(k, '') for k in FIXTURE_COLUMNS})
    # mtime=0: the same input gives byte-identical output (clean diffs).
    with open(out_path, 'wb') as raw, gzip.GzipFile(fileobj=raw, mode='wb', mtime=0, compresslevel=9) as gz:
        gz.write(buf.getvalue().encode('utf-8'))


# ---------------------------------------------------------------------------
# Matching older rows (typed by hand before PSGC) by name
# ---------------------------------------------------------------------------

# Common names that differ from the PSGC name (key -> PSGC key).
TOWN_ALIASES = {
    'sanjosedebuenavista': 'sanjose',  # Antique's capital; PSGC lists it as "San Jose"
}


def town_key(name):
    text = unicodedata.normalize('NFKD', name or '').encode('ascii', 'ignore').decode().lower()
    text = re.sub(r'\(.*?\)', ' ', text)
    text = re.sub(r'^\s*city of\s+', '', text)
    text = re.sub(r'\s+city\s*$', '', text)
    key = re.sub(r'[^a-z0-9]', '', text)
    return TOWN_ALIASES.get(key, key)


# ---------------------------------------------------------------------------
# Import
# ---------------------------------------------------------------------------

@transaction.atomic
def import_rows(rows, release=''):
    report = {
        'regions': 0, 'provinces': 0, 'towns': 0, 'barangays': 0,
        'towns_created': 0, 'towns_updated': 0, 'matched_by_name': [], 'unmatched_existing': [],
        'barangays_created': 0, 'barangays_updated': 0, 'barangays_skipped': 0,
    }
    regions, provinces = {}, {}

    for r in rows:
        if r['level'] == 'Reg':
            obj, _ = Region.objects.update_or_create(code=r['code'], defaults={'name': r['name'], 'psgc_release': release})
            regions[r['code'][:2]] = obj
            report['regions'] += 1
    for r in rows:
        if r['level'] == 'Prov':
            obj, _ = Province.objects.update_or_create(code=r['code'], defaults={
                'name': r['name'], 'region': regions[r['code'][:2]], 'psgc_release': release,
            })
            provinces[r['code'][:5]] = obj
            report['provinces'] += 1

    by_code = {m.psgc_code: m for m in Municipality.objects.exclude(psgc_code='')}
    legacy = {}
    for m in Municipality.objects.filter(psgc_code=''):
        legacy.setdefault((town_key(m.name), town_key(m.province)), []).append(m)

    towns, new_towns = {}, []
    for r in rows:
        if r['level'] not in TOWN_LEVELS:
            continue
        region = regions[r['code'][:2]]
        values = {
            'name': r['name'],
            'province': r['display_province'],
            'region': region.name,
            'kind': KIND_FOR.get(r['city_class'], Municipality.Kind.MUNICIPALITY if r['level'] == 'Mun'
                                 else Municipality.Kind.COMPONENT_CITY),
            'psgc_region': region,
            'psgc_province': provinces.get(r['code'][:5]),
            'psgc_release': release,
        }
        town = by_code.get(r['code'])
        matched = False
        if town is None:
            candidates = legacy.get((town_key(r['name']), town_key(r['display_province'])))
            if candidates:
                town = candidates.pop(0)
                report['matched_by_name'].append(f"{town.name}, {town.province} -> {r['name']} ({r['code']})")
                town.psgc_code = r['code']
                matched = True
        if town is None:
            # Saved below in one bulk insert: one row at a time is ~1,650 round
            # trips, too slow over the network on a first deploy.
            town = Municipality(psgc_code=r['code'], is_active=False, **values)
            new_towns.append(town)
            report['towns_created'] += 1
        else:
            changed = matched or any(getattr(town, k) != v for k, v in values.items())
            for k, v in values.items():
                setattr(town, k, v)
            if changed:
                town.save()
                report['towns_updated'] += 1
        towns[r['code']] = town
        report['towns'] += 1
    if new_towns:
        Municipality.objects.bulk_create(new_towns, batch_size=500)
        if any(t.pk is None for t in new_towns):  # backends that return no ids
            saved = {m.psgc_code: m for m in Municipality.objects.filter(
                psgc_code__in=[t.psgc_code for t in new_towns])}
            for t in new_towns:
                towns[t.psgc_code] = saved[t.psgc_code]
    for left in legacy.values():
        for m in left:
            report['unmatched_existing'].append(f'{m.name}, {m.province} (id {m.pk})')

    # Barangays (bulk: about 42,000 rows).
    def town_for_barangay(code):
        town = towns.get(code[:7] + '000')
        if town is None:  # Manila sub-municipality -> City of Manila
            town = towns.get(code[:5] + '00000')
        return town

    existing = {b.code: b for b in Barangay.objects.all()}
    new, changed = [], []
    for r in rows:
        if r['level'] != 'Bgy':
            continue
        town = town_for_barangay(r['code'])
        if town is None:
            report['barangays_skipped'] += 1
            continue
        report['barangays'] += 1
        b = existing.get(r['code'])
        if b is None:
            new.append(Barangay(code=r['code'], name=r['name'], municipality=town,
                                urban_rural=r['urban_rural'], psgc_release=release))
        elif (b.name, b.municipality_id, b.urban_rural, b.psgc_release) != (r['name'], town.pk, r['urban_rural'], release):
            b.name, b.municipality, b.urban_rural, b.psgc_release = r['name'], town, r['urban_rural'], release
            changed.append(b)
    Barangay.objects.bulk_create(new, batch_size=2000)
    Barangay.objects.bulk_update(changed, ['name', 'municipality', 'urban_rural', 'psgc_release'], batch_size=2000)
    report['barangays_created'], report['barangays_updated'] = len(new), len(changed)
    return report
