"""
LLM provider layer for the BagsakAni AI assistant.

Every chatbot component talks to an `LLMProvider`, never to a vendor SDK:

    provider = get_llm_provider()
    provider.generate_json(system, prompt, schema, options)          # structured output
    provider.generate_tool_calls(system, prompt, tools, options)     # native function calling

Switching vendors means writing one LLMProvider subclass and setting
AI_LLM_PROVIDER (a registered name) or AI_LLM_PROVIDER_CLASS (a dotted path).
The RAG service, router and composer do not change.

Separation
  * Configured only by AI_LLM_* settings -- not the embedding settings
    (AI_EMBEDDING_*, ai_services.embeddings) and not the freshness scanner
    (GEMINI_FRESHNESS_*, ai_services.freshness_service), which keeps its own
    client, models and retries.
  * Generation parameters are per purpose (planner / composer / rag), see
    generation_options().

Reliability
  * Retries only transient failures (429, 500, 502, 503, 504, timeouts,
    network errors) with exponential backoff and jitter, inside one total
    time budget. 400/401/403 are never retried.
  * A model that returns 429/503 is put on a short cooldown (shared through
    the Django cache) and skipped in favour of the fallback models, so
    concurrent requests do not keep hammering it.
  * Identical requests (same model, system, prompt, schema/tools, options)
    are served from the Django cache for AI_LLM_CACHE_SECONDS. A prompt fully
    determines what it may contain, so a cache hit never mixes users' data.

Safety
  * The API key is read from settings (environment) only, never logged,
    never part of repr(), errors or cache keys. Upstream messages are redacted.
  * Errors are LLMError subclasses with a `code` and a `user_message` that is
    safe to show; details stay in the server log.
"""
from __future__ import annotations

import hashlib
import importlib
import json
import logging
import random
import re
import time
from dataclasses import asdict, dataclass, field, replace
from typing import Any, Dict, List, Optional, Sequence

from django.conf import settings

from . import budget

logger = logging.getLogger(__name__)


# ── Errors ────────────────────────────────────────────────────────────────


class LLMError(Exception):
    code = 'AI_ERROR'
    user_message = 'The assistant could not answer right now. Please try again.'
    transient = False

    def __init__(self, detail: str = ''):
        super().__init__(detail or self.user_message)
        self.detail = detail


class LLMNotConfiguredError(LLMError):
    code = 'AI_NOT_CONFIGURED'
    user_message = 'The assistant is not available right now.'


class LLMAuthError(LLMError):
    code = 'AI_NOT_CONFIGURED'
    user_message = 'The assistant is not available right now.'


class LLMModelNotFoundError(LLMNotConfiguredError):
    pass


class LLMRateLimitedError(LLMError):
    code = 'AI_BUSY'
    user_message = 'The assistant is busy. Please try again in a minute.'
    transient = True


class LLMTimeoutError(LLMError):
    code = 'AI_TIMEOUT'
    user_message = 'The assistant took too long to answer. Please try again.'
    transient = True


class LLMUnavailableError(LLMError):
    code = 'AI_UNAVAILABLE'
    user_message = 'The assistant could not answer right now. Please try again.'
    transient = True


class LLMBlockedError(LLMError):
    code = 'AI_BLOCKED'
    user_message = "The assistant can't answer that question."


class LLMResponseError(LLMError):
    code = 'AI_BAD_RESPONSE'
    user_message = 'The assistant could not answer right now. Please try again.'


_KEY_LIKE = re.compile(r'(AIza[0-9A-Za-z_\-]{20,}|sk-[A-Za-z0-9_\-]{16,}|key=[^&\s]+|Bearer\s+\S+)')


def redact(text: str, limit: int = 300) -> str:
    return _KEY_LIKE.sub('[redacted]', text or '')[:limit]


# ── Data types ────────────────────────────────────────────────────────────


@dataclass(frozen=True)
class GenerationOptions:
    temperature: float = 0.2
    max_output_tokens: int = 1024
    top_p: Optional[float] = None
    timeout_seconds: int = 30


@dataclass(frozen=True)
class ToolSpec:
    """A backend function the model may ask for. Execution always happens in Django."""
    name: str
    description: str
    parameters: Dict[str, Any]


@dataclass
class ToolCall:
    name: str
    arguments: Dict[str, Any]


@dataclass
class LLMResult:
    data: Dict[str, Any]
    model: str
    elapsed_seconds: float
    cached: bool = False


