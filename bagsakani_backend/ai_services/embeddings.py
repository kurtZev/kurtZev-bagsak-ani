"""
Text embedding providers for the BagsakAni knowledge base.

Configured only through the AI_EMBEDDING_* settings, which are kept apart from
the LLM / freshness settings (GEMINI_FRESHNESS_*): the embedding model can be
changed without touching the chat or scanner models, and vice versa.

Providers:
    gemini   Google Gemini embeddings via the google-genai SDK (production).
    hashing  Deterministic feature-hashing vectors computed locally. No network
             and no key. Meant for tests and offline development only: it
             matches shared words, not meaning.

Every vector is L2-normalized, so cosine distance is meaningful for any
output dimensionality. `provider.identity` ("gemini:<model>:<dims>") is stored
with each chunk; vectors from different identities are never compared.

Like the rest of ai_services, nothing here reads or writes the database. The
API key is never logged.
"""
import hashlib
import logging
import math
import re
from typing import List, Optional, Sequence

from django.conf import settings

from . import budget

logger = logging.getLogger(__name__)


# ── Errors ────────────────────────────────────────────────────────────────


class EmbeddingError(Exception):
    """Base class. `str(exc)` is safe to print in a management command."""


class EmbeddingNotConfiguredError(EmbeddingError):
    pass


class EmbeddingAuthError(EmbeddingError):
    pass


class EmbeddingRateLimitedError(EmbeddingError):
    pass


class EmbeddingUnavailableError(EmbeddingError):
    pass


class EmbeddingResponseError(EmbeddingError):
    pass


_KEY_LIKE = re.compile(r'(AIza[0-9A-Za-z_\-]{20,}|key=[^&\s]+)')


def _redact(text: str, limit: int = 300) -> str:
    return _KEY_LIKE.sub('[redacted]', text or '')[:limit]


def l2_normalize(vector: Sequence[float]) -> List[float]:
    norm = math.sqrt(sum(v * v for v in vector))
    if norm == 0:
        return [0.0 for _ in vector]
    return [float(v) / norm for v in vector]


# ── Providers ─────────────────────────────────────────────────────────────


class EmbeddingProvider:
    name = ''

    def __init__(self, model: str, dimensions: int, batch_size: int = 50):
        if dimensions <= 0:
            raise EmbeddingNotConfiguredError('AI_EMBEDDING_DIMENSIONS must be a positive integer.')
        self.model = model
        self.dimensions = dimensions
        self.batch_size = max(1, batch_size)

    @property
    def identity(self) -> str:
        return f'{self.name}:{self.model}:{self.dimensions}'

    def embed_documents(self, texts: Sequence[str], titles: Optional[Sequence[str]] = None) -> List[List[float]]:
        """Vectors for texts that will be stored and searched."""
        vectors: List[List[float]] = []
        for start in range(0, len(texts), self.batch_size):
            batch = list(texts[start:start + self.batch_size])
            batch_titles = list(titles[start:start + self.batch_size]) if titles else None
            vectors.extend(self._embed(batch, task='document', titles=batch_titles))
        return vectors

    def embed_query(self, text: str) -> List[float]:
        """Vector for a user question."""
        return self._embed([text], task='query')[0]

    def _embed(self, texts, task, titles=None):  # pragma: no cover - abstract
        raise NotImplementedError

    def _check(self, vectors, expected_count):
        if len(vectors) != expected_count:
            raise EmbeddingResponseError(
                f'The embedding provider returned {len(vectors)} vectors for {expected_count} texts.'
            )
        for vector in vectors:
            if len(vector) != self.dimensions:
                raise EmbeddingResponseError(
                    f'The embedding provider returned {len(vector)} dimensions; '
                    f'AI_EMBEDDING_DIMENSIONS is {self.dimensions}.'
                )
        return [l2_normalize(v) for v in vectors]


class HashingEmbeddingProvider(EmbeddingProvider):
    """Local feature hashing of lowercase word unigrams and bigrams."""

    name = 'hashing'
    _WORD = re.compile(r'[a-z0-9ñ]+')

    def _embed(self, texts, task, titles=None):
        vectors = []
        for text in texts:
            vector = [0.0] * self.dimensions
            words = self._WORD.findall((text or '').lower())
            features = words + [f'{a} {b}' for a, b in zip(words, words[1:])]
            for feature in features:
                digest = hashlib.blake2b(feature.encode('utf-8'), digest_size=8).digest()
                index = int.from_bytes(digest[:4], 'little') % self.dimensions
                sign = 1.0 if digest[4] & 1 else -1.0
                vector[index] += sign
            vectors.append(vector)
        return self._check(vectors, len(texts))


