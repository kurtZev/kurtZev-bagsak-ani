"""
Minimal .xlsx reader (standard library only) for the PSA PSGC publication
datafile, so importing it needs no extra package. Reads one worksheet as rows
of strings; formulas, styles and dates beyond plain text are not interpreted.
"""
import re
import zipfile
import xml.etree.ElementTree as ET

_NS = {
    'm': 'http://schemas.openxmlformats.org/spreadsheetml/2006/main',
    'r': 'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
    'rel': 'http://schemas.openxmlformats.org/package/2006/relationships',
}
_COL = re.compile(r'([A-Z]+)')


def _col_index(ref):
    letters = _COL.match(ref).group(1)
    n = 0
    for ch in letters:
        n = n * 26 + (ord(ch) - 64)
    return n - 1


def _text(node):
    return ''.join(t.text or '' for t in node.iter(f"{{{_NS['m']}}}t"))


def sheet_names(path):
    with zipfile.ZipFile(path) as z:
        wb = ET.fromstring(z.read('xl/workbook.xml'))
        return [s.get('name') for s in wb.find('m:sheets', _NS)]


def read_sheet(path, name):
    """Yields each row as a list of strings (empty cells as '')."""
    with zipfile.ZipFile(path) as z:
        wb = ET.fromstring(z.read('xl/workbook.xml'))
        rels = ET.fromstring(z.read('xl/_rels/workbook.xml.rels'))
        targets = {r.get('Id'): r.get('Target') for r in rels.findall('rel:Relationship', _NS)}
        rid = None
        for s in wb.find('m:sheets', _NS):
            if s.get('name') == name:
                rid = s.get(f"{{{_NS['r']}}}id")
        if rid is None:
            raise KeyError(f'No sheet named {name!r}')
        target = targets[rid].lstrip('/')
        target = target if target.startswith('xl/') else f'xl/{target}'

        shared = []
        if 'xl/sharedStrings.xml' in z.namelist():
            for si in ET.fromstring(z.read('xl/sharedStrings.xml')).findall('m:si', _NS):
                shared.append(_text(si))

        with z.open(target) as fh:
            for _, el in ET.iterparse(fh):
                if el.tag != f"{{{_NS['m']}}}row":
                    continue
                cells = {}
                for c in el.findall('m:c', _NS):
                    kind = c.get('t')
                    if kind == 'inlineStr':
                        value = _text(c)
                    else:
                        v = c.find('m:v', _NS)
                        value = v.text if v is not None and v.text is not None else ''
                        if kind == 's' and value != '':
                            value = shared[int(value)]
                    cells[_col_index(c.get('r'))] = value.strip()
                el.clear()
                if cells:
                    width = max(cells) + 1
                    yield [cells.get(i, '') for i in range(width)]