@dataclass
class ToolCallResult:
    calls: List[ToolCall]
    text: str
    model: str
    elapsed_seconds: float
    cached: bool = False


PURPOSES = ('planner', 'composer', 'rag', 'check')


def generation_options(purpose: str = '') -> GenerationOptions:
    """
    Options for one use of the LLM. AI_LLM_<PURPOSE>_TEMPERATURE /
    _MAX_OUTPUT_TOKENS override the general AI_LLM_TEMPERATURE /
    AI_LLM_MAX_OUTPUT_TOKENS; e.g. the planner runs colder than the composer.
    """
    prefix = f'AI_LLM_{purpose.upper()}_' if purpose else None

    def pick(name, default):
        if prefix and getattr(settings, prefix + name, None) is not None:
            return getattr(settings, prefix + name)
        return getattr(settings, 'AI_LLM_' + name, default)

    top_p = pick('TOP_P', None)
    return GenerationOptions(
        temperature=float(pick('TEMPERATURE', 0.2)),
        max_output_tokens=int(pick('MAX_OUTPUT_TOKENS', 1024)),
        top_p=float(top_p) if top_p not in (None, '') else None,
        timeout_seconds=int(getattr(settings, 'AI_LLM_TIMEOUT_SECONDS', 30)),
    )


def parse_json_object(text: str) -> Dict[str, Any]:
    """Parses a JSON object, tolerating a ```json fence around it."""
    cleaned = (text or '').strip()
    fence = re.match(r'^```(?:json)?\s*(.*?)\s*```$', cleaned, re.DOTALL)
    if fence:
        cleaned = fence.group(1)
    try:
        value = json.loads(cleaned)
    except (TypeError, ValueError) as exc:
        raise LLMResponseError('The model did not return valid JSON.') from exc
    if not isinstance(value, dict):
        raise LLMResponseError('The model did not return a JSON object.')
    return value


# ── Provider interface ────────────────────────────────────────────────────


class LLMProvider:
    """
    Contract every provider implements. Implementations must:
      * read credentials from settings only and never log or return them;
      * raise LLMError subclasses (with `transient` set correctly);
      * return parsed objects, not vendor types.
    """
    name = ''
    model = ''

    def generate_json(self, system_instruction: str, prompt: str, schema: Dict[str, Any],
                      options: Optional[GenerationOptions] = None) -> LLMResult:
        raise NotImplementedError

    def generate_tool_calls(self, system_instruction: str, prompt: str, tools: Sequence[ToolSpec],
                            options: Optional[GenerationOptions] = None) -> ToolCallResult:
        """Ask the model which tools to call (it must call at least one). Nothing is executed here."""
        raise NotImplementedError

    def describe_model(self) -> Dict[str, Any]:
        """Capability metadata for check_ai_providers (may call the provider)."""
        return {'provider': self.name, 'model': self.model}

    def __repr__(self):  # never includes credentials
        return f'<{type(self).__name__} provider={self.name} model={self.model}>'


# ── Gemini ────────────────────────────────────────────────────────────────

_TRANSIENT_HTTP = {429, 500, 502, 503, 504}


