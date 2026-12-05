# BagsakAni AI — LLM provider setup

The AI assistant uses a provider-neutral LLM layer (`bagsakani_backend/ai_services/llm.py`).
Gemini is the initial provider. It was verified on 2026-11-09 with
`python manage.py check_ai_providers --live`:

| Capability needed | Model | Result |
|---|---|---|
| Text generation | `gemini-3.5-flash` | supports `generateContent` (65,536 output tokens) |
| Structured JSON output | `gemini-3.5-flash` | PASS |
| Function (tool) calling | `gemini-3.5-flash` | PASS — called `find_sellers(produce="mangoes")` |
| Embeddings | `gemini-embedding-001` | PASS — 768 dimensions |

## How the pieces fit

```
 Flutter ──JWT──► /api/ai/chat/ ─► assistant.router ─► LLMProvider (planner)   ─► Gemini / other vendor
                                     │                 LLMProvider (composer)
                                     ├─► assistant.tools ─► Django services (DB, permissions)
                                     └─► knowledge_base.answering ─► LLMProvider (rag)
 Freshness scanner ─► ai_services.freshness_service ─► its own Gemini client (GEMINI_FRESHNESS_*)
 Knowledge base     ─► ai_services.embeddings        ─► its own client (AI_EMBEDDING_*)
```

- **Separate from RAG:** `knowledge_base.answering` only calls `get_llm_provider()` and `generate_json()`;
  retrieval and grounding rules stay in the RAG service.
- **Separate from the freshness scanner:** the scanner keeps its own client, models
  (`GEMINI_FRESHNESS_*`) and retries. Nothing in the scanner was changed.
- **Separate configuration:** `AI_LLM_*` (chat/RAG text), `AI_EMBEDDING_*` (vectors),
  `GEMINI_FRESHNESS_*` (scanner). Each can use a different model or key.

## What the provider layer does

| Concern | Behaviour |
|---|---|
| Structured output | `generate_json(system, prompt, schema, options)` — JSON-schema-constrained output (planner, composer, RAG). |
| Tool calling | `generate_tool_calls(system, prompt, tools, options)` — native function calling, forced to call a tool. Tools are only *requested* by the model; Django validates the arguments and runs them with `request.user`. Enable for the chatbot with `AI_ASSISTANT_PLANNER_MODE=native_tools` (default `structured`; both are validated identically). |
| Generation parameters | `AI_LLM_TEMPERATURE`, `AI_LLM_MAX_OUTPUT_TOKENS`, `AI_LLM_TOP_P`, overridable per purpose: `AI_LLM_PLANNER_*` (default temperature 0.0), `AI_LLM_COMPOSER_*`, `AI_LLM_RAG_*`. |
| Timeouts | `AI_LLM_TIMEOUT_SECONDS` per request, `AI_LLM_TOTAL_TIMEOUT_SECONDS` for all retries and fallbacks together. |
| Safe retries | Only transient errors (429, 500, 502, 503, 504, timeouts, network) are retried, `AI_LLM_MAX_RETRIES` times with exponential backoff and jitter, within the total budget. 400/401/403 are never retried. The SDK's own retries are disabled so requests are never multiplied. |
| Fallback models | `AI_LLM_FALLBACK_MODELS`, tried in order when a model is rate limited, overloaded or not found. |
| Cooldown | A model that returns 429/503 is skipped for `AI_LLM_COOLDOWN_SECONDS` (shared through the Django cache, i.e. Redis on Render), so concurrent users don't keep hitting it. |
| Fewer API calls | Identical requests are served from cache for `AI_LLM_CACHE_SECONDS`; question embeddings for `AI_EMBEDDING_QUERY_CACHE_SECONDS`; documentation-only questions skip the composer; RAG skips the LLM when nothing relevant is retrieved; analytics questions skip the LLM when the database returned nothing; unchanged documents are never re-embedded. |
| Errors | `LLMError` subclasses with a safe `code` (`AI_BUSY`, `AI_TIMEOUT`, `AI_UNAVAILABLE`, `AI_NOT_CONFIGURED`, `AI_BLOCKED`, `AI_BAD_RESPONSE`) and a message safe to show users. |

## No invented marketplace statistics

1. Statistics come only from the analytics tools (`analytics/marketplace.py`, database aggregation).
2. If an analytics question gets no successful database result, the reply is a fixed
   "I couldn't get marketplace statistics…" message and the LLM is not asked to write anything.
3. Every number in a composed reply must appear in the user's message, today's date or the tool
   results. List numbering is the only exception — there is no free pass for small numbers.
   Otherwise the reply is regenerated once, then replaced by a safe fallback (`verified: false`).
4. General-knowledge answers may not contain peso amounts.

## Credentials

- Keys live only in environment variables: `GEMINI_API_KEY`, and optionally separate
  `AI_LLM_API_KEY` / `AI_EMBEDDING_API_KEY` (blank = reuse `GEMINI_API_KEY`).
