"""
Downloading the three sources. Each fetch_* returns (report_date, rows, url).
Errors raise FetchError; the command logs them in FetchRun and the API keeps
serving the last good data with its date.
"""
import io
import json
import re
import requests
from django.conf import settings

from catalog.models import Commodity

from .parsers import DATE_IN_TEXT, WV_GEO_LABELS, find_date, parse_da_national, parse_da_r6, parse_psa, psa_variables, strip_label

HEADERS = {'User-Agent': 'BagsakAni price monitor'}
MAX_PDF_BYTES = 60 * 1024 * 1024


class FetchError(Exception):
    pass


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


# ── DA national ────────────────────────────────────────────────────────────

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


def fetch_da_national():
    page = _get(settings.DA_NATIONAL_PRICE_PAGE).text
    url, named_date = newest_da_national_link(page)
    if url is None:
        raise FetchError('No Daily Price Index link found on the DA price monitoring page.')
    report_date, rows = parse_da_national(_download_pdf(url))
    return report_date or named_date, rows, url


# ── DA Western Visayas ─────────────────────────────────────────────────────

_DRIVE_ENTRY = re.compile(r'id="entry-([A-Za-z0-9_-]+)".*?flip-entry-title">([^<]*)', re.S)


def newest_r6_file(folder_html):
    """(file_id, name, date) of the newest dated PDF in the Drive folder view."""
    best = None
    for file_id, name in _DRIVE_ENTRY.findall(folder_html):
        if not name.lower().endswith('.pdf') or not DATE_IN_TEXT.search(name):
            continue
        when = find_date(name)
        if when and (best is None or when > best[2]):
            best = (file_id, name, when)
    return best


def fetch_da_r6():
    folder = settings.DA_R6_DRIVE_FOLDER_ID
    html = _get(f'https://drive.google.com/embeddedfolderview?id={folder}').text
    newest = newest_r6_file(html)
    if newest is None:
        raise FetchError('No dated Daily Price Index PDF found in the DA-6 Drive folder.')
    file_id, name, named_date = newest
    url = f'https://drive.google.com/uc?export=download&id={file_id}'
    report_date, rows = parse_da_r6(_download_pdf(url))
    return report_date or named_date, rows, f'https://drive.google.com/file/d/{file_id}/view'


# ── PSA OpenSTAT farmgate ──────────────────────────────────────────────────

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


def psa_labels_wanted():
    wanted = set()
    for aliases in Commodity.objects.values_list('price_aliases', flat=True):
        for alias in aliases or []:
            prefix, _, text = alias.partition(':')
            if prefix.strip().upper() == 'PSA' and text.strip():
                wanted.add(text.strip().lower())
    return wanted


def psa_query(meta, wanted, years=2):
    geo, item, year, period = psa_variables(meta)
    if not all((geo, item, year, period)):
        raise FetchError('Unexpected PSA table layout.')
    geo_codes = [v for v, t in zip(geo['values'], geo['valueTexts']) if strip_label(t).lower() in WV_GEO_LABELS]
    item_codes = [v for v, t in zip(item['values'], item['valueTexts']) if strip_label(t).lower() in wanted]
    year_codes = year['values'][-years:]
    period_codes = [v for v, t in zip(period['values'], period['valueTexts']) if t.strip().lower() != 'annual']
    if not geo_codes or not item_codes:
        return None
    sel = lambda code, values: {'code': code, 'selection': {'filter': 'item', 'values': values}}  # noqa: E731
    return {
        'query': [sel(geo['code'], geo_codes), sel(item['code'], item_codes),
                  sel(year['code'], year_codes), sel(period['code'], period_codes)],
        'response': {'format': 'json'},
    }


def _json(res):
    return json.loads(res.content.decode('utf-8-sig'))


def fetch_psa():
    base = settings.PSA_OPENSTAT_API.rstrip('/')
    wanted = psa_labels_wanted()
    rows, errors = [], []
    for table in PSA_TABLES:
        url = f'{base}/{table}'
        try:
            meta = _json(_get(url))
            query = psa_query(meta, wanted)
            if query is None:
                continue
            try:
                res = requests.post(url, json=query, headers=HEADERS, timeout=settings.PRICES_HTTP_TIMEOUT)
            except requests.RequestException as exc:
                raise FetchError(f'{url}: {exc}') from exc
            if res.status_code != 200:
                raise FetchError(f'{url}: HTTP {res.status_code}')
            rows.extend(parse_psa(meta, _json(res)))
        except (FetchError, ValueError, KeyError) as exc:
            errors.append(f'{table}: {exc}')
    if not rows:
        raise FetchError('PSA returned no Western Visayas farmgate prices. ' + '; '.join(errors))
    latest = max(r['date'] for r in rows)
    return latest, rows, base, errors


FETCHERS = {
    'da_r6': ('DA_R6', fetch_da_r6),
    'da_national': ('DA_NATIONAL', fetch_da_national),
    'psa': ('PSA_FARMGATE', fetch_psa),
}

