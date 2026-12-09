"""
Parsers for the DA (national and regional) and PSA reports. They take
already-downloaded text/JSON and return plain rows, so they can be tested
without the network.

Row = {'raw_name', 'market', 'level', 'area', 'price_low', 'price_high',
       'prevailing', 'unit'} with Decimal prices (None when not reported).
PSA rows also carry 'date' and their PSGC codes. A line the report marks
"n/a" or "-" is skipped, never filled in.
"""
import re
from datetime import date
from decimal import Decimal, InvalidOperation

MONTHS = {m: i for i, m in enumerate(
    ['january', 'february', 'march', 'april', 'may', 'june', 'july', 'august',
     'september', 'october', 'november', 'december'], start=1)}
DATE_IN_TEXT = re.compile(
    r'(January|February|March|April|May|June|July|August|September|October|November|December)\s+(\d{1,2}),?\s+(\d{4})',
    re.I,
)


def find_date(text):
    """First 'Month D, YYYY' in text as a date, or None."""
    m = DATE_IN_TEXT.search(text or '')
    if not m:
        return None
    try:
        return date(int(m[3]), MONTHS[m[1].lower()], int(m[2]))
    except ValueError:
        return None


def _dec(value):
    value = (value or '').replace(',', '').strip()
    if not value or value in ('-', 'n/a', '..', '...'):
        return None
    try:
        return Decimal(value)
    except InvalidOperation:
        return None


_EGG = re.compile(r'\beggs?\b', re.I)  # not "eggplant"


def _unit_for(name):
    low = name.lower()
    if _EGG.search(low):
        return 'piece'
    if 'cooking oil' in low:
        return 'liter'
    return 'kg'


def _dedupe(rows):
    seen = {}
    for row in rows:
        key = (row['market'], row['raw_name'])
        if key in seen:
            seen[key] += 1
            row['raw_name'] = f"{row['raw_name']} ({seen[key]})"
        else:
            seen[key] = 1
    return rows


# ── DA Daily Price Index, one prevailing price per line ────────────────────
# The national index (NCR) and the regional ones that copy its layout
# (Cagayan Valley, Central Luzon): section headings, then "name spec price".

_DA_PRICE_END = re.compile(r'^(?P<text>.*?)\s*(?P<price>\d{1,3}(?:,\d{3})*\.\d{2}|n/a)\s*$', re.I)
_DA_SKIP = re.compile(
    r'^(Page \d+( of \d+)?$|COMMODITY SPECIFICATION|COMMODITY$|SPECIFICATION$|PREVAILING RETAIL|PRICE PER UNIT|\(P/UNIT\)'
    r'|Department of Agriculture|DAILY PRICE INDEX|National Capital Region|\(\w+day,|Prevailing Retail Price)',
    re.I,
)
# A spec ending like "from 1.69 mm to 2.00" is not a price.
_DA_CONTINUES = re.compile(r'\b(to|from|and|or)$', re.I)
_ROW_NUMBER = re.compile(r'^\d{1,3}\s+(?=[A-Za-z(])')

DA_NATIONAL_MARKET = 'NCR wet markets'


def _is_heading(line):
    # "LOWLAND VEGETABLES": all caps, no digits. Spec text never is.
    return bool(re.search(r'[A-Z]', line)) and line == line.upper() and not re.search(r'\d', line)


def parse_dpi(text, market, numbered=False):
    """
    Returns (report_date, rows) for a one-price-per-line Daily Price Index.
    raw_name is "SECTION > name spec"; numbered=True drops a leading row number.
    """
    report_date = find_date(text)
    rows, section, buffer = [], '', []
    for raw_line in (text or '').splitlines():
        line = ' '.join(raw_line.split())
        if not line:
            continue
        if line.lower().startswith('note(s)'):
            break
        if _DA_SKIP.match(line):
            continue
        if numbered:
            line = _ROW_NUMBER.sub('', line)
        m = _DA_PRICE_END.match(line)
        if m and not _DA_CONTINUES.search(m['text']):
            name = ' '.join(buffer + [m['text']]).strip()
            buffer = []
            price = _dec(m['price'])
            if name and price is not None:
                rows.append(_row(f'{section} > {name}' if section else name, market, prevailing=price,
                                 unit='piece' if section == 'EGG' else _unit_for(name)))
            continue
        if _is_heading(line):
            section, buffer = line.strip(), []
            continue
        buffer.append(line)
    return report_date, _dedupe(rows)


def parse_da_national(text):
    """The DA national index: NCR wet markets."""
    return parse_dpi(text, DA_NATIONAL_MARKET)


def _row(raw_name, market, prevailing=None, low=None, high=None, unit='kg', level='REGION', area=''):
    return {
        'raw_name': raw_name,
        'market': market,
        'level': level,
        'area': area,
        'price_low': low,
        'price_high': high,
        'prevailing': prevailing,
        'unit': unit,
    }


# ── DA Western Visayas Daily Price Index ───────────────────────────────────