class GeminiLLMProvider(LLMProvider):
    name = 'gemini'

    def __init__(self, model: str, api_key: str, fallback_models: Optional[List[str]] = None,
                 max_retries: int = 1, total_timeout_seconds: int = 60, cooldown_seconds: int = 60,
                 timeout_seconds: int = 30):
        if not model:
            raise LLMNotConfiguredError('AI_LLM_MODEL is not set.')
        if not api_key:
            raise LLMNotConfiguredError('No LLM API key. Set AI_LLM_API_KEY (or GEMINI_API_KEY).')
        try:
            from google import genai
            from google.genai import types
        except ImportError as exc:  # pragma: no cover - dependency is in requirements.txt
            raise LLMNotConfiguredError('google-genai is not installed.') from exc

        self.model = model
        self.models: List[str] = []
        for name in [model, *(fallback_models or [])]:
            name = (name or '').strip()
            if name and name not in self.models:
                self.models.append(name)
        self.max_retries = max(0, int(max_retries))
        self.total_timeout_seconds = max(5, int(total_timeout_seconds))
        self.cooldown_seconds = max(0, int(cooldown_seconds))
        self._types = types
        # Retries are done here (transient errors only); the SDK must not retry on its own.
        self._client = genai.Client(
            api_key=api_key,
            http_options=types.HttpOptions(timeout=max(1, int(timeout_seconds)) * 1000,
                                           retry_options=types.HttpRetryOptions(attempts=1)),
        )

    # Public API

    def generate_json(self, system_instruction, prompt, schema, options=None):
        options = options or generation_options()
        types = self._types

        def config(timeout_ms):
            return types.GenerateContentConfig(
                system_instruction=system_instruction,
                response_mime_type='application/json',
                response_json_schema=schema,
                automatic_function_calling=types.AutomaticFunctionCallingConfig(disable=True),
                http_options=types.HttpOptions(timeout=timeout_ms),
                **self._sampling(options),
            )

        response, model, elapsed = self._call(prompt, config, options)
        return LLMResult(data=parse_json_object(self._text(response, model)), model=model, elapsed_seconds=elapsed)

    def generate_tool_calls(self, system_instruction, prompt, tools, options=None):
        options = options or generation_options()
        types = self._types
        declarations = [types.FunctionDeclaration(name=t.name, description=t.description,
                                                  parameters_json_schema=t.parameters) for t in tools]

        def config(timeout_ms):
            return types.GenerateContentConfig(
                system_instruction=system_instruction,
                tools=[types.Tool(function_declarations=declarations)],
                tool_config=types.ToolConfig(function_calling_config=types.FunctionCallingConfig(mode='ANY')),
                automatic_function_calling=types.AutomaticFunctionCallingConfig(disable=True),
                http_options=types.HttpOptions(timeout=timeout_ms),
                **self._sampling(options),
            )

        response, model, elapsed = self._call(prompt, config, options)
        self._raise_if_blocked(response, model)
        calls = [ToolCall(name=c.name, arguments=dict(c.args or {})) for c in (response.function_calls or [])]
        if not calls:
            raise LLMResponseError('The model returned no tool call.')
        # Text parts only (reading response.text on a function-call reply makes the SDK warn).
        parts = []
        for candidate in (getattr(response, 'candidates', None) or [])[:1]:
            for part in (getattr(getattr(candidate, 'content', None), 'parts', None) or []):
                if getattr(part, 'text', None):
                    parts.append(part.text)
        return ToolCallResult(calls=calls, text=''.join(parts), model=model, elapsed_seconds=elapsed)

    def describe_model(self):
        info = {'provider': self.name, 'model': self.model, 'fallback_models': self.models[1:]}
        try:
            meta = self._client.models.get(model=self.model)
        except Exception as exc:
            info['error'] = self._translate(exc, self.model).code
            return info
        info.update({
            'supported_actions': list(getattr(meta, 'supported_actions', None) or []),
            'input_token_limit': getattr(meta, 'input_token_limit', None),
            'output_token_limit': getattr(meta, 'output_token_limit', None),
        })
        return info

    # Internals

    @staticmethod
    def _sampling(options: GenerationOptions) -> Dict[str, Any]:
        values = {'temperature': options.temperature, 'max_output_tokens': options.max_output_tokens}
        if options.top_p is not None:
            values['top_p'] = options.top_p
        return values

    def _call(self, prompt, build_config, options: GenerationOptions):
        """Runs one request with fallbacks, transient-only retries, backoff and cooldowns."""
        deadline = time.monotonic() + self.total_timeout_seconds
        left = budget.remaining()  # the whole request's budget (ai_services.budget)
        if left is not None:
            if left < budget.MIN_CALL_SECONDS:
                logger.warning('LLM call skipped: request time budget used up (%.1fs left).', left)
                raise LLMTimeoutError('Request time budget used up.')
            deadline = min(deadline, time.monotonic() + left)
        candidates = [m for m in self.models if not self._cooling_down(m)] or self.models[-1:]
        last_error: Optional[LLMError] = None

        for index, model in enumerate(candidates):
            for attempt in range(self.max_retries + 1):
                remaining = deadline - time.monotonic()
                if remaining < 2:
                    logger.warning('LLM time budget used up before model %s (attempt %s).', model, attempt + 1)
                    raise last_error or LLMTimeoutError()
                timeout_ms = int(min(options.timeout_seconds, remaining) * 1000)
                started = time.monotonic()
                try:
                    response = self._client.models.generate_content(
                        model=model, contents=prompt, config=build_config(timeout_ms))
                    elapsed = time.monotonic() - started
                    logger.info('LLM response: model=%s attempt=%s elapsed=%.1fs', model, attempt + 1, elapsed)
                    return response, model, elapsed
                except Exception as exc:  # translated below; nothing secret is logged
                    last_error = self._translate(exc, model)
                if isinstance(last_error, (LLMRateLimitedError, LLMUnavailableError)):
                    self._start_cooldown(model)
                if not last_error.transient or isinstance(last_error, LLMRateLimitedError):
                    break  # rate limits go straight to the next model; permanent errors stop retrying
                if attempt < self.max_retries:
                    delay = min(8.0, 0.5 * (2 ** attempt)) + random.uniform(0, 0.25)
                    if deadline - time.monotonic() - delay < 2:
                        break
                    logger.warning('LLM transient error on %s (%s); retrying in %.1fs.', model, last_error.code, delay)
                    time.sleep(delay)
            if isinstance(last_error, (LLMAuthError, LLMBlockedError, LLMResponseError)):
                raise last_error  # another model would fail the same way
            if index + 1 < len(candidates):
                logger.warning('LLM model %s failed (%s); trying fallback %s.', model, last_error.code,
                               candidates[index + 1])
        raise last_error or LLMUnavailableError()

    def _cooldown_key(self, model):
        return 'llm:cooldown:' + hashlib.sha256(model.encode()).hexdigest()[:16]

    def _cooling_down(self, model) -> bool:
        if not self.cooldown_seconds or len(self.models) < 2:
            return False
        try:
            from django.core.cache import cache
            return bool(cache.get(self._cooldown_key(model)))
        except Exception:
            return False

    def _start_cooldown(self, model):
        if not self.cooldown_seconds or len(self.models) < 2:
            return
        try:
            from django.core.cache import cache
            cache.set(self._cooldown_key(model), 1, self.cooldown_seconds)
        except Exception:
            pass

    def _raise_if_blocked(self, response, model):
        feedback = getattr(response, 'prompt_feedback', None)
        if feedback is not None and getattr(feedback, 'block_reason', None):
            logger.warning('LLM request blocked: model=%s reason=%s', model, feedback.block_reason)
            raise LLMBlockedError(str(feedback.block_reason))

    def _text(self, response, model) -> str:
        self._raise_if_blocked(response, model)
        text = getattr(response, 'text', None)
        if text:
            return text
        reason = ''
        candidates = getattr(response, 'candidates', None) or []
        if candidates:
            reason = str(getattr(candidates[0], 'finish_reason', '') or '')
        logger.warning('LLM returned no text: model=%s finish_reason=%s', model, reason)
        if 'SAFETY' in reason.upper() or 'PROHIBITED' in reason.upper():
            raise LLMBlockedError(reason)
        raise LLMResponseError(f'Empty response (finish_reason={reason or "unknown"}).')

    def _translate(self, exc, model) -> LLMError:
        import httpx
        from google.genai import errors as genai_errors

        if isinstance(exc, LLMError):
            return exc
        if isinstance(exc, httpx.TimeoutException):
            logger.warning('LLM request timed out (model=%s).', model)
            return LLMTimeoutError()
        if isinstance(exc, genai_errors.APIError):
            code = getattr(exc, 'code', None)
            message = redact(getattr(exc, 'message', '') or '')
            logger.warning('LLM request failed: model=%s http=%s message=%s', model, code, message)
            if code == 429:
                return LLMRateLimitedError()
            if code == 504:
                return LLMTimeoutError()
            if code in (401, 403) or (code == 400 and 'API key' in message):
                logger.error('The LLM API key was rejected (http=%s). Check AI_LLM_API_KEY.', code)
                return LLMAuthError()
            if code == 404:
                logger.error('LLM model "%s" was not found. Check AI_LLM_MODEL.', model)
                return LLMModelNotFoundError(f'Model "{model}" not found.')
            if code == 400:
                return LLMResponseError(f'Request rejected: {message}')
            if code in _TRANSIENT_HTTP:
                return LLMUnavailableError()
            return LLMUnavailableError()
        if isinstance(exc, (httpx.HTTPError, OSError)):
            logger.warning('LLM network error (model=%s): %s', model, type(exc).__name__)
            return LLMUnavailableError()
        logger.error('Unexpected LLM error (model=%s): %s', model, type(exc).__name__)
        return LLMError()


