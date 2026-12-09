"""CSV exports of statements (opens directly in Excel)."""
import csv
import io
from zoneinfo import ZoneInfo

MANILA = ZoneInfo('Asia/Manila')

SUMMARY_COLUMNS = [
    'Statement number', 'Seller ID', 'Seller account ID', 'Seller name', 'Period start', 'Period end',
    'Generated (PH time)', 'Status', 'Completed sales', 'Transactions', 'Gross sales', 'Commission rate %',
    'Commission rate',
    'Platform fees', 'Refunds and adjustments', 'Other deductions', 'Net earnings', 'Paid at (PH time)',
    'Payout reference',
]
TRANSACTION_COLUMNS = [
    'Statement number', 'Seller ID', 'Seller name', 'Period start', 'Period end', 'Type', 'Date (PH time)',
    'Order number', 'Description', 'Variant', 'Quantity', 'Unit', 'Unit price', 'Payment method',
    'Order status', 'Late', 'Gross', 'Fee', 'Net', 'Fee rate %', 'Suki',
]


def _local(dt):
    return dt.astimezone(MANILA).strftime('%Y-%m-%d %H:%M:%S') if dt else ''


def _safe(value):
    """Spreadsheet formula injection guard for text cells."""
    text = '' if value is None else str(value)
    return "'" + text if text[:1] in ('=', '+', '-', '@', '\t', '\r') and not _is_number(text) else text


def _is_number(text):
    try:
        float(text)
        return True
    except ValueError:
        return False


def _writer():
    buffer = io.StringIO()
    buffer.write('﻿')  # Excel reads UTF-8 with a BOM
    return buffer, csv.writer(buffer)


def statements_csv(statements):
    buffer, writer = _writer()
    writer.writerow(SUMMARY_COLUMNS)
    for s in statements:
        writer.writerow([
            s.statement_number, s.seller_id, s.seller_account_id, _safe(s.seller_name), s.period_start,
            s.period_end, _local(s.generated_at), s.get_status_display(), s.completed_sales_count,
            s.transaction_count, s.gross_sales, s.commission_rate_percent, _safe(s.commission_rate_label), s.platform_fees,
            s.refunds_adjustments, s.other_deductions, s.net_earnings, _local(s.paid_at),
            _safe(s.payout_reference),
        ])
    return buffer.getvalue()


def transactions_csv(statements):
    buffer, writer = _writer()
    writer.writerow(TRANSACTION_COLUMNS)
    for s in statements:
        for item in s.items.all():
            writer.writerow([
                s.statement_number, s.seller_id, _safe(s.seller_name), s.period_start, s.period_end,
                item.get_item_type_display(), _local(item.transaction_at), item.order_number,
                _safe(item.description), _safe(item.variant_label),
                '' if item.quantity is None else item.quantity, item.unit,
                '' if item.unit_price is None else item.unit_price, item.payment_method, item.order_status,
                'Yes' if item.is_late else '', item.gross_amount, item.fee_amount, item.net_amount,
                '' if item.fee_rate_percent is None else item.fee_rate_percent, 'Yes' if item.is_suki else '',
            ])
    return buffer.getvalue()
