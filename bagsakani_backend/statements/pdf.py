"""
Statement of Account as a PDF, written directly (no extra dependency).

A small PDF 1.4 writer: A4 pages, the built-in Helvetica fonts (WinAnsi
encoding, so the peso sign is written as "PHP"), text, lines and filled
rectangles. That is all a statement needs, and it keeps the Render build
free of native libraries.
"""
from zoneinfo import ZoneInfo

MANILA = ZoneInfo('Asia/Manila')
PAGE_W, PAGE_H = 595, 842
MARGIN = 40
GREEN = (0.18, 0.49, 0.20)
GREY = (0.45, 0.45, 0.45)
LIGHT = (0.93, 0.96, 0.93)

# Helvetica average glyph widths (per 1000 em) are close enough for truncation.
_AVG_WIDTH = 0.52


def _esc(text):
    text = str(text).encode('cp1252', errors='replace').decode('cp1252')
    return text.replace('\\', '\\\\').replace('(', '\\(').replace(')', '\\)')


def _fit(text, size, width):
    text = str(text)
    max_chars = max(3, int(width / (size * _AVG_WIDTH)))
    return text if len(text) <= max_chars else text[: max_chars - 1] + '…'


class _Doc:
    def __init__(self):
        self.pages = []
        self.ops = None
        self.new_page()

    def new_page(self):
        self.ops = []
        self.pages.append(self.ops)
        self.y = PAGE_H - MARGIN

    def color(self, rgb, stroke=False):
        self.ops.append('%.3f %.3f %.3f %s' % (*rgb, 'RG' if stroke else 'rg'))

    def text(self, x, y, value, size=9, bold=False, rgb=(0, 0, 0), right=False, width=None):
        value = _fit(value, size, width) if width else str(value)
        if right:
            x -= len(value) * size * _AVG_WIDTH
        self.color(rgb)
        self.ops.append(f'BT /{"F2" if bold else "F1"} {size} Tf {x:.1f} {y:.1f} Td ({_esc(value)}) Tj ET')

    def line(self, x1, y1, x2, y2, rgb=GREY, width=0.5):
        self.color(rgb, stroke=True)
        self.ops.append(f'{width} w {x1:.1f} {y1:.1f} m {x2:.1f} {y2:.1f} l S')

    def rect(self, x, y, w, h, rgb=LIGHT):
        self.color(rgb)
        self.ops.append(f'{x:.1f} {y:.1f} {w:.1f} {h:.1f} re f')

    def render(self, title='Statement of Account'):
        objects = []

        def add(body):
            objects.append(body)
            return len(objects)

        catalog = add(None)
        pages_obj = add(None)
        font1 = add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>')
        font2 = add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>')
        page_ids = []
        for ops in self.pages:
            stream = '\n'.join(ops).encode('cp1252', errors='replace')
            content = add(b'<< /Length %d >>\nstream\n' % len(stream) + stream + b'\nendstream')
            page_ids.append(add(
                f'<< /Type /Page /Parent {pages_obj} 0 R /MediaBox [0 0 {PAGE_W} {PAGE_H}] '
                f'/Resources << /Font << /F1 {font1} 0 R /F2 {font2} 0 R >> >> /Contents {content} 0 R >>'
            ))
        objects[catalog - 1] = f'<< /Type /Catalog /Pages {pages_obj} 0 R >>'
        kids = ' '.join(f'{p} 0 R' for p in page_ids)
        objects[pages_obj - 1] = f'<< /Type /Pages /Kids [{kids}] /Count {len(page_ids)} >>'

        out = bytearray(b'%PDF-1.4\n%\xe2\xe3\xcf\xd3\n')
        offsets = []
        for number, body in enumerate(objects, start=1):
            offsets.append(len(out))
            body = body if isinstance(body, bytes) else body.encode('latin-1')
            out += b'%d 0 obj\n' % number + body + b'\nendobj\n'
        xref = len(out)
        out += b'xref\n0 %d\n0000000000 65535 f \n' % (len(objects) + 1)
        for offset in offsets:
            out += b'%010d 00000 n \n' % offset
        out += (b'trailer\n<< /Size %d /Root %d 0 R /Info << /Producer (BagsakAni) /Title (%s) >> >>\n'
                b'startxref\n%d\n%%%%EOF\n' % (len(objects) + 1, catalog, _esc(title).encode('cp1252'), xref))
        return bytes(out)


