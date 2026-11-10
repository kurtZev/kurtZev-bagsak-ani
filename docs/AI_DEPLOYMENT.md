# BagsakAni AI — production deployment guide (Render + Supabase)

Prepared 2026-11-10. **Nothing here has been deployed and no production setting has been changed.**
Items marked **[needs approval]** change production configuration and are only proposed.

## 1. What was inspected

| Item | Finding |
|---|---|
| Render config in repo | None (no `render.yaml`, `Procfile`, `Dockerfile`). Build/start commands and env vars live in the Render dashboard. The start command isn't in the repo; the app is ASGI (`config.asgi`, Daphne/Channels). The AI views are plain synchronous Django views and run under any server. |
| `build.sh` | `pip install -r requirements.txt` → `collectstatic` → **`migrate`** → `createcachetable` → `seed_categories`, with `set -o errexit` (any failing step fails the deploy and the old version keeps running). |
| Python | `.python-version` = **3.13.4**. |
| Requirements | Dry-run resolution for **CPython 3.13 / manylinux x86_64, wheels only**: all 87 packages resolve to prebuilt wheels, nothing compiles. Notable: `pgvector 0.5.1`, `pypdf 7.0.0` (pure Python), `google-genai 3.0.0`, `psycopg-binary 3.3.8` (cp313 wheel). |
| Supabase PostgreSQL | **17.6**, transaction pooler port **6543** (`CONN_MAX_AGE=0`, server-side cursors off). `vector` **0.8.2 available, not installed**. The deploy role can `CREATE` in the database and in schema `extensions`. `max_connections` 60. |
| Pending migrations on Supabase | Exactly 3, all new: `knowledge_base.0001_initial`, `assistant.0001_initial`, `assistant.0002_message_keyset_index`. All 87 other migrations are applied. No AI tables exist yet. |
| Render env (`.env.render.local`, names only) | No `GEMINI_API_KEY`, no `REDIS_URL`, no `AI_*`. (The file may be older than the dashboard; check there.) |
| Git hygiene | This folder has no `.git`; the rules were checked in a throwaway repo with your `.gitignore` files: `.env`, `.env.render.local`, `firebase-credentials.json`, `db.sqlite3` and data dumps are **ignored**; the new templates, scripts and docs are **committed**. No real key in source, docs or Flutter (only two deliberately fake keys in tests). |

## 2. What the deploy will do to the database

`migrate` in `build.sh` applies the 3 migrations. Generated SQL was reviewed (`sqlmigrate`) and does this:

1. `CREATE EXTENSION IF NOT EXISTS vector WITH SCHEMA extensions` (skipped if already installed).
2. Creates 4 **new** tables: `knowledge_base_knowledgedocument`, `knowledge_base_knowledgechunk` (with a `vector` column), `assistant_aiconversation`, `assistant_aimessage`, plus their indexes and foreign keys (to `accounts_user` only).
3. `ALTER TABLE … ENABLE ROW LEVEL SECURITY` on those 4 tables (no policies), so Supabase's Data API can't read them. Django is the table owner and is unaffected.

**No existing table is altered.** The database architecture is unchanged (same database, same connection settings, additive tables only).

Rollback, if ever needed:

```bash
python manage.py migrate assistant zero
python manage.py migrate knowledge_base zero
```

This drops only the 4 AI tables; the `vector` extension stays installed and is harmless.

## 3. Render free-instance limitations and how they're handled

These apply if the service uses Render's free instance type; check the service's plan in the dashboard.

