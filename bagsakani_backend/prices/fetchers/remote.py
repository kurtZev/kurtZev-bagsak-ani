"""
Downloading the sources. A fetch returns a FetchResult; errors raise
FetchError. The command runs each feed on its own (one FetchRun each), so one
region's broken site never stops the others, and the API keeps serving the
last good data with its date.
"""
import io
import json
import re
import time
from dataclasses import dataclass, field
from datetime import date

import requests
from django.conf import settings

from catalog.models import Commodity

from ..models import Source
from ..regions import DA_SOURCES, da_source, psa_geo_map
from .parsers import PARSERS, find_date, parse_psa, psa_variables, strip_label

HEADERS = {'User-Agent': 'BagsakAni price monitor'}
MAX_PDF_BYTES = 60 * 1024 * 1024


class FetchError(Exception):
    pass


@dataclass
class FetchResult:
    source: str
    report_date: date
    rows: list
    url: str
    region_code: str = ''
    notes: list = field(default_factory=list)


def _get(url, **kwargs):
    try:
        res = requests.get(url, headers=HEADERS, timeout=settings.PRICES_HTTP_TIMEOUT, **kwargs)
    except requests.RequestException as exc:
        raise FetchError(f'{url}: {exc}') from exc
    if res.status_code != 200:
        raise FetchError(f'{url}: HTTP {res.status_code}')
    return res


def pdf_text(content):
    if not content.startswith(b'%PDF'):
        raise FetchError('The download is not a PDF.')
    from pypdf import PdfReader

    reader = PdfReader(io.BytesIO(content))
    return '\n'.join((page.extract_text() or '') for page in reader.pages)


def _download_pdf(url):
    content = _get(url).content
    if len(content) > MAX_PDF_BYTES:
        raise FetchError(f'{url}: file too large')
    return pdf_text(content)


# ── DA national (NCR) ──────────────────────────────────────────────────────

_DA_PDF_LINK = re.compile(
    r'https://www\.da\.gov\.ph/wp-content/uploads/\d{4}/\d{2}/(?:Revised-)?Daily-Price-Index-[A-Za-z]+-\d{1,2}-\d{4}(?:-\d+)?\.pdf'
)


def newest_da_national_link(page_html):
    """The Daily Price Index PDF with the latest date in its name ('Revised-' wins a tie)."""
    best = None
    for url in set(_DA_PDF_LINK.findall(page_html)):
        when = find_date(url.rsplit('/', 1)[-1].replace('-', ' '))
        if when is None:
            continue
        key = (when, 'Revised-' in url, url)
        if best is None or key > best:
            best = key
    return (best[2], best[0]) if best else (None, None)


def _locate_da_national(entry):
    page = _get(settings.DA_NATIONAL_PRICE_PAGE).text
    url, named_date = newest_da_national_link(page)
    if url is None:
        raise FetchError('No Daily Price Index link found on the DA price monitoring page.')
    return url, url, named_date


# ── Public Google Drive folders (read through the folder's public web view) ─

_DRIVE_ENTRY = re.compile(r'id="entry-([A-Za-z0-9_-]+)".*?<a href="([^"]+)".*?flip-entry-title">([^<]*)', re.S)
_DRIVE_FOLDER_LINK = re.compile(r'drive\.google\.com/drive/(?:u/\d/)?folders/([A-Za-z0-9_-]{20,})')
_MONTH_YEAR = re.compile(
    r'(January|February|March|April|May|June|July|August|September|October|November|December)\s*(\d{4})', re.I)
_NOT_PRICES = re.compile(r'cigar|template', re.I)


def drive_entries(folder_html):
    """[(id, name, is_folder)] from a Drive embeddedfolderview page."""
    import html as html_lib

    return [(fid, html_lib.unescape(name).strip(), '/folders/' in href)
            for fid, href, name in _DRIVE_ENTRY.findall(folder_html)]


def _folder_sort_key(name):
    m = _MONTH_YEAR.search(name)
    if m:
        return (int(m[2]), find_date(f'{m[1]} 1, {m[2]}').month)
    m = re.search(r'\b(20\d\d)\b', name)
    return (int(m[1]), 13) if m else (0, 0)


def _list_folder(folder_id):
    return drive_entries(_get(f'https://drive.google.com/embeddedfolderview?id={folder_id}').text)


def newest_drive_pdf(folder_id, list_folder=_list_folder, depth=0, max_depth=3):
    """
    (file_id, name, date) of the newest PDF with a date in its name, looking
    into the two newest-looking subfolders at each level. Cigarette price
    sheets and templates are skipped.
    """
    entries = list_folder(folder_id)
    best = None
    for fid, name, is_folder in entries:
        if is_folder or _NOT_PRICES.search(name) or not name.lower().endswith('.pdf'):
            continue
        when = find_date(name.replace('-', ' ').replace('_', ' '))
        if when and (best is None or when > best[2]):
            best = (fid, name, when)
    if depth < max_depth:
        folders = sorted(((_folder_sort_key(n), fid, n) for fid, n, f in entries
                          if f and not _NOT_PRICES.search(n)), reverse=True)
        for _key, fid, _name in folders[:2]:
            found = newest_drive_pdf(fid, list_folder, depth + 1, max_depth)
            if found and (best is None or found[2] > best[2]):
                best = found
    return best


def _drive_download(newest):
    file_id, _name, named_date = newest
    return (f'https://drive.google.com/uc?export=download&id={file_id}',
            f'https://drive.google.com/file/d/{file_id}/view', named_date)