def _peso(value):
    value = value or 0
    sign = '-' if value < 0 else ''
    return f'{sign}PHP {abs(value):,.2f}'


def _local(dt, fmt='%b %d, %Y %I:%M %p'):
    return dt.astimezone(MANILA).strftime(fmt) if dt else '-'


def statement_pdf(statement):
    doc = _Doc()
    right = PAGE_W - MARGIN

    def header():
        doc.rect(0, PAGE_H - 70, PAGE_W, 70, GREEN)
        doc.text(MARGIN, PAGE_H - 38, 'BagsakAni', size=18, bold=True, rgb=(1, 1, 1))
        doc.text(MARGIN, PAGE_H - 56, 'Weekly Statement of Account', size=11, rgb=(1, 1, 1))
        doc.text(right, PAGE_H - 38, statement.statement_number, size=11, bold=True, rgb=(1, 1, 1), right=True)
        doc.text(right, PAGE_H - 56, f'Status: {statement.get_status_display()}', size=10, rgb=(1, 1, 1), right=True)
        doc.y = PAGE_H - 95

    header()
    info = [
        ('Seller', statement.seller_name),
        ('Owner', statement.seller_owner_name or '-'),
        ('Seller ID / Account ID', f'{statement.seller_id} / {statement.seller_account_id}'),
        ('Statement period', f'{statement.period_start:%b %d, %Y} (Mon) to {statement.period_end:%b %d, %Y} (Sun), '
                             'Philippine time'),
        ('Generated', _local(statement.generated_at)),
        ('Payment / payout', (f'Paid on {_local(statement.paid_at)}' if statement.paid_at else 'Not paid yet')
         + (f' (ref. {statement.payout_reference})' if statement.payout_reference else '')),
    ]
    for label, value in info:
        doc.text(MARGIN, doc.y, label, size=9, rgb=GREY)
        doc.text(MARGIN + 140, doc.y, value, size=9, width=right - MARGIN - 140)
        doc.y -= 15

    doc.y -= 8
    box_top = doc.y
    rows = [
        ('Completed sales (orders)', str(statement.completed_sales_count)),
        ('Gross sales', _peso(statement.gross_sales)),
        (f'BagsakAni fee ({statement.commission_rate_label or "No fee"})',
         _peso(-statement.platform_fees) if statement.platform_fees else _peso(0)),
        ('Refunds and adjustments', _peso(statement.refunds_adjustments)),
        ('Other deductions', _peso(-statement.other_deductions) if statement.other_deductions else _peso(0)),
    ]
    doc.rect(MARGIN, box_top - 18 * len(rows) - 30, right - MARGIN, 18 * len(rows) + 38)
    doc.y = box_top - 4
    for label, value in rows:
        doc.text(MARGIN + 12, doc.y - 10, label, size=10)
        doc.text(right - 12, doc.y - 10, value, size=10, right=True)
        doc.y -= 18
    doc.line(MARGIN + 12, doc.y - 2, right - 12, doc.y - 2, rgb=GREEN, width=1)
    doc.text(MARGIN + 12, doc.y - 18, 'Net earnings', size=12, bold=True, rgb=GREEN)
    doc.text(right - 12, doc.y - 18, _peso(statement.net_earnings), size=12, bold=True, rgb=GREEN, right=True)
    doc.y -= 50

    doc.text(MARGIN, doc.y, 'Deductions breakdown', size=10, bold=True)
    doc.y -= 14
    for entry in statement.deductions_breakdown or []:
        doc.text(MARGIN + 8, doc.y, entry.get('label', ''), size=9, width=right - MARGIN - 120)
        doc.text(right, doc.y, _peso(_dec(entry.get('amount'))), size=9, right=True)
        doc.y -= 13
    doc.y -= 12

    columns = [  # (title, x, width, right-aligned)
        ('Date', MARGIN, 62, False), ('Order', MARGIN + 64, 78, False), ('Item', MARGIN + 144, 168, False),
        ('Qty', MARGIN + 352, 0, True), ('Gross', MARGIN + 420, 0, True), ('Fee', MARGIN + 470, 0, True),
        ('Net', right, 0, True),
    ]

    def table_header():
        doc.text(MARGIN, doc.y, 'Transactions', size=10, bold=True)
        doc.y -= 16
        for title, x, _w, is_right in columns:
            doc.text(x, doc.y, title, size=8, bold=True, rgb=GREY, right=is_right)
        doc.y -= 5
        doc.line(MARGIN, doc.y, right, doc.y)
        doc.y -= 12

    table_header()
    items = list(statement.items.all())
    if not items:
        doc.text(MARGIN, doc.y, 'No transactions.', size=9, rgb=GREY)
        doc.y -= 14
    for item in items:
        if doc.y < MARGIN + 40:
            doc.new_page()
            header()
            table_header()
        description = item.description + (f' ({item.variant_label})' if item.variant_label else '')
        if item.is_late:
            description += ' [late]'
        qty = f'{item.quantity.normalize():f} {item.unit}'.strip() if item.quantity is not None else '-'
        values = [_local(item.transaction_at, '%m/%d %I:%M%p'), item.order_number or '-', description, qty,
                  f'{item.gross_amount:,.2f}', f'{item.fee_amount:,.2f}', f'{item.net_amount:,.2f}']
        for (title, x, width, is_right), value in zip(columns, values):
            doc.text(x, doc.y, value, size=8, right=is_right, width=width or None)
        doc.y -= 13

    doc.y -= 10
    if doc.y < MARGIN + 50:
        doc.new_page()
        header()
    notes = [
        'Amounts in Philippine pesos. Gross sales are product sales of completed orders; delivery fees are not included.',
        'Cancelled, unpaid and not-yet-completed orders are not counted. Later refunds or cancellations appear as',
        'adjustments in the next statement; a finalized statement is never changed.',
    ]
    notes += _wrap(statement.payout_note, 110)
    for note in notes:
        doc.text(MARGIN, doc.y, note, size=7.5, rgb=GREY)
        doc.y -= 10

    total = len(doc.pages)
    for index, ops in enumerate(doc.pages, start=1):
        doc.ops = ops
        doc.text(right, 20, f'Page {index} of {total}', size=7.5, rgb=GREY, right=True)
        doc.text(MARGIN, 20, f'{statement.statement_number} - generated by BagsakAni', size=7.5, rgb=GREY)
    return doc.render()


