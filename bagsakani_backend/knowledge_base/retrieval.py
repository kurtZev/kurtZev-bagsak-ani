"""
Retrieval: user question -> query embedding -> nearest knowledge-base chunks.

Access is decided here, in SQL, before any text leaves the database:
  * anonymous users and buyers only see PUBLIC documents;
  * approved sellers also see SELLER documents;
  * administrators see everything.
Only INDEXED documents and chunks embedded by the currently configured
provider identity are searched, so vectors from different models are never
compared.

On PostgreSQL the ranking uses pgvector's cosine distance (`<=>`). On any
other database (the SQLite test database) the same ranking is computed in
Python over the permitted chunks.

Hybrid re-rank: embedding scores of short policy chunks are compressed (every
document mentions "BagsakAni"), so a wider pool of vector candidates is
re-ranked with small lexical bonuses: whole-word query keywords found in the
document title / section heading or in the content, and a "what is X" question
matching an "X is ..." sentence. Bonuses only reorder; `score` stays the
cosine similarity and `min_score` applies to it.
"""
import logging
import math
import re
from dataclasses import dataclass
from typing import Iterable, List, Optional, Set

from django.conf import settings
from django.db import connection

from ai_services.embeddings import EmbeddingProvider, get_embedding_provider

from .models import Audience, KnowledgeChunk, KnowledgeDocument

logger = logging.getLogger(__name__)

MAX_QUERY_CHARS = 2000
MAX_TOP_K = 20

_WORD = re.compile(r'[a-z0-9ñ]+')
_STOPWORDS = frozenset(
    'the a an and or of to in on for is are was be how do does did i my me what which who whom can could will '
    'would should with from at by it its this that these those your you we our about there their they has have '
    'ano ang ng sa mga paano ko ba na po si ni kay ito iyan yung nang'.split())
_BRAND_WORDS = frozenset({'bagsakani', 'bagsak', 'ani'})
_DEFINITION_QUESTION = re.compile(r'^\s*(?:what|ano)\s+(?:is|are|ang)\s+(?:a\s+|an\s+|the\s+)?(.+?)\s*[?.!]*\s*$', re.I)


class RetrievalError(Exception):
    """The question could not be searched. The message is safe to show."""


@dataclass
class RetrievedChunk:
    document_id: int
    title: str
    category: str
    audience: str
    source_path: str
    section: str
    chunk_index: int
    page_start: Optional[int]
    page_end: Optional[int]
    content: str
    score: float  # cosine similarity, 1.0 = identical direction

    def citation(self) -> str:
        # Markdown sections already start with the document's H1, usually the title.
        if self.section and self.section.startswith(self.title):
            label = self.section
        else:
            label = ' > '.join(part for part in (self.title, self.section) if part)
        if self.page_start:
            pages = (f'p. {self.page_start}' if self.page_start == self.page_end
                     else f'pp. {self.page_start}-{self.page_end}')
            label += f' ({pages})'
        return label


def audiences_for_user(user) -> Set[str]:
    """The audiences a user may read. Unknown or anonymous users get PUBLIC only."""
    allowed = {Audience.PUBLIC}
    if user is None or not getattr(user, 'is_authenticated', False):
        return allowed
    if getattr(user, 'is_admin_user', False):
        return {Audience.PUBLIC, Audience.SELLER, Audience.ADMIN}
    profile = getattr(user, 'seller_profile', None) if hasattr(user, 'seller_profile') else None
    if profile is not None and getattr(profile, 'is_approved', False):
        allowed.add(Audience.SELLER)
    return allowed


def cached_query_embedding(provider: EmbeddingProvider, query: str):
    """embed_query() with a Django-cache layer keyed by provider identity and a hash of the text."""
    import hashlib

    from django.core.cache import cache

    ttl = int(getattr(settings, 'AI_EMBEDDING_QUERY_CACHE_SECONDS', 0))
    if ttl <= 0:
        return provider.embed_query(query)
    key = 'kb:qemb:' + hashlib.sha256(f'{provider.identity}\x00{query}'.encode('utf-8')).hexdigest()
    try:
        hit = cache.get(key)
    except Exception:
        hit = None
    if hit is not None:
        return hit
    vector = provider.embed_query(query)
    try:
        cache.set(key, vector, ttl)
    except Exception:
        pass
    return vector


def _cosine(a, b) -> float:
    dot = sum(x * y for x, y in zip(a, b))
    norm = math.sqrt(sum(x * x for x in a)) * math.sqrt(sum(y * y for y in b))
    return dot / norm if norm else 0.0