_NUM = r'(\d[\d,]*(?:\.\d+)?|-)'
_R6_ROW = re.compile(rf'^(?P<name>.*?)\s+{_NUM}\s+{_NUM}\s+{_NUM}\s+{_NUM}\s*$')
_R6_SKIP = re.compile(
    r'^(DAILY PRICE INDEX|Department of Agriculture|Agribusiness|\(0\d\d\)|Parola|aissdaamad|S+c+a+n+|R+e+g+i+s+t+e+r+'
    r'|\.\.\.|Mode|Average|Low|High)', re.I,
)
R6_MARKET = 'Western Visayas'


def _incomplete(line):
    return line.endswith(',') or line.count('(') > line.count(')')


def parse_da_r6(text):
    """
    Returns (report_date, rows). Each R6 row reads: name, low, high, mode,
    average; the average is DA's "prevailing" price. Its section headings
    come out of the PDF after their rows, so names carry no section.
    """
    report_date = find_date(text)
    rows, pending = [], ''
    for raw_line in (text or '').splitlines():
        line = ' '.join(raw_line.split())
        if not line or _R6_SKIP.match(line):
            continue
        m = _R6_ROW.match(line)
        if m:
            name = m['name'].strip()
            if pending and _incomplete(pending):
                name = f'{pending} {name}'.strip()
            pending = ''
            low, high, _mode, avg = (_dec(m[i]) for i in range(2, 6))
            if name and avg is not None:
                rows.append(_row(name, R6_MARKET, prevailing=avg, low=low, high=high, unit=_unit_for(name)))
            continue
        if line == line.upper() and re.search(r'[A-Z]', line):
            pending = ''
            continue
        pending = line
    return report_date, _dedupe(rows)


# ── DA MIMAROPA: "name unit low high average mode" ─────────────────────────

_UNIT = r'(?P<unit>kg|pc|pcs|piece|liter|ltr|l|bundle|head|tray|dozen)'
_R4B_ROW = re.compile(rf'^(?P<name>.*?)\s+{_UNIT}\s+{_NUM}\s+{_NUM}\s+{_NUM}\s+{_NUM}\s*$', re.I)
_R4B_RESET = re.compile(
    r'^(@|DAILY|Consolidated|In MIMAROPA|As of|COMMODITY|PRICE RANGE|PRICES$|CURRENT PRICES|\(MODE\))', re.I)
R4B_MARKET = 'MIMAROPA'

_UNIT_WORDS = {'pc': 'piece', 'pcs': 'piece', 'piece': 'piece', 'liter': 'liter', 'ltr': 'liter', 'l': 'liter'}


def _unit_word(unit, name):
    # The unit column is not reliable (CAR prints "kg" for eggs at ₱9; MIMAROPA
    # prints "kg" for 350 ml and 1 L bottles of oil), so the name decides first.
    if _EGG.search(name):
        return 'piece'
    if 'cooking oil' in name.lower():
        return 'bottle'
    unit = unit.lower()
    if unit in _UNIT_WORDS:
        return _UNIT_WORDS[unit]
    if unit == 'kg':
        return 'kg'
    return unit or _unit_for(name)


def parse_da_mimaropa(text):
    """Returns (report_date, rows); prevailing = the published average."""
    report_date = find_date(text)
    rows, section, buffer = [], '', []
    for raw_line in (text or '').splitlines():
        line = ' '.join(raw_line.split())
        if not line:
            continue
        if _R4B_RESET.match(line):
            buffer = []
            continue
        m = _R4B_ROW.match(line)
        if m:
            name = ' '.join(buffer[-2:] + [m['name']]).strip()
            buffer = []
            low, high, avg, _mode = (_dec(m[i]) for i in range(3, 7))
            if name and avg is not None:
                rows.append(_row(f'{section} > {name}' if section else name, R4B_MARKET, prevailing=avg,
                                 low=low, high=high, unit=_unit_word(m['unit'], name)))
            continue
        if _is_heading(line):
            section, buffer = line.strip(), []
            continue
        buffer.append(line)
    return report_date, _dedupe(rows)


# ── DA Cordillera: Low/High per province, then the regional prevailing ─────

CAR_PROVINCES = ('Abra', 'Apayao', 'Baguio City', 'Benguet', 'Ifugao', 'Kalinga', 'Mountain Province')
CAR_MARKET = 'Cordillera (CAR)'
_CAR_ROW = re.compile(rf'^(?P<name>.*?)\s+{_UNIT}\s+(?P<values>(?:{_NUM}\s+){{14}}{_NUM})\s*$', re.I)
_CAR_RESET = re.compile(
    r'^(Agribusiness|Department of Agriculture|Regional Field Office|Retail Price of|COMMODITY|PREVAILING'
    r'|Markets covered|Low High|\w{3}, ?\d{1,2} ?[A-Z][a-z]{2} \d{4})', re.I)
_DAY_FIRST = re.compile(r'(\d{1,2})\s*(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\.?\s+(\d{4})', re.I)


