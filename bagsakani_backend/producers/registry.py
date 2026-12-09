"""
CSV import of an official list (RSBSA, FishR, ...) for one municipality.

Re-uploading the same file changes nothing (rows are keyed by municipality,
list type and the keyed hash of the number), so an MAO can upload the full
list again every month without making duplicates.

DATA PRIVACY: the RSBSA / FishR list is personal data of the LGU / DA.
Upload it only under a data-sharing agreement (Data Privacy Act, RA 10173).
"""
import csv
import io
from datetime import date

from django.db import transaction

from .models import RegistryEntry, RegistryImport, RegistryType, Sector
from .services import hash_reference, name_key, normalise_reference

TEMPLATE_HEADER = ['reference_number', 'full_name', 'barangay', 'birth_date', 'sectors']
TEMPLATE_EXAMPLE = ['06-30-12-008-00001', 'Juan Dela Cruz', 'Poblacion', '1970-05-21', 'CROPS;LIVESTOCK']
MAX_BYTES = 5 * 1024 * 1024
MAX_ROWS = 50_000
MAX_REPORTED_ERRORS = 50


def template_csv():
    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow(TEMPLATE_HEADER)
    writer.writerow(TEMPLATE_EXAMPLE)
    return out.getvalue()


class ImportRefused(Exception):
    pass


def _decode(raw):
    for encoding in ('utf-8-sig', 'cp1252'):
        try:
            return raw.decode(encoding)
        except UnicodeDecodeError:
            continue
    raise ImportRefused('The file is not a readable CSV (save it as "CSV UTF-8" from Excel).')


def _parse_date(text):
    text = (text or '').strip()
    if not text:
        return None
    try:
        return date.fromisoformat(text)
    except ValueError:
        pass
    for sep in ('/', '-'):
        parts = text.split(sep)
        if len(parts) == 3 and all(p.isdigit() for p in parts):
            month, day, year = (int(p) for p in parts)  # Philippine forms write MM/DD/YYYY
            try:
                return date(year, month, day)
            except ValueError:
                return 'bad'
    return 'bad'


def _parse_sectors(text):
    valid = set(Sector.values)
    found = []
    for piece in (text or '').replace(',', ';').split(';'):
        value = piece.strip().upper()
        if value in valid and value not in found:
            found.append(value)
    return found


@transaction.atomic
def import_csv(uploaded, municipality, registry_type, source, user):
    if registry_type not in RegistryType.values:
        raise ImportRefused('Choose which list this is.')
    raw = uploaded.read(MAX_BYTES + 1)
    if len(raw) > MAX_BYTES:
        raise ImportRefused('The file is larger than 5 MB. Split it into smaller files.')
    reader = csv.DictReader(io.StringIO(_decode(raw)))
    headers = [h.strip().lower() for h in (reader.fieldnames or [])]
    if 'reference_number' not in headers or 'full_name' not in headers:
        raise ImportRefused('The first row must have the columns reference_number and full_name (download the template).')
    reader.fieldnames = headers

    batch = RegistryImport.objects.create(
        municipality=municipality, registry_type=registry_type, source=source,
        filename=getattr(uploaded, 'name', '')[:255], uploaded_by=user,
    )
    existing = {
        e.reference_hash: e
        for e in RegistryEntry.objects.filter(municipality=municipality, registry_type=registry_type)
    }
    errors, seen = [], set()
    total = created = updated = unchanged = 0

    for line_no, row in enumerate(reader, start=2):
        total += 1
        if total > MAX_ROWS:
            raise ImportRefused(f'More than {MAX_ROWS} rows. Split the file.')

        def err(message):
            if len(errors) < MAX_REPORTED_ERRORS:
                errors.append({'line': line_no, 'error': message})

        number = normalise_reference(row.get('reference_number'))
        full_name = ' '.join((row.get('full_name') or '').split())
        if not number:
            err('No reference number.')
            continue
        if not full_name:
            err('No name.')
            continue
        birth = _parse_date(row.get('birth_date'))
        if birth == 'bad':
            err('Birth date not understood (use YYYY-MM-DD).')
            birth = None
        ref_hash = hash_reference(registry_type, number)
        if ref_hash in seen:
            err('The same number appears twice in this file; the first row was kept.')
            continue
        seen.add(ref_hash)
        values = {
            'reference_number': number,
            'full_name': full_name[:255],
            'name_key': name_key(full_name)[:255],
            'birth_date': birth,
            'barangay': ' '.join((row.get('barangay') or '').split())[:120],
            'sectors': _parse_sectors(row.get('sectors')),
        }
        entry = existing.get(ref_hash)
        if entry is None:
            RegistryEntry.objects.create(
                municipality=municipality, registry_type=registry_type, reference_hash=ref_hash,
                source=source, import_batch=batch, **values,
            )
            created += 1
        elif any(getattr(entry, k) != v for k, v in values.items()):
            for k, v in values.items():
                setattr(entry, k, v)
            entry.source = source
            entry.import_batch = batch
            entry.save()
            updated += 1
        else:
            unchanged += 1

    batch.rows_total = total
    batch.rows_created = created
    batch.rows_updated = updated
    batch.rows_unchanged = unchanged
    batch.errors = errors
    batch.save()
    return batch