| Limitation | Effect | Handling |
|---|---|---|
| Spins down after ~15 min idle; the first request waits for a cold start (often ~1 min) | First chat after a quiet period is slow | App timeout for AI requests is **120 s** (`AiChatService.chatTimeout`); the server limits its own AI work to **75 s** (`AI_CHAT_TIME_BUDGET_SECONDS`). Worst case (cold start + slow AI) the app shows its existing "server is starting up" message. |
| Several provider calls per message could add up past the app timeout | Request hangs then fails on the phone | **New:** one request-wide budget (`ai_services/budget.py`) shared by every LLM and embedding call. Calls are clipped to the time left; with < 2 s left a call isn't started and the API answers `503 AI_TIMEOUT`. A composer retry that runs out of time falls back to the safe reply instead of failing. |
| 512 MB RAM / small CPU | Memory pressure | AI adds pure-Python packages only; no models run locally; pages of 20–50 rows; no full-history loads. |
| No Shell, one-off jobs or cron jobs on free instances | `ingest_knowledge_base` and `purge_ai_conversations` can't be run on Render directly | See §5 options. |

Timeout chain (recommended production values):

```
App waits 120 s  >  whole AI request 75 s  >  one LLM call ≤ 25 s (total per call incl. fallback ≤ 45 s)
                                           >  one embedding ≤ 15 s
```

## 4. AI provider error handling (verified by tests)

| Situation | API result | User sees |
|---|---|---|
| Rate limited / quota (429) | Fallback model; model cooled down 60 s; else `503 AI_BUSY` | "The assistant is busy. Please try again in a minute." |
| Timeout / budget used up | `503 AI_TIMEOUT` | "…took too long to answer…" |
| 5xx / network | 1 retry with backoff, fallback model, else `503 AI_UNAVAILABLE` | "…could not answer right now…" |
| Bad / missing key, unknown model | `503 AI_NOT_CONFIGURED` (key never in response or logs) | "The assistant is not available right now." |
| Safety block | `503 AI_BLOCKED` | "The assistant can't answer that question." |
| Database outage | `503 SERVICE_UNAVAILABLE` | "BagsakAni is temporarily unavailable…" |

Nothing is stored when a request fails. Other BagsakAni features don't depend on the AI provider.

## 5. Proposed production changes **[needs approval]**

Each is independent; none is required for the code to deploy, except P2's `GEMINI_API_KEY` for the assistant to answer.

**P1 — pin AI dependency versions in `requirements.txt`** (recommended)

```
google-genai==3.0.0    # was >=2.23.0, which now resolves to 3.0.0 (a major upgrade)
pgvector==0.5.1        # was >=0.5.0
pypdf==7.0.0           # was >=5.0.0
```

Why: `google-genai` is also used by the **existing freshness scanner**. The next deploy will upgrade it to 3.0.0 either way; pinning keeps future deploys on the exact version the full test suite passed with. Risk: none beyond what the next deploy already does.

**P2 — Render environment variables**

- `GEMINI_API_KEY`: only if it isn't already set (the freshness scanner uses it too). Add as a secret value.
- Recommended (from `bagsakani_backend/deploy/production.env.example`): `AI_CHAT_TIME_BUDGET_SECONDS=75`, `AI_LLM_TIMEOUT_SECONDS=25`, `AI_LLM_TOTAL_TIMEOUT_SECONDS=45`, `AI_EMBEDDING_TIMEOUT_SECONDS=15`, and the `AI_CHAT_*_RATE` limits sized to your Gemini quota.
- `REDIS_URL` (recommended, not required): shared cache and rate limits across workers.

No existing variable changes.

**P3 — index the help documents on each deploy (`build.sh`)**, needed only if you can't use the local option below.

```bash
# after `python manage.py migrate`; must not fail the deploy if Gemini is down
python manage.py ingest_knowledge_base || echo "WARNING: knowledge base not indexed (AI help answers will say 'not found')"
```

Unchanged files make no API calls, so later deploys cost nothing. Alternative without touching `build.sh`: your local `.env` already points at the production Supabase database, so `python manage.py ingest_knowledge_base` run on your computer indexes production directly.

**P4 — conversation retention without cron.** `purge_ai_conversations` (30-day retention) needs a schedule:

- **(a)** add `python manage.py purge_ai_conversations || true` to `build.sh` (runs each deploy), or
- **(b)** run it from your computer occasionally, or
- **(c)** a Render Cron Job, if you're on a paid plan.

