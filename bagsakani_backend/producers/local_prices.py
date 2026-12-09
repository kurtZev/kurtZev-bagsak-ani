"""
Local market prices reported by agriculture offices (MAO / PAO / DA region)
for towns in their area. The prices module reads LocalPriceReport as the most
local price source. Re-entering the same town + product + market + day + unit
updates the row instead of adding a second one.
"""
import csv
import io
from datetime import date
from decimal import Decimal, InvalidOperation

from django.db import transaction

from catalog.models import Commodity
from catalog.units import UNITS

from .models import LocalPriceReport

TEMPLATE_HEADER = ['commodity_code', 'market_name', 'date', 'unit', 'low', 'high', 'prevailing', 'note']
TEMPLATE_EXAMPLE = ['tomato', 'Dingle Public Market', '2026-12-09', 'kg', '60', '80', '70', '']
MAX_BYTES = 2 * 1024 * 1024
MAX_ROWS = 5000


class ImportRefused(Exception):
    pass


def template_csv():
    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow(TEMPLATE_HEADER)
    writer.writerow(TEMPLATE_EXAMPLE)
    return out.getvalue()


def check_prices(low, high, prevailing):
    if low is None and high is None and prevailing is None:
        raise ValueError('Give at least one price.')
    for value in (low, high, prevailing):
        if value is not None and value < 0:
            raise ValueError('Prices cannot be negative.')
    if low is not None and high is not None and low > high:
        raise ValueError('The lowest price is above the highest price.')
    if prevailing is not None:
        if low is not None and prevailing < low or high is not None and prevailing > high:
            raise ValueError('The most common price must be between the lowest and the highest.')


def save_report(data, user, level, source):
    report, _ = LocalPriceReport.objects.update_or_create(
        municipality=data['municipality'], commodity=data['commodity'],
        market_name=' '.join(data['market_name'].split()), observed_on=data['observed_on'], unit=data['unit'],
        defaults={
            'price_low': data.get('price_low'), 'price_high': data.get('price_high'),
            'price_prevailing': data.get('price_prevailing'), 'note': data.get('note', '') or '',
            'source': source, 'reported_by': user, 'reporter_level': level,
        },
    )
    # The farmer's price screen reads prices, not this table.
    from .price_area import publish_local_report
    publish_local_report(report)
    return report


def _money(text):
    text = (text or '').replace('₱', '').replace(',', '').strip()
    if not text:
        return None
    try:
        return Decimal(text).quantize(Decimal('0.01'))
    except InvalidOperation:
        raise ValueError(f'"{text}" is not a price.')


@transaction.atomic
def import_csv(uploaded, municipality, user, level):
    raw = uploaded.read(MAX_BYTES + 1)
    if len(raw) > MAX_BYTES:
        raise ImportRefused('The file is larger than 2 MB.')
    try:
        text = raw.decode('utf-8-sig')
    except UnicodeDecodeError:
        text = raw.decode('cp1252', errors='replace')
    reader = csv.DictReader(io.StringIO(text))
    headers = [h.strip().lower() for h in (reader.fieldnames or [])]
    if not {'commodity_code', 'market_name', 'date'} <= set(headers):
        raise ImportRefused('The first row must have commodity_code, market_name and date (download the template).')
    reader.fieldnames = headers
    commodities = {c.code: c for c in Commodity.objects.filter(is_active=True)}
    saved, errors = 0, []
    for line_no, row in enumerate(reader, start=2):
        if line_no - 1 > MAX_ROWS:
            raise ImportRefused(f'More than {MAX_ROWS} rows. Split the file.')
        try:
            commodity = commodities.get((row.get('commodity_code') or '').strip().lower())
            if commodity is None:
                raise ValueError('Unknown commodity_code.')
            market = ' '.join((row.get('market_name') or '').split())
            if not market:
                raise ValueError('No market name.')
            try:
                observed = date.fromisoformat((row.get('date') or '').strip())
            except ValueError:
                raise ValueError('Date must be YYYY-MM-DD.')
            if observed > date.today():
                raise ValueError('The date is in the future.')
            unit = (row.get('unit') or commodity.default_unit).strip().lower()
            if unit not in UNITS:
                raise ValueError(f'Unknown unit "{unit}".')
            low, high, prevailing = _money(row.get('low')), _money(row.get('high')), _money(row.get('prevailing'))
            check_prices(low, high, prevailing)
        except ValueError as exc:
            if len(errors) < 50:
                errors.append({'line': line_no, 'error': str(exc)})
            continue
        save_report({
            'municipality': municipality, 'commodity': commodity, 'market_name': market[:120],
            'observed_on': observed, 'unit': unit, 'price_low': low, 'price_high': high,
            'price_prevailing': prevailing, 'note': (row.get('note') or '')[:255],
        }, user, level, LocalPriceReport.Source.CSV)
        saved += 1
    return {'saved': saved, 'errors': errors}