class GeminiEmbeddingProvider(EmbeddingProvider):
    name = 'gemini'

    _TASK_TYPES = {'document': 'RETRIEVAL_DOCUMENT', 'query': 'RETRIEVAL_QUERY'}

    def __init__(self, model, dimensions, api_key, timeout_seconds=30, batch_size=50):
        super().__init__(model, dimensions, batch_size)
        if not api_key:
            raise EmbeddingNotConfiguredError(
                'No embedding API key. Set AI_EMBEDDING_API_KEY (or GEMINI_API_KEY) in the server environment.'
            )
        try:
            from google import genai
            from google.genai import types
        except ImportError as exc:  # pragma: no cover - dependency is in requirements.txt
            raise EmbeddingNotConfiguredError('google-genai is not installed.') from exc
        self._types = types
        self.timeout_seconds = max(1, int(timeout_seconds))
        self._client = genai.Client(
            api_key=api_key,
            http_options=types.HttpOptions(
                timeout=self.timeout_seconds * 1000,
                retry_options=types.HttpRetryOptions(attempts=3, initial_delay=1.0, max_delay=8.0),
            ),
        )

    def _embed(self, texts, task, titles=None):
        types = self._types
        config_args = dict(task_type=self._TASK_TYPES[task], output_dimensionality=self.dimensions)
        # Inside a chat request, stay within its overall time budget (ai_services.budget).
        left = budget.remaining()
        if left is not None:
            if left < budget.MIN_CALL_SECONDS:
                raise EmbeddingUnavailableError('The request time budget was used up.')
            # One attempt only: there is no time for the client's own retries.
            config_args['http_options'] = types.HttpOptions(
                timeout=int(min(self.timeout_seconds, left) * 1000),
                retry_options=types.HttpRetryOptions(attempts=1))
        config = types.EmbedContentConfig(**config_args)
        try:
            response = self._client.models.embed_content(model=self.model, contents=list(texts), config=config)
        except Exception as exc:
            raise self._translate(exc) from exc

        embeddings = getattr(response, 'embeddings', None) or []
        vectors = [list(getattr(e, 'values', None) or []) for e in embeddings]
        return self._check(vectors, len(texts))

    def _translate(self, exc):
        import httpx
        from google.genai import errors as genai_errors

        if isinstance(exc, genai_errors.APIError):
            code = getattr(exc, 'code', None)
            message = _redact(getattr(exc, 'message', '') or '')
            logger.warning('Gemini embedding request failed: model=%s http=%s message=%s', self.model, code, message)
            if code == 429:
                return EmbeddingRateLimitedError('The embedding API rate limit was reached. Try again later.')
            if code in (401, 403) or (code == 400 and 'API key' in message):
                return EmbeddingAuthError('The embedding API key was rejected. Check AI_EMBEDDING_API_KEY.')
            if code == 404:
                return EmbeddingNotConfiguredError(
                    f'Embedding model "{self.model}" was not found. Check AI_EMBEDDING_MODEL.'
                )
            if code == 400:
                return EmbeddingResponseError(f'The embedding request was rejected: {message}')
            return EmbeddingUnavailableError('The embedding service is unavailable. Try again later.')
        if isinstance(exc, (httpx.HTTPError, OSError)):
            logger.warning('Gemini embedding network error: %s', type(exc).__name__)
            return EmbeddingUnavailableError('Could not reach the embedding service.')
        logger.exception('Unexpected embedding error (model=%s).', self.model)
        return EmbeddingError('Unexpected embedding error.')


# ── Factory ───────────────────────────────────────────────────────────────


def get_embedding_provider() -> EmbeddingProvider:
    """Builds the provider named by AI_EMBEDDING_PROVIDER."""
    name = (getattr(settings, 'AI_EMBEDDING_PROVIDER', '') or '').strip().lower()
    model = (getattr(settings, 'AI_EMBEDDING_MODEL', '') or '').strip()
    dimensions = int(getattr(settings, 'AI_EMBEDDING_DIMENSIONS', 768))
    batch_size = int(getattr(settings, 'AI_EMBEDDING_BATCH_SIZE', 50))

    if name == 'gemini':
        if not model:
            raise EmbeddingNotConfiguredError('AI_EMBEDDING_MODEL is not set.')
        return GeminiEmbeddingProvider(
            model=model,
            dimensions=dimensions,
            api_key=getattr(settings, 'AI_EMBEDDING_API_KEY', ''),
            timeout_seconds=int(getattr(settings, 'AI_EMBEDDING_TIMEOUT_SECONDS', 30)),
            batch_size=batch_size,
        )
    if name == 'hashing':
        return HashingEmbeddingProvider(model=model or 'feature-hash-v1', dimensions=dimensions, batch_size=batch_size)
    if not name:
        raise EmbeddingNotConfiguredError('AI_EMBEDDING_PROVIDER is not set.')
    raise EmbeddingNotConfiguredError(f'Unknown AI_EMBEDDING_PROVIDER "{name}". Use "gemini" or "hashing".')