# ── Response cache ────────────────────────────────────────────────────────


class CachingLLMProvider(LLMProvider):
    """Serves identical requests from the Django cache. Errors are never cached."""

    def __init__(self, inner: LLMProvider, ttl_seconds: int):
        self.inner = inner
        self.ttl = int(ttl_seconds)
        self.name = inner.name
        self.model = inner.model

    def _key(self, kind, *parts) -> str:
        digest = hashlib.sha256()
        for part in (kind, self.inner.name, self.inner.model, *parts):
            digest.update(json.dumps(part, sort_keys=True, default=str).encode('utf-8'))
            digest.update(b'\x00')
        return 'llm:resp:' + digest.hexdigest()

    def _get(self, key):
        try:
            from django.core.cache import cache
            return cache.get(key)
        except Exception:
            return None

    def _set(self, key, value):
        try:
            from django.core.cache import cache
            cache.set(key, value, self.ttl)
        except Exception:
            pass

    def generate_json(self, system_instruction, prompt, schema, options=None):
        options = options or generation_options()
        key = self._key('json', system_instruction, prompt, schema, asdict(options))
        hit = self._get(key)
        if hit is not None:
            return LLMResult(data=hit['data'], model=hit['model'], elapsed_seconds=0.0, cached=True)
        result = self.inner.generate_json(system_instruction, prompt, schema, options)
        self._set(key, {'data': result.data, 'model': result.model})
        return result

    def generate_tool_calls(self, system_instruction, prompt, tools, options=None):
        options = options or generation_options()
        key = self._key('tools', system_instruction, prompt, [asdict(t) for t in tools], asdict(options))
        hit = self._get(key)
        if hit is not None:
            return ToolCallResult(calls=[ToolCall(**c) for c in hit['calls']], text=hit['text'],
                                  model=hit['model'], elapsed_seconds=0.0, cached=True)
        result = self.inner.generate_tool_calls(system_instruction, prompt, tools, options)
        self._set(key, {'calls': [asdict(c) for c in result.calls], 'text': result.text, 'model': result.model})
        return result

    def describe_model(self):
        return self.inner.describe_model()