def _keywords(query: str) -> List[str]:
    words = []
    for word in _WORD.findall(query.lower()):
        if len(word) >= 2 and word not in _STOPWORDS and word not in _BRAND_WORDS and word not in words:
            words.append(word)
    return words


def _has_word(word: str, text: str) -> bool:
    return re.search(r'(?<![a-z0-9ñ])' + re.escape(word) + r'(?![a-z0-9ñ])', text) is not None


def lexical_bonus(query: str, title: str, section: str, content: str) -> float:
    """Re-rank bonus for one chunk; 0.0 when the query has no usable keywords."""
    heading_weight = float(getattr(settings, 'AI_KB_RERANK_HEADING_WEIGHT', 0.2))
    content_weight = float(getattr(settings, 'AI_KB_RERANK_CONTENT_WEIGHT', 0.05))
    definition_weight = float(getattr(settings, 'AI_KB_RERANK_DEFINITION_WEIGHT', 0.1))
    bonus = 0.0
    keywords = _keywords(query)
    if keywords:
        heading = f'{title} {section}'.lower()
        body = content.lower()
        bonus += heading_weight * sum(_has_word(k, heading) for k in keywords) / len(keywords)
        bonus += content_weight * sum(_has_word(k, body) for k in keywords) / len(keywords)
    match = _DEFINITION_QUESTION.match(query)
    if match:
        subject = match.group(1).strip().lower()
        if subject and re.search(r'(?<![a-z0-9ñ])' + re.escape(subject) + r'\s+(?:is|are)\s', content.lower()):
            bonus += definition_weight
    return bonus


def search(query: str, audiences: Iterable[str], top_k: Optional[int] = None, category: Optional[str] = None,
           min_score: Optional[float] = None, provider: Optional[EmbeddingProvider] = None) -> List[RetrievedChunk]:
    """
    The most relevant chunks the caller may read, best first.
    Pass `audiences=audiences_for_user(request.user)`; never take it from the client.
    """
    query = (query or '').strip()
    if not query:
        raise RetrievalError('The question is empty.')
    if len(query) > MAX_QUERY_CHARS:
        raise RetrievalError(f'The question is too long (maximum {MAX_QUERY_CHARS} characters).')

    allowed = {a for a in audiences if a in Audience.values}
    if not allowed:
        return []

    top_k = max(1, min(int(top_k or getattr(settings, 'AI_KB_TOP_K', 5)), MAX_TOP_K))
    min_score = float(getattr(settings, 'AI_KB_MIN_SCORE', 0.0) if min_score is None else min_score)
    provider = provider or get_embedding_provider()
    vector = cached_query_embedding(provider, query)  # EmbeddingError propagates to the caller

    chunks = (KnowledgeChunk.objects
              .filter(embedding_model=provider.identity, embedding__isnull=False,
                      document__status=KnowledgeDocument.Status.INDEXED,
                      document__audience__in=allowed)
              .select_related('document'))
    if category:
        chunks = chunks.filter(document__category=category)

    rerank = bool(getattr(settings, 'AI_KB_HYBRID_RERANK', True))
    pool = max(top_k * 4, int(getattr(settings, 'AI_KB_RERANK_POOL', 60))) if rerank else top_k

    if connection.vendor == 'postgresql':
        from pgvector.django import CosineDistance

        ranked = [(row, 1.0 - float(row.distance))
                  for row in chunks.annotate(distance=CosineDistance('embedding', vector)).order_by('distance')[:pool]]
    else:
        limit = int(getattr(settings, 'AI_KB_PYTHON_SEARCH_LIMIT', 5000))
        rows = list(chunks[:limit])
        if len(rows) == limit:
            logger.warning('Python vector search hit AI_KB_PYTHON_SEARCH_LIMIT (%s); results may be incomplete.', limit)
        ranked = sorted(((row, _cosine(row.embedding, vector)) for row in rows), key=lambda item: -item[1])[:pool]

    ranked = [(row, score) for row, score in ranked if score >= min_score]
    if rerank:
        ranked.sort(key=lambda item: -(item[1] + lexical_bonus(query, item[0].document.title, item[0].section,
                                                                item[0].content)))
    ranked = ranked[:top_k]

    results = []
    for row, score in ranked:
        doc = row.document
        results.append(RetrievedChunk(
            document_id=doc.id, title=doc.title, category=doc.category, audience=doc.audience,
            source_path=doc.source_path, section=row.section, chunk_index=row.chunk_index,
            page_start=row.page_start, page_end=row.page_end, content=row.content, score=round(score, 4),
        ))
    return results


def search_for_user(user, query: str, **kwargs) -> List[RetrievedChunk]:
    """search() with the audiences derived from the authenticated user."""
    return search(query, audiences_for_user(user), **kwargs)