def _locate_drive(entry):
    newest = newest_drive_pdf(entry['folder'])
    if newest is None:
        raise FetchError(f"No dated price PDF in the {entry['label']} Drive folder.")
    return _drive_download(newest)


def _locate_page_drive(entry):
    page = _get(entry['page']).text
    folders = list(dict.fromkeys(_DRIVE_FOLDER_LINK.findall(page)))[:12]
    if not folders:
        raise FetchError(f"No Drive folder linked from {entry['page']}.")
    best = None
    for folder in folders:
        found = newest_drive_pdf(folder, max_depth=1)
        if found and (best is None or found[2] > best[2]):
            best = found
    if best is None:
        raise FetchError(f"No dated price PDF in the folders linked from {entry['page']}.")
    return _drive_download(best)


LOCATORS = {'da_national': _locate_da_national, 'drive': _locate_drive, 'page_drive': _locate_page_drive}


def fetch_da(key):
    """Downloads and parses one region's newest Daily Price Index."""
    entry = da_source(key)
    download_url, public_url, named_date = LOCATORS[entry['fetch']](entry)
    report_date, rows = PARSERS[entry['parser']](_download_pdf(download_url), entry['market'])
    if not rows:
        raise FetchError(f"{entry['label']}: the report had no readable price lines.")
    return FetchResult(Source.DA, report_date or named_date, rows, public_url, entry['region_code'])


# ── PSA OpenSTAT farmgate, every region and province ───────────────────────

PSA_TABLES = (
    '0032M4AFN01.px',  # cereals (palay, corn)
    '0032M4AFN02.px',  # root crops
    '0032M4AFN03.px',  # beans and legumes
    '0032M4AFN04.px',  # condiments
    '0032M4AFN05.px',  # fruit vegetables
    '0032M4AFN06.px',  # leafy vegetables
    '0032M4AFN07.px',  # fruits
    '0032M4AFN08.px',  # commercial crops (coconut)
    '0032M4AFN12.px',  # livestock and poultry (average), eggs
    '0152M4GFPF0.px',  # fisheries (quarterly)
)
PSA_GEO_PER_REQUEST = 25


def psa_labels_wanted():
    wanted = set()
    for aliases in Commodity.objects.values_list('price_aliases', flat=True):
        for alias in aliases or []:
            prefix, _, text = alias.partition(':')
            if prefix.strip().upper() == 'PSA' and text.strip():
                wanted.add(text.strip().lower())
    return wanted


def psa_queries(meta, wanted, years=2):
    """PXWeb queries for every coded place, in chunks the server accepts."""
    geo, item, year, period = psa_variables(meta)
    if not all((geo, item, year, period)):
        raise FetchError('Unexpected PSA table layout.')
    geo_codes = list(psa_geo_map(geo))
    item_codes = [v for v, t in zip(item['values'], item['valueTexts']) if strip_label(t).lower() in wanted]
    year_codes = year['values'][-years:]
    period_codes = [v for v, t in zip(period['values'], period['valueTexts']) if t.strip().lower() != 'annual']
    if not geo_codes or not item_codes:
        return []
    sel = lambda code, values: {'code': code, 'selection': {'filter': 'item', 'values': values}}  # noqa: E731
    return [
        {'query': [sel(geo['code'], geo_codes[i:i + PSA_GEO_PER_REQUEST]), sel(item['code'], item_codes),
                   sel(year['code'], year_codes), sel(period['code'], period_codes)],
         'response': {'format': 'json'}}
        for i in range(0, len(geo_codes), PSA_GEO_PER_REQUEST)
    ]


def _json(res):
    return json.loads(res.content.decode('utf-8-sig'))


def _post(url, query):
    try:
        res = requests.post(url, json=query, headers=HEADERS, timeout=settings.PRICES_HTTP_TIMEOUT)
    except requests.RequestException as exc:
        raise FetchError(f'{url}: {exc}') from exc
    if res.status_code != 200:
        raise FetchError(f'{url}: HTTP {res.status_code}')
    return _json(res)


def recent_only(rows, months):
    """Rows within `months` of the table's newest period (PSA tables go back years)."""
    if not rows:
        return rows
    newest = max(r['date'] for r in rows)
    index = newest.year * 12 + newest.month - 1 - months
    cutoff = date(index // 12, index % 12 + 1, 1)
    return [r for r in rows if r['date'] > cutoff]


def fetch_psa():
    base = settings.PSA_OPENSTAT_API.rstrip('/')
    wanted = psa_labels_wanted()
    rows, errors = [], []
    for table in PSA_TABLES:
        url = f'{base}/{table}'
        try:
            meta = _json(_get(url))
            table_rows = []
            for query in psa_queries(meta, wanted):
                table_rows.extend(parse_psa(meta, _post(url, query)))
                time.sleep(settings.PRICES_PSA_PAUSE_SECONDS)  # PXWeb allows ~30 calls / 10 s
            rows.extend(recent_only(table_rows, settings.PRICES_PSA_MONTHS_KEPT))
        except (FetchError, ValueError, KeyError) as exc:
            errors.append(f'{table}: {exc}')
    if not rows:
        raise FetchError('PSA returned no farmgate prices. ' + '; '.join(errors))
    return FetchResult(Source.PSA_FARMGATE, max(r['date'] for r in rows), rows, base, notes=errors)


def feeds():
    """{feed key: zero-argument fetch function}; one FetchRun per key."""
    out = {key: (lambda k=key: fetch_da(k)) for key in DA_SOURCES}
    out['psa'] = fetch_psa
    return out