Until then, conversations are still capped at 100 per user and removed on account deletion.

## 6. Development vs production configuration

| | Development | Production |
|---|---|---|
| File | `bagsakani_backend/deploy/development.env.example` → copy lines into your local `.env` | `bagsakani_backend/deploy/production.env.example` → reference for Render's Environment tab |
| AI key | Optional (assistant returns 503 without it) | Required, secret, Render only |
| Embeddings | `hashing` (offline, free) | `gemini` |
| LLM cache | Off (prompt iteration) | 300 s |
| Rate limits | Generous | Sized to quota |
| Timeouts | Defaults | Tuned for free instance |

**Note on the existing setup:** your local `.env` uses the production Supabase database (`DB_HOST`), so local `migrate`, `ingest_knowledge_base` or test data affect production. Consider a separate Supabase project for development. This is not changed here.

## 7. Deployment checklist

**Before deploying**

- [ ] Approve or skip P1–P4 above.
- [ ] In Render → Environment, confirm `GEMINI_API_KEY` exists (secret); add P2 variables if approved.
- [ ] Confirm the start command in Render is unchanged.
- [ ] Commit the AI code (`ai_services/`, `knowledge_base/`, `assistant/`, `analytics/` changes, `config/settings.py`, `config/urls.py`, `requirements.txt`, migrations, `scripts/`, `deploy/`, `docs/`). Make sure no `.env*` file is staged (`git status`).
- [ ] Optional rehearsal on your machine (Python 3.13): `pip install -r requirements.txt`, `python manage.py check`, `python manage.py test assistant analytics knowledge_base`.

**Deploy (manual)**

- [ ] Trigger the deploy in Render. Watch the build log for `Applying knowledge_base.0001_initial… OK` and `assistant.0001/0002… OK`.

**After deploying**

- [ ] `python manage.py ingest_knowledge_base` (P3: build log, or run locally against production).
- [ ] `python manage.py check_ai_providers --live` (locally with production env, or Render Shell on paid plans).
- [ ] Run the smoke test with a **test account** (see §8). Expect all checks PASS.
- [ ] Open the app → Home → **Ask AI** → ask "How do I pay?".
- [ ] Watch Render logs for `AI chat refused` / `LLM request failed` lines in the first hour.

**If something goes wrong**

- AI only: set `AI_LLM_PROVIDER` to empty in Render → assistant off (`503 AI_NOT_CONFIGURED`), everything else unaffected.
- Whole deploy: Render → **Rollback** to the previous deploy (AI tables are additive; the old code ignores them).
- Remove AI tables: §2 rollback commands.

## 8. Smoke test

```bash
SMOKE_EMAIL=your-test-account@example.com python bagsakani_backend/scripts/smoke_test_ai.py --base-url https://bagsakani-backend.onrender.com
```

- It asks for the password (or reads `SMOKE_PASSWORD`). Tokens and passwords are never printed. It creates one AI conversation in the test account and deletes it.
- **14 checks:**
  - health, categories, products, login, orders (existing APIs unaffected),
  - unauthenticated chat → 401, empty message → 400, unknown conversation → 404, list conversations,
  - with the LLM: ask, follow-up, history saved, knowledge-base answer, cleanup.
- `--skip-ai` runs the first 9 only, with no AI cost.
- Exit code 0 = all passed. The script itself is tested against a live Django server (`assistant/tests_deployment.py`).

## 9. Existing APIs unaffected (evidence)

- URLs: only two new prefixes, `/api/ai/` and `/api/knowledge-base/`; no existing route changed.
- Settings: added apps, AI settings, throttle scopes and loggers only; middleware, authentication and database settings unchanged.
- Full backend suite: same 3 pre-existing failures as before the AI work (`cart`, `notifications`, `sellers`); every other test passes. Flutter suite: only the pre-existing `widget_test.dart` smoke test fails.
- The smoke test checks health, categories, products, login and orders on the deployed server.