def _dec(value):
    from decimal import Decimal, InvalidOperation
    try:
        return Decimal(str(value))
    except (InvalidOperation, TypeError):
        return Decimal('0')


def _wrap(text, width):
    lines = []
    for paragraph in (text or '').splitlines():
        words, current = paragraph.split(), ''
        for word in words:
            if len(current) + len(word) + 1 > width:
                lines.append(current)
                current = word
            else:
                current = f'{current} {word}'.strip()
        if current:
            lines.append(current)
    return lines


def sales_record_pdf(record, verify_url):
    """The farm's Sales record (statements.sales_record) with its check code."""
    from .sales_record import LOAN_NOTE, is_partial

    doc = _Doc()
    right = PAGE_W - MARGIN

    def header():
        doc.rect(0, PAGE_H - 70, PAGE_W, 70, GREEN)
        doc.text(MARGIN, PAGE_H - 38, 'BagsakAni', size=18, bold=True, rgb=(1, 1, 1))
        doc.text(MARGIN, PAGE_H - 56, 'Sales record', size=11, rgb=(1, 1, 1))
        doc.text(right, PAGE_H - 38, f'Check code {record.code}', size=11, bold=True, rgb=(1, 1, 1), right=True)
        doc.text(right, PAGE_H - 56, record.period_label + (' (so far)' if is_partial(record) else ''),
                 size=10, rgb=(1, 1, 1), right=True)
        doc.y = PAGE_H - 95

    header()
    info = [
        ('Farm', record.farm_name),
        ('Owner', record.owner_name or '-'),
        ('Town', record.place or '-'),
        ('Period', f'{record.period_start:%b %d, %Y} to {record.period_end:%b %d, %Y}, Philippine time'),
        ('Counted up to', _local(record.as_of, '%b %d, %Y %I:%M %p')),
        ('Issued', _local(record.created_at)),
    ]
    for label, value in info:
        doc.text(MARGIN, doc.y, label, size=9, rgb=GREY)
        doc.text(MARGIN + 140, doc.y, value, size=9, width=right - MARGIN - 140)
        doc.y -= 15

    doc.y -= 8
    rows = [
        ('Completed orders', str(record.orders_count)),
        ('Sales of completed orders', _peso(record.gross_sales)),
        ('Refunds', _peso(record.refunds)),
    ]
    box_top = doc.y
    doc.rect(MARGIN, box_top - 18 * len(rows) - 30, right - MARGIN, 18 * len(rows) + 38)
    doc.y = box_top - 4
    for label, value in rows:
        doc.text(MARGIN + 12, doc.y - 10, label, size=10)
        doc.text(right - 12, doc.y - 10, value, size=10, right=True)
        doc.y -= 18
    doc.line(MARGIN + 12, doc.y - 2, right - 12, doc.y - 2, rgb=GREEN, width=1)
    doc.text(MARGIN + 12, doc.y - 18, 'Total sales', size=12, bold=True, rgb=GREEN)
    doc.text(right - 12, doc.y - 18, _peso(record.total_sales), size=12, bold=True, rgb=GREEN, right=True)
    doc.y -= 50

    columns = [('Product', MARGIN, 260, False), ('Quantity', MARGIN + 340, 0, True),
               ('Orders', MARGIN + 400, 0, True), ('Amount', right, 0, True)]

    def table_header():
        doc.rect(MARGIN, doc.y - 4, right - MARGIN, 16)
        for title, x, width, is_right in columns:
            doc.text(x + (0 if is_right else 4), doc.y + 1, title, size=8.5, bold=True, right=is_right)
        doc.y -= 18

    doc.text(MARGIN, doc.y, 'Totals by product', size=10, bold=True)
    doc.y -= 16
    table_header()
    if not record.products:
        doc.text(MARGIN, doc.y, 'No completed orders in this period.', size=9, rgb=GREY)
        doc.y -= 14
    for row in record.products:
        if doc.y < MARGIN + 40:
            doc.new_page()
            header()
            table_header()
        qty = f"{row.get('quantity', '')} {row.get('unit', '')}".strip()
        values = [row.get('product', ''), qty, str(row.get('orders', '')), f"{_dec(row.get('amount')):,.2f}"]
        for (title, x, width, is_right), value in zip(columns, values):
            doc.text(x + (0 if is_right else 4), doc.y, value, size=8.5, right=is_right, width=width or None)
        doc.y -= 13

    doc.y -= 14
    if doc.y < MARGIN + 110:
        doc.new_page()
        header()
    doc.text(MARGIN, doc.y, 'Check this record', size=10, bold=True, rgb=GREEN)
    doc.y -= 14
    for line in _wrap(f'Open {verify_url} and type the code {record.code}. The page shows the farm name, '
                      'the period and the totals.', 105):
        doc.text(MARGIN, doc.y, line, size=9)
        doc.y -= 12
    doc.y -= 6
    notes = _wrap(LOAN_NOTE, 120) + _wrap(
        'This record counts orders completed and paid in the BagsakAni app, product amounts only (delivery fees '
        'are not included). Amounts in Philippine pesos.', 120)
    for note in notes:
        doc.text(MARGIN, doc.y, note, size=7.5, rgb=GREY)
        doc.y -= 10

    total = len(doc.pages)
    for index, ops in enumerate(doc.pages, start=1):
        doc.ops = ops
        doc.text(right, 20, f'Page {index} of {total}', size=7.5, rgb=GREY, right=True)
        doc.text(MARGIN, 20, f'Sales record {record.code} - BagsakAni', size=7.5, rgb=GREY)
    return doc.render(title='Sales record')
