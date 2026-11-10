"""
Ingestion: documents folder -> extracted text -> chunks -> embeddings -> database.

Folder layout (under settings.AI_KB_DOCUMENTS_DIR):

    public/<category>/<file>    readable by everyone
    sellers/<category>/<file>   readable by approved sellers (and admins)
    admin/<category>/<file>     readable by administrators only

The top-level folder decides the audience. Markdown front matter may make a
document *more* restricted (`audience: sellers`), never less. The category is
the front matter `category`, else the second-level folder name, else
"general". The title is the front matter `title`, else the first `# Heading`,
else the file name.

Re-indexing rules:
  * an unchanged file (same bytes, chunker version and embedding model) is
    skipped without any API call;
  * a changed file is re-chunked; chunks whose exact text was embedded before
    with the same model reuse that vector, so only new text is sent to the
    embedding provider;
  * identical chunks inside one document are stored once;
  * embeddings are computed before the database transaction, and the old
    chunks are replaced only when every new vector is ready -- a provider
    outage leaves the previous index intact.
"""
import hashlib
import logging
import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional

from django.conf import settings
from django.db import DatabaseError, transaction
from django.utils import timezone

from ai_services.embeddings import EmbeddingError, EmbeddingProvider, get_embedding_provider

from . import chunking, loaders, security
from .models import AUDIENCE_RANK, Audience, KnowledgeChunk, KnowledgeDocument

logger = logging.getLogger(__name__)

AUDIENCE_FOLDERS = {'public': Audience.PUBLIC, 'sellers': Audience.SELLER, 'admin': Audience.ADMIN}
_AUDIENCE_WORDS = {
    'public': Audience.PUBLIC, 'everyone': Audience.PUBLIC,
    'seller': Audience.SELLER, 'sellers': Audience.SELLER,
    'admin': Audience.ADMIN, 'admins': Audience.ADMIN,
}


@dataclass
class IngestResult:
    source_path: str
    action: str  # indexed | unchanged | would_index | no_text | rejected | skipped | failed
    detail: str = ''
    chunks: int = 0
    embedded: int = 0
    reused: int = 0


@dataclass
class IngestSummary:
    results: List[IngestResult] = field(default_factory=list)
    pruned: List[str] = field(default_factory=list)
    orphaned: List[str] = field(default_factory=list)

    def count(self, action: str) -> int:
        return sum(1 for r in self.results if r.action == action)

    @property
    def has_failures(self) -> bool:
        return any(r.action == 'failed' for r in self.results)


def documents_root() -> Path:
    return Path(settings.AI_KB_DOCUMENTS_DIR).resolve()


def _sha256(data) -> str:
    if isinstance(data, str):
        data = data.encode('utf-8')
    return hashlib.sha256(data).hexdigest()


def _slug(value: str) -> str:
    cleaned = ''.join(ch if ch.isalnum() else '-' for ch in (value or '').strip().lower())
    return '-'.join(part for part in cleaned.split('-') if part)[:100] or 'general'


def embedding_input(title: str, section: str, content: str) -> str:
    """The exact text sent to the embedding model for one chunk."""
    header = f'Title: {title}'
    if section:
        header += f'\nSection: {section}'
    return f'{header}\n\n{content}'


@dataclass
class _Metadata:
    source_path: str
    title: str
    category: str
    audience: str
    file_type: str


def _metadata(relative: Path, file_type: str, extracted: loaders.ExtractedDocument) -> _Metadata:
    parts = relative.parts
    audience = AUDIENCE_FOLDERS.get(parts[0]) if len(parts) > 1 else None
    if audience is None:
        raise security.ForbiddenDocumentError('Files must be inside the public/, sellers/ or admin/ folder.')

    front = extracted.front_matter
    requested = _AUDIENCE_WORDS.get((front.get('audience') or '').strip().lower())
    if requested is not None:
        if AUDIENCE_RANK[requested] >= AUDIENCE_RANK[audience]:
            audience = requested
        else:
            logger.warning('%s: front matter audience "%s" is wider than its folder; the folder (%s) wins.',
                           relative.as_posix(), front.get('audience'), audience)

    category = _slug(front.get('category') or (parts[1] if len(parts) > 2 else 'general'))
    title = (front.get('title') or extracted.first_heading
             or relative.stem.replace('-', ' ').replace('_', ' ').strip().title())[:255]
    return _Metadata(
        source_path=relative.as_posix(), title=title, category=category,
        audience=audience, file_type=file_type,
    )


