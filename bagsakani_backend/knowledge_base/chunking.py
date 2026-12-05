"""
Splits extracted text into chunks that each make sense on their own.

Markdown is split at headings first, so a chunk never mixes two sections, and
every chunk remembers its heading path ("Payment Policy > GCash"). Inside a
section, paragraphs are packed up to AI_KB_CHUNK_SIZE characters; a paragraph
that is too long on its own is split at sentence boundaries, then at word
boundaries. Consecutive chunks of the same section share up to
AI_KB_CHUNK_OVERLAP characters of trailing text so an answer that straddles a
boundary can still be found. PDF chunks keep their page range.

Bump CHUNKER_VERSION whenever the output for the same input changes; the
ingestion command then re-chunks every document once.
"""
import re
from dataclasses import dataclass
from typing import Iterable, List, Optional, Tuple

CHUNKER_VERSION = '1'

_HEADING = re.compile(r'^(#{1,6})\s+(.+?)\s*#*\s*$')
_FENCE = re.compile(r'^\s*(```|~~~)')
_SENTENCE_END = re.compile(r'(?<=[.!?])\s+(?=[A-Z0-9"“(\[])')


@dataclass
class Chunk:
    content: str
    section: str = ''
    page_start: Optional[int] = None
    page_end: Optional[int] = None


@dataclass
class _Block:
    text: str
    section: str
    page: Optional[int] = None


def _sections_from_markdown(text: str) -> List[Tuple[str, str]]:
    """(heading path, body) pairs. Headings inside code fences are ignored."""
    sections: List[Tuple[str, str]] = []
    path: List[Tuple[int, str]] = []
    buffer: List[str] = []
    in_fence = False

    def flush():
        body = '\n'.join(buffer).strip()
        if body:
            sections.append((' > '.join(title for _, title in path), body))
        buffer.clear()

    for line in text.split('\n'):
        if _FENCE.match(line):
            in_fence = not in_fence
            buffer.append(line)
            continue
        match = None if in_fence else _HEADING.match(line)
        if match:
            flush()
            level = len(match.group(1))
            path[:] = [(lvl, t) for lvl, t in path if lvl < level]
            path.append((level, match.group(2).strip()))
        else:
            buffer.append(line)
    flush()
    return sections


def _paragraphs(text: str) -> List[str]:
    return [p.strip() for p in re.split(r'\n\s*\n', text) if p.strip()]


def _split_long(paragraph: str, limit: int) -> List[str]:
    """Splits one oversized paragraph at sentence, then word, boundaries."""
    if len(paragraph) <= limit:
        return [paragraph]
    pieces: List[str] = []
    current = ''
    for sentence in _SENTENCE_END.split(paragraph):
        candidate = f'{current} {sentence}'.strip() if current else sentence
        if len(candidate) <= limit:
            current = candidate
            continue
        if current:
            pieces.append(current)
        if len(sentence) <= limit:
            current = sentence
        else:
            words, current = sentence.split(), ''
            for word in words:
                candidate = f'{current} {word}'.strip()
                if len(candidate) <= limit or not current:
                    current = candidate
                else:
                    pieces.append(current)
                    current = word
    if current:
        pieces.append(current)
    return pieces


def _tail(text: str, overlap: int) -> str:
    """Up to `overlap` trailing characters, starting at a word boundary."""
    if overlap <= 0 or len(text) <= overlap:
        return '' if overlap <= 0 else text
    tail = text[-overlap:]
    space = tail.find(' ')
    return tail[space + 1:] if space != -1 else tail


def _pack(blocks: Iterable[_Block], size: int, overlap: int) -> List[Chunk]:
    chunks: List[Chunk] = []
    parts: List[str] = []
    pages: List[int] = []
    section: Optional[str] = None

    def emit(carry: bool):
        nonlocal parts, pages
        if not parts:
            return ''
        content = '\n\n'.join(parts).strip()
        chunks.append(Chunk(
            content=content,
            section=section or '',
            page_start=min(pages) if pages else None,
            page_end=max(pages) if pages else None,
        ))
        tail = _tail(content, overlap) if carry else ''
        parts, pages = ([tail] if tail else []), (pages[-1:] if tail and pages else [])
        return tail

    for block in blocks:
        if section is not None and block.section != section:
            emit(carry=False)
            parts, pages = [], []
        section = block.section
        for piece in _split_long(block.text, size):
            current_len = len('\n\n'.join(parts))
            if parts and current_len + 2 + len(piece) > size:
                emit(carry=True)
                # A carried tail plus a full-size piece would overflow; drop the tail.
                if parts and len(parts[0]) + 2 + len(piece) > size:
                    parts, pages = [], []
            parts.append(piece)
            if block.page is not None:
                pages.append(block.page)
    emit(carry=False)
    return [c for c in chunks if c.content]


def chunk_markdown(text: str, size: int, overlap: int) -> List[Chunk]:
    blocks = [
        _Block(text=paragraph, section=section)
        for section, body in _sections_from_markdown(text)
        for paragraph in _paragraphs(body)
    ]
    return _pack(blocks, size, overlap)


def chunk_text(text: str, size: int, overlap: int) -> List[Chunk]:
    return _pack((_Block(text=p, section='') for p in _paragraphs(text)), size, overlap)


def chunk_pages(pages: List[Tuple[int, str]], size: int, overlap: int) -> List[Chunk]:
    blocks = (
        _Block(text=paragraph, section='', page=number)
        for number, page_text in pages
        for paragraph in _paragraphs(page_text)
    )
    return _pack(blocks, size, overlap)