# ── Factory ───────────────────────────────────────────────────────────────


def _gemini_from_settings() -> GeminiLLMProvider:
    return GeminiLLMProvider(
        model=(getattr(settings, 'AI_LLM_MODEL', '') or '').strip(),
        api_key=getattr(settings, 'AI_LLM_API_KEY', ''),
        fallback_models=list(getattr(settings, 'AI_LLM_FALLBACK_MODELS', []) or []),
        max_retries=int(getattr(settings, 'AI_LLM_MAX_RETRIES', 1)),
        total_timeout_seconds=int(getattr(settings, 'AI_LLM_TOTAL_TIMEOUT_SECONDS', 60)),
        cooldown_seconds=int(getattr(settings, 'AI_LLM_COOLDOWN_SECONDS', 60)),
        timeout_seconds=int(getattr(settings, 'AI_LLM_TIMEOUT_SECONDS', 30)),
    )


# name -> factory(). Register a new vendor here, or point AI_LLM_PROVIDER_CLASS at
# a dotted path whose class can be built with no arguments (reading settings itself).
PROVIDERS = {'gemini': _gemini_from_settings}


def _build_provider() -> LLMProvider:
    dotted = (getattr(settings, 'AI_LLM_PROVIDER_CLASS', '') or '').strip()
    if dotted:
        module_name, _, class_name = dotted.rpartition('.')
        try:
            provider_class = getattr(importlib.import_module(module_name), class_name)
        except (ImportError, AttributeError, ValueError) as exc:
            raise LLMNotConfiguredError(f'AI_LLM_PROVIDER_CLASS "{dotted}" could not be imported.') from exc
        if not (isinstance(provider_class, type) and issubclass(provider_class, LLMProvider)):
            raise LLMNotConfiguredError('AI_LLM_PROVIDER_CLASS must be an LLMProvider subclass.')
        return provider_class()
    name = (getattr(settings, 'AI_LLM_PROVIDER', '') or '').strip().lower()
    if not name:
        raise LLMNotConfiguredError('AI_LLM_PROVIDER is not set.')
    factory = PROVIDERS.get(name)
    if factory is None:
        raise LLMNotConfiguredError(f'Unknown AI_LLM_PROVIDER "{name}". Available: {", ".join(sorted(PROVIDERS))}.')
    return factory()


def get_llm_provider(use_cache: bool = True) -> LLMProvider:
    provider = _build_provider()
    ttl = int(getattr(settings, 'AI_LLM_CACHE_SECONDS', 0))
    return CachingLLMProvider(provider, ttl) if use_cache and ttl > 0 else provider