- No key is in source code, documentation or the Flutter app. A scan on 2026-11-09 found no
  server AI key in `lib/`, `web/` or `android/`. The `AIza…` strings in `lib/firebase_options.dart`
  are Firebase client identifiers, which are public by design. Keep them restricted to Firebase
  APIs in Google Cloud Console, and never reuse them for Gemini.
- Keys are never logged, returned in errors, included in `repr()` or used in cache keys. Upstream
  error text is redacted (`AIza…`, `sk-…`, `key=…`, `Bearer …`).
- `check_ai_providers` only prints `api_key=set / NOT SET`.

## Local development

1. Use Python 3.13 (the version Render uses, `.python-version`). The existing `venv/` folder
   was created on another computer and does not run here; recreate it:

   ```bash
   cd bagsakani_backend
   py -3.13 -m venv venv
   venv\Scripts\activate          # Windows  (source venv/bin/activate on macOS/Linux)
   pip install -r requirements.txt
   ```

2. Copy `.env.example` to `.env` (never commit `.env`) and set at least:

   ```
   GEMINI_API_KEY=<your key from https://aistudio.google.com/apikey>
   ```

   Everything else has working defaults. Optional overrides are listed in `.env.example`
   under "AI knowledge base" and "Answer generation (LLM)".

3. Check the setup, then migrate and index the help documents:

   ```bash
   python manage.py check_ai_providers --live
   python manage.py migrate
   python manage.py ingest_knowledge_base
   ```

4. Try it without Flutter:

   ```bash
   python manage.py ask_assistant "How do I pay?" --user you@example.com
   ```

   For offline work and tests, `AI_EMBEDDING_PROVIDER=hashing` needs no key. The test suite
   never calls Gemini.

## Render setup

1. **Dashboard → your web service → Environment**, add:
   - `GEMINI_API_KEY` = your key (add it as a secret value; never put it in `render.yaml` or Git).
   - Optional: `AI_LLM_API_KEY`, `AI_EMBEDDING_API_KEY` for separate keys or projects.
   - Optional: `AI_LLM_MODEL`, `AI_LLM_FALLBACK_MODELS`, `AI_LLM_*` parameters,
     `AI_CHAT_RATE` / `AI_CHAT_DAILY_RATE` to match your Gemini quota.
   - `REDIS_URL` is strongly recommended, so the LLM response cache, model cooldowns and rate limits
     are shared across workers (without it the database cache table is used for rate limits, and
     LLM caching and cooldowns are per process).
2. Deploy. `build.sh` already runs `pip install` and `migrate`. The first deploy after this change
   creates the `knowledge_base_*` and `assistant_*` tables and enables pgvector.
3. **Render Shell** (once after deploy, and whenever the help documents change):

   ```bash
   python manage.py check_ai_providers --live
   python manage.py ingest_knowledge_base
   ```

4. **Cron job** (Render → New → Cron Job, same repo and environment), daily:

   ```bash
   python manage.py purge_ai_conversations
   ```

5. Quota: each chat message uses 2–3 LLM calls (plus one embedding for documentation questions).
   During testing the key hit "Quota exceeded"; the fallback model and cooldown absorbed it, but
   set `AI_CHAT_RATE` / `AI_CHAT_DAILY_RATE` in line with your Gemini plan.

## Switching or adding a provider

Implement the interface once; nothing else in the chatbot changes.

```python
# e.g. ai_services/providers/acme.py
from django.conf import settings
from ai_services.llm import (LLMProvider, LLMResult, ToolCall, ToolCallResult,
                             LLMRateLimitedError, LLMTimeoutError, parse_json_object)

class AcmeLLMProvider(LLMProvider):
    name = 'acme'

    def __init__(self):
        self.model = settings.AI_LLM_MODEL
        self._key = settings.AI_LLM_API_KEY          # from the environment only

    def generate_json(self, system_instruction, prompt, schema, options=None):
        ...  # call the vendor with a JSON schema; map errors to LLMError subclasses
        return LLMResult(data=parse_json_object(text), model=self.model, elapsed_seconds=elapsed)

    def generate_tool_calls(self, system_instruction, prompt, tools, options=None):
        ...  # send tools (name, description, JSON-schema parameters); return requested calls only
        return ToolCallResult(calls=[ToolCall(name, args)], text='', model=self.model, elapsed_seconds=elapsed)
```

Then either register it in `PROVIDERS` in `ai_services/llm.py` and set `AI_LLM_PROVIDER=acme`, or set
`AI_LLM_PROVIDER_CLASS=ai_services.providers.acme.AcmeLLMProvider`. Run
`python manage.py check_ai_providers --live` to confirm structured output and tool calling work.
A test (`assistant/tests_llm.py::ProviderSwitchingTests`) runs the whole chatbot on a different
provider class loaded this way.
