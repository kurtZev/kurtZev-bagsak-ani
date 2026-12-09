"""
Parsers for the three price sources. They take already-downloaded text/JSON
and return plain rows, so they can be tested without the network.

Row = {'raw_name', 'market', 'region', 'price_low', 'price_high',
       'prevailing', 'unit'} with Decimal prices (None when not reported).
A line the report marks "n/a" or "-" is skipped, never filled in.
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


# ── DA national Daily Price Index (NCR) ────────────────────────────────────

_DA_PRICE_END = re.compile(r'^(?P<text>.*?)\s*(?P<price>\d{1,3}(?:,\d{3})*\.\d{2}|n/a)\s*$')
_DA_SKIP = re.compile(
    r'^(Page \d+ of \d+|COMMODITY SPECIFICATION|COMMODITY|SPECIFICATION|PREVAILING RETAIL|PRICE PER UNIT|\(P/UNIT\)'
    r'|Department of Agriculture|DAILY PRICE INDEX|National Capital Region|\(\w+day,|Prevailing Retail Price)',
    re.I,
)
# A spec ending like "from 1.69 mm to 2.00" is not a price.
_DA_CONTINUES = re.compile(r'\b(to|from|and|or)$', re.I)

DA_NATIONAL_MARKET = 'NCR wet markets'


def parse_da_national(text):
    """Returns (report_date, rows). Prices are the DA 'prevailing' (average) price."""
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
        m = _DA_PRICE_END.match(line)
        if m and not _DA_CONTINUES.search(m['text']):
            name = ' '.join(buffer + [m['text']]).strip()
            buffer = []
            price = _dec(m['price'])
            if name and price is not None:
                rows.append({
                    'raw_name': f'{section} > {name}' if section else name,
                    'market': DA_NATIONAL_MARKET,
                    'region': 'NCR',
                    'price_low': None,
                    'price_high': None,
                    'prevailing': price,
                    'unit': 'piece' if section == 'EGG' else _unit_for(name),
                })
            continue
        if re.search(r'[A-Z]', line) and line == line.upper() and not re.search(r'\d', line):
            # A section heading ("LOWLAND VEGETABLES"). Spec text never is all caps.
            section, buffer = line.strip(), []
            continue
        buffer.append(line)
    return report_date, _dedupe(rows)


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
    average; the average is DA's "prevailing" price.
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
                rows.append({
                    'raw_name': name,
                    'market': R6_MARKET,
                    'region': 'Western Visayas',
                    'price_low': low,
                    'price_high': high,
                    'prevailing': avg,
                    'unit': _unit_for(name),
                })
            continue
        if line == line.upper() and re.search(r'[A-Z]', line):
            pending = ''
            continue
        pending = line
    return report_date, _dedupe(rows)


# ── PSA OpenSTAT (PXWeb) farmgate ───────────────────────────────────────────

WV_GEO_LABELS = ('region vi (western visayas)', 'aklan', 'antique', 'capiz', 'guimaras', 'iloilo')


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
    Returns rows with a 'date' each (PSA tables span many months).
    """
    geo, item, year, period = psa_variables(meta)
    labels = {}
    for var in (geo, item, year, period):
        labels[var['code']] = dict(zip(var['values'], var['valueTexts']))
    columns = [c['code'] for c in data.get('columns', []) if c.get('type') in ('d', 't')]
    rows = []
    for entry in data.get('data', []):
        key = dict(zip(columns, entry['key']))
        value = _dec((entry.get('values') or [''])[0])
        if value is None:
            continue
        when = period_start(labels[year['code']].get(key[year['code']]), labels[period['code']].get(key[period['code']]))
        if when is None:
            continue
        place = strip_label(labels[geo['code']].get(key[geo['code']]))
        name = strip_label(labels[item['code']].get(key[item['code']]))
        rows.append({
            'date': when,
            'raw_name': name,
            'market': 'Western Visayas' if place.lower().startswith('region') else place,
            'region': 'Western Visayas',
            'price_low': None,
            'price_high': None,
            'prevailing': value,
            'unit': psa_unit(name),
        })
    return rows