class KnowledgeBaseIngestor:
    def __init__(self, provider: Optional[EmbeddingProvider] = None, root: Optional[Path] = None,
                 force: bool = False, dry_run: bool = False):
        self.root = (root or documents_root()).resolve()
        self.force = force
        self.dry_run = dry_run
        self._provider = provider
        self.chunk_size = int(getattr(settings, 'AI_KB_CHUNK_SIZE', 1200))
        self.chunk_overlap = int(getattr(settings, 'AI_KB_CHUNK_OVERLAP', 150))
        self.max_file_bytes = int(float(getattr(settings, 'AI_KB_MAX_FILE_MB', 10)) * 1024 * 1024)
        self.max_chunks = int(getattr(settings, 'AI_KB_MAX_CHUNKS_PER_DOCUMENT', 500))

    @property
    def provider(self) -> EmbeddingProvider:
        if self._provider is None:
            self._provider = get_embedding_provider()
        return self._provider

    def _provider_identity(self) -> Optional[str]:
        if not self.dry_run:
            return self.provider.identity
        try:
            return self.provider.identity
        except EmbeddingError:
            return None

    # ── Discovery ──────────────────────────────────────────────────────

    def discover(self, paths: Optional[List[Path]] = None) -> List[Path]:
        """Candidate files. Explicit paths may be files or folders inside the root."""
        if not self.root.is_dir():
            raise FileNotFoundError(f'Knowledge-base folder not found: {self.root}')
        starts = [Path(p) for p in paths] if paths else [self.root / name for name in AUDIENCE_FOLDERS]
        found = set()
        for start in starts:
            start = start if start.is_absolute() else (Path.cwd() / start)
            if start.is_file():
                found.add(start.resolve())
            elif start.is_dir():
                for dirpath, dirnames, filenames in os.walk(start):
                    dirnames[:] = sorted(d for d in dirnames if not d.startswith(('.', '_')))
                    for name in filenames:
                        if not name.startswith('.'):  # .gitkeep, .DS_Store, editor swap files
                            found.add((Path(dirpath) / name).resolve())
            elif paths:
                raise FileNotFoundError(f'Not found: {start}')
        return sorted(found)

    # ── One file ───────────────────────────────────────────────────────

    def ingest_file(self, path: Path) -> IngestResult:
        try:
            resolved = security.check_path(path, self.root)
        except security.ForbiddenDocumentError as exc:
            shown = self._display(path)
            logger.info('Skipped %s: %s', shown, exc)
            return IngestResult(shown, 'skipped', str(exc))

        relative = resolved.relative_to(self.root)
        source_path = relative.as_posix()
        try:
            size = resolved.stat().st_size
            if size > self.max_file_bytes:
                return IngestResult(source_path, 'skipped',
                                    f'File is {size // 1024} KB; the limit is AI_KB_MAX_FILE_MB.')
            raw = resolved.read_bytes()
        except OSError as exc:
            logger.warning('Could not read %s: %s', source_path, type(exc).__name__)
            return IngestResult(source_path, 'failed', f'Could not read the file ({type(exc).__name__}).')

        file_hash = _sha256(raw)
        file_type = security.file_type_for(resolved)
        existing = self._existing(source_path)
        if existing is not None and not self.force and self._is_unchanged(existing, file_hash):
            return IngestResult(source_path, 'unchanged', chunks=existing.chunk_count)

        # Extract and screen the text before anything is stored or sent out.
        try:
            extracted = loaders.extract(resolved, file_type, raw)
            meta = _metadata(relative, file_type, extracted)
        except security.ForbiddenDocumentError as exc:
            return IngestResult(source_path, 'skipped', str(exc))
        except loaders.NoExtractableTextError as exc:
            return self._record_unusable(source_path, relative, file_type, file_hash,
                                         KnowledgeDocument.Status.NO_TEXT, str(exc), 'no_text')
        except loaders.ExtractionError as exc:
            return self._record_unusable(source_path, relative, file_type, file_hash,
                                         KnowledgeDocument.Status.FAILED, str(exc), 'failed')

        secret_rule = security.find_secret(extracted.text)
        if secret_rule:
            detail = f'Refused: the text looks like it contains a credential ({secret_rule}). Remove it and re-run.'
            logger.warning('%s: %s', source_path, detail)
            return self._record_unusable(source_path, relative, file_type, file_hash,
                                         KnowledgeDocument.Status.REJECTED, detail, 'rejected')

        chunks = self._chunk(extracted)
        if not chunks:
            return self._record_unusable(source_path, relative, file_type, file_hash,
                                         KnowledgeDocument.Status.NO_TEXT, 'No chunks were produced.', 'no_text')
        if len(chunks) > self.max_chunks:
            return IngestResult(source_path, 'skipped',
                                f'{len(chunks)} chunks exceed AI_KB_MAX_CHUNKS_PER_DOCUMENT ({self.max_chunks}).')

        # Deduplicate identical chunks within the document.
        prepared, seen = [], set()
        for chunk in chunks:
            text = embedding_input(meta.title, chunk.section, chunk.content)
            digest = _sha256(text)
            if digest in seen:
                continue
            seen.add(digest)
            prepared.append((chunk, text, digest))
        duplicates = len(chunks) - len(prepared)
        if duplicates:
            logger.info('%s: %s duplicate chunk(s) dropped.', source_path, duplicates)

        if self.dry_run:
            return IngestResult(source_path, 'would_index', f'{meta.audience} / {meta.category} / "{meta.title}"',
                                chunks=len(prepared))

        provider = self.provider
        identity = provider.identity
        reusable: Dict[str, list] = {}
        for digest, vector in (KnowledgeChunk.objects
                               .filter(content_hash__in=[d for _, _, d in prepared],
                                       embedding_model=identity, embedding__isnull=False)
                               .values_list('content_hash', 'embedding')):
            reusable.setdefault(digest, list(vector))

        missing = [(text, digest) for _, text, digest in prepared if digest not in reusable]
        if missing:
            try:
                vectors = provider.embed_documents([text for text, _ in missing])
            except EmbeddingError as exc:
                logger.error('%s: embedding failed, previous index kept: %s', source_path, exc)
                return IngestResult(source_path, 'failed', f'Embedding failed: {exc}')
            for (_, digest), vector in zip(missing, vectors):
                reusable[digest] = vector

        self._store(meta, file_hash, extracted.page_count, prepared, reusable, identity)
        logger.info('Indexed %s: %s chunks (%s embedded, %s reused).',
                    source_path, len(prepared), len(missing), len(prepared) - len(missing))
        return IngestResult(source_path, 'indexed', chunks=len(prepared),
                            embedded=len(missing), reused=len(prepared) - len(missing))

    def _existing(self, source_path: str) -> Optional[KnowledgeDocument]:
        try:
            return KnowledgeDocument.objects.filter(source_path=source_path).first()
        except DatabaseError:
            # A dry run may check documents before `migrate` has created the tables.
            if self.dry_run:
                return None
            raise

    def _is_unchanged(self, doc: KnowledgeDocument, file_hash: str) -> bool:
        if doc.content_hash != file_hash or doc.chunker_version != chunking.CHUNKER_VERSION:
            return False
        if doc.status in (KnowledgeDocument.Status.NO_TEXT, KnowledgeDocument.Status.REJECTED):
            return True
        if doc.status != KnowledgeDocument.Status.INDEXED:
            return False
        identity = self._provider_identity()
        return identity is None or doc.embedding_model == identity

    def _chunk(self, extracted: loaders.ExtractedDocument) -> List[chunking.Chunk]:
        if extracted.file_type == 'md':
            return chunking.chunk_markdown(extracted.text, self.chunk_size, self.chunk_overlap)
        if extracted.file_type == 'pdf':
            return chunking.chunk_pages(extracted.pages, self.chunk_size, self.chunk_overlap)
        return chunking.chunk_text(extracted.text, self.chunk_size, self.chunk_overlap)

    def _store(self, meta, file_hash, page_count, prepared, vectors, identity):
        now = timezone.now()
        with transaction.atomic():
            doc = KnowledgeDocument.objects.select_for_update().filter(source_path=meta.source_path).first()
            if doc is None:
                doc = KnowledgeDocument(source_path=meta.source_path)
            doc.title = meta.title
            doc.category = meta.category
            doc.audience = meta.audience
            doc.file_type = meta.file_type
            doc.content_hash = file_hash
            doc.status = KnowledgeDocument.Status.INDEXED
            doc.status_detail = ''
            doc.chunk_count = len(prepared)
            doc.page_count = page_count
            doc.embedding_model = identity
            doc.chunker_version = chunking.CHUNKER_VERSION
            doc.indexed_at = now
            doc.save()
            doc.chunks.all().delete()
            KnowledgeChunk.objects.bulk_create([
                KnowledgeChunk(
                    document=doc,
                    chunk_index=index,
                    section=chunk.section[:500],
                    page_start=chunk.page_start,
                    page_end=chunk.page_end,
                    content=chunk.content,
                    content_hash=digest,
                    char_count=len(chunk.content),
                    embedding=vectors[digest],
                    embedding_model=identity,
                )
                for index, (chunk, _, digest) in enumerate(prepared)
            ])

    def _record_unusable(self, source_path, relative, file_type, file_hash, status, detail, action):
        """Keeps a status row (so the admin can see why) and removes any old chunks."""
        logger.warning('%s: %s', source_path, detail)
        if not self.dry_run:
            parts = relative.parts
            audience = AUDIENCE_FOLDERS.get(parts[0], Audience.ADMIN) if len(parts) > 1 else Audience.ADMIN
            with transaction.atomic():
                doc, _ = KnowledgeDocument.objects.select_for_update().get_or_create(
                    source_path=source_path,
                    defaults={'title': relative.stem[:255], 'category': _slug(parts[1] if len(parts) > 2 else ''),
                              'audience': audience, 'file_type': file_type, 'content_hash': file_hash,
                              'status': status},
                )
                doc.content_hash = file_hash
                doc.status = status
                doc.status_detail = detail[:500]
                doc.chunk_count = 0
                doc.chunker_version = chunking.CHUNKER_VERSION
                doc.indexed_at = None
                doc.save()
                doc.chunks.all().delete()
        return IngestResult(source_path, action, detail)

    def _display(self, path: Path) -> str:
        try:
            return Path(path).resolve().relative_to(self.root).as_posix()
        except ValueError:
            return Path(path).name

    # ── Whole run ──────────────────────────────────────────────────────

    def run(self, paths: Optional[List[Path]] = None, prune: bool = False) -> IngestSummary:
        summary = IngestSummary()
        for path in self.discover(paths):
            try:
                summary.results.append(self.ingest_file(path))
            except Exception:  # one bad file must not stop the run
                logger.exception('Unexpected error while ingesting %s.', self._display(path))
                summary.results.append(IngestResult(self._display(path), 'failed', 'Unexpected error; see the log.'))

        try:
            missing = [doc.source_path for doc in KnowledgeDocument.objects.only('source_path')
                       if not (self.root / doc.source_path).is_file()]
        except DatabaseError:
            if not self.dry_run:
                raise
            missing = []
        if prune and not self.dry_run and missing:
            KnowledgeDocument.objects.filter(source_path__in=missing).delete()
            summary.pruned = missing
            logger.info('Pruned %s document(s) whose source file is gone.', len(missing))
        else:
            summary.orphaned = missing
        return summary