def find_day_first_date(text):
    """'Tue, 8Dec 2026' -> date."""
    m = _DAY_FIRST.search(text or '')
    if not m:
        return None
    month = next(i for name, i in MONTHS.items() if name.startswith(m[2].lower()))
    try:
        return date(int(m[3]), month, int(m[1]))
    except ValueError:
        return None


def parse_da_car(text):
    """
    Returns (report_date, rows). Each line gives a low and a high for each of
    the seven provinces/city and DA's regional prevailing price. A province
    row carries only its published low/high: no prevailing price is made up.
    """
    report_date = find_day_first_date(text) or find_date(text)
    rows, section, buffer = [], '', []
    for raw_line in (text or '').splitlines():
        line = ' '.join(raw_line.split())
        if not line:
            continue
        if _CAR_RESET.match(line):
            buffer = []
            continue
        m = _CAR_ROW.match(line)
        if m:
            name = ' '.join(buffer[-2:] + [m['name']]).strip()
            buffer = []
            values = [_dec(v) for v in m['values'].split()]
            unit = _unit_word(m['unit'], name)
            full = f'{section} > {name}' if section else name
            for i, place in enumerate(CAR_PROVINCES):
                low, high = values[2 * i], values[2 * i + 1]
                if low is None and high is None:
                    continue
                level = 'MUNICIPALITY' if place.endswith('City') else 'PROVINCE'
                rows.append(_row(full, place, low=low if low is not None else high,
                                 high=high if high is not None else low, unit=unit, level=level, area=place))
            if values[14] is not None:
                rows.append(_row(full, CAR_MARKET, prevailing=values[14], unit=unit))
            continue
        if _is_heading(line):
            if line.strip() not in _CAR_HEADER_WORDS:  # the repeated page header names the provinces
                section = line.strip()
            buffer = []
            continue
        buffer.append(line)
    return report_date, _dedupe(rows)


_CAR_HEADER_WORDS = {p.upper() for p in CAR_PROVINCES} | {'MOUNTAIN', 'PROVINCE'}


PARSERS = {
    'dpi': lambda text, market: parse_dpi(text, market),
    'dpi_numbered': lambda text, market: parse_dpi(text, market, numbered=True),
    'r6': lambda text, market: parse_da_r6(text),
    'mimaropa': lambda text, market: parse_da_mimaropa(text),
    'car': lambda text, market: parse_da_car(text),
}


# ── PSA OpenSTAT (PXWeb) farmgate ───────────────────────────────────────────

def strip_label(label):
    return (label or '').lstrip('.').strip()


def period_start(year_text, period_text):
    """date for 'January'..'December', 'Q3' or 'Quarter 3'; None for 'Annual'."""
    try:
        year = int(year_text)
    except (TypeError, ValueError):
        return None
    p = (period_text or '').strip().lower()
    if p in MONTHS:
        return date(year, MONTHS[p], 1)
    m = re.match(r'^(?:q|quarter)\s*([1-4])$', p)
    if m:
        return date(year, 3 * int(m[1]) - 2, 1)
    return None


def psa_variables(meta):
    """Splits PXWeb metadata into (geo, item, year, period) variables."""
    geo = item = year = period = None
    for var in meta.get('variables', []):
        code = var['code'].lower()
        if code.startswith('geo'):
            geo = var
        elif code == 'year':
            year = var
        elif code in ('period', 'month', 'quarter'):
            period = var
        else:
            item = var
    return geo, item, year, period


def psa_unit(label):
    low = label.lower()
    if _EGG.search(low) or 'coconut' in low:
        return 'piece'
    return 'kg'


def parse_psa(meta, data):
    """
    meta: the table's metadata (GET); data: the PX 'json' answer (POST).
    Returns rows with a 'date' each (PSA tables span many months) and the
    level/PSGC codes of the place (see prices.regions.psa_geo_map).
    """
    from prices.regions import psa_geo_map

    geo, item, year, period = psa_variables(meta)
    places = psa_geo_map(geo)
    labels = {}
    for var in (item, year, period):
        labels[var['code']] = dict(zip(var['values'], var['valueTexts']))
    columns = [c['code'] for c in data.get('columns', []) if c.get('type') in ('d', 't')]
    rows = []
    for entry in data.get('data', []):
        key = dict(zip(columns, entry['key']))
        place = places.get(key[geo['code']])
        if place is None:  # a duplicate block (NIR) or a place we cannot code
            continue
        value = _dec((entry.get('values') or [''])[0])
        if value is None:
            continue
        when = period_start(labels[year['code']].get(key[year['code']]), labels[period['code']].get(key[period['code']]))
        if when is None:
            continue
        name = strip_label(labels[item['code']].get(key[item['code']]))
        row = _row(name, place['name'], prevailing=value, unit=psa_unit(name), level=place['level'], area=place['name'])
        row.update(date=when, region_code=place['region_code'], province_code=place['province_code'],
                   municipality_code=place['municipality_code'])
        rows.append(row)
    return rows
