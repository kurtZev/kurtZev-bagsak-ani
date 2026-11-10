"""
Text extraction for knowledge-base files.

Markdown and TXT are read as UTF-8. Markdown may start with a front-matter
block of simple `key: value` lines between `---` markers (title, category,
audience). PDFs are read page by page with pypdf; a PDF without a text layer
(a scan or a photo) raises NoExtractableTextError instead of producing empty
or garbage chunks. No OCR is attempted.
"""
import logging
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Tuple

logger = logging.getLogger(__name__)


class ExtractionError(Exception):
    """The file could not be read. The message is safe to print."""


class NoExtractableTextError(ExtractionError):
    pass


@dataclass
class ExtractedDocument:
    text: str
    file_type: str
    # (page number starting at 1, page text) for PDFs; empty otherwise.
    pages: List[Tuple[int, str]] = field(default_factory=list)
    front_matter: Dict[str, str] = field(default_factory=dict)
    first_heading: Optional[str] = None

    @property
    def page_count(self) -> Optional[int]:
        return len(self.pages) if self.file_type == 'pdf' else None


_FRONT_MATTER = re.compile(r'\A---\s*\n(.*?)\n---\s*(\n|\Z)', re.DOTALL)
_H1 = re.compile(r'^#\s+(.+?)\s*#*\s*$', re.MULTILINE)
# A page needs at least this many letters to count as having real text.
MIN_LETTERS_PER_DOCUMENT = 40


def _decode(raw: bytes) -> str:
    try:
        return raw.decode('utf-8-sig')
    except UnicodeDecodeError:
        logger.warning('File is not valid UTF-8; undecodable bytes were replaced.')
        return raw.decode('utf-8', errors='replace')


def parse_front_matter(text: str) -> Tuple[Dict[str, str], str]:
    match = _FRONT_MATTER.match(text)
    if not match:
        return {}, text
    values = {}
    for line in match.group(1).splitlines():
        if ':' not in line or line.lstrip().startswith('#'):
            continue
        key, value = line.split(':', 1)
        values[key.strip().lower()] = value.strip().strip('"\'')
    return values, text[match.end():]


def _normalize_whitespace(text: str) -> str:
    text = text.replace('\r\n', '\n').replace('\r', '\n').replace('\x00', '')
    text = re.sub(r'[ \t\f\v]+\n', '\n', text)
    return re.sub(r'\n{3,}', '\n\n', text).strip()


def _letter_count(text: str) -> int:
    return sum(1 for ch in text if ch.isalpha())


def extract(path: Path, file_type: str, raw: bytes) -> ExtractedDocument:
    if file_type in ('md', 'txt'):
        text = _decode(raw)
        front_matter, body = parse_front_matter(text) if file_type == 'md' else ({}, text)
        body = _normalize_whitespace(body)
        heading = None
        if file_type == 'md':
            match = _H1.search(body)
            heading = match.group(1).strip() if match else None
        if _letter_count(body) < MIN_LETTERS_PER_DOCUMENT:
            raise NoExtractableTextError('The file has too little text to index.')
        return ExtractedDocument(text=body, file_type=file_type, front_matter=front_matter, first_heading=heading)

    if file_type == 'pdf':
        return _extract_pdf(raw)

    raise ExtractionError(f'Unsupported file type "{file_type}".')


def _extract_pdf(raw: bytes) -> ExtractedDocument:
    import io

    try:
        from pypdf import PdfReader
        from pypdf.errors import PdfReadError
    except ImportError as exc:  # pragma: no cover - dependency is in requirements.txt
        raise ExtractionError('pypdf is not installed; PDF files cannot be read.') from exc

    from django.conf import settings
    max_pages = int(getattr(settings, 'AI_KB_MAX_PDF_PAGES', 300))

    try:
        reader = PdfReader(io.BytesIO(raw))
        if reader.is_encrypted:
            # Some PDFs are "encrypted" with an empty user password only.
            try:
                if not reader.decrypt(''):
                    raise ExtractionError('The PDF is password-protected.')
            except Exception as exc:
                raise ExtractionError('The PDF is password-protected.') from exc
        page_total = len(reader.pages)
        if page_total > max_pages:
            raise ExtractionError(f'The PDF has {page_total} pages; the limit is {max_pages} (AI_KB_MAX_PDF_PAGES).')

        pages = []
        for number, page in enumerate(reader.pages, start=1):
            try:
                page_text = page.extract_text() or ''
            except Exception:
                logger.warning('Could not read text from PDF page %s; the page was skipped.', number)
                page_text = ''
            pages.append((number, _normalize_whitespace(page_text)))
    except ExtractionError:
        raise
    except (PdfReadError, ValueError, KeyError, TypeError, OSError) as exc:
        raise ExtractionError(f'The PDF could not be read ({type(exc).__name__}).') from exc

    text = '\n\n'.join(t for _, t in pages if t)
    if _letter_count(text) < MIN_LETTERS_PER_DOCUMENT:
        raise NoExtractableTextError(
            'The PDF has no readable text layer (it may be a scan or an image). OCR is not supported.'
        )
    empty = sum(1 for _, t in pages if _letter_count(t) == 0)
    if empty:
        logger.info('PDF has %s of %s pages without readable text; those pages were skipped.', empty, len(pages))
    return ExtractedDocument(text=text, file_type='pdf', pages=pages)
