# BagsakAni AI: End-to-End Integration Verification Report

Date: 2026-11-10
Scope: Flutter chat UI → `POST /api/ai/chat/` → router → knowledge base (RAG) / marketplace analytics → LLM provider → reply, plus security and production readiness.
Method: I read the actual implementation (no assumptions from earlier phases) and ran live calls with real Gemini models. Live RAG ran on a scratch database holding the real policy documents. Live analytics ran **read-only** against the Supabase PostgreSQL database. I then ran the full backend and Flutter suites and probed production.

---

## 1. Overall status

**NOT production-ready yet.** The integration works end to end locally and against real Supabase data, but production is not:

- The Render backend does not respond: `/healthz` gave no response within 150 s, although DNS resolves.
- 3 AI migrations are not applied on Supabase, and pgvector is not installed there yet.
- The knowledge base has not been ingested on production.
- The Gemini key in use is over quota on the primary model `gemini-3.5-flash` (HTTP 429). Every live answer came from the fallback model.

| Layer | Status |
|---|---|
| Backend chain (URL → view → service → router → tools → LLM → grounding) | Verified (code trace + live) |
| RAG answers | Verified live after 2 fixes (below) |
| Analytics numbers | Verified live against Supabase; all figures match raw SQL |
| Security | Verified by automated tests (310 AI/security tests pass) |
| Flutter | 836/837 tests pass; the 1 failure predates the AI work. Not run on a device |
| Production (Render + Supabase) | Not deployed / not reachable |

## 2. Working features (verified)

- **Routing:** help_docs, marketplace_analytics, product_search, seller discovery, my_orders, general knowledge, clarify, and refusals (action requests, other users' data, system access, external data, unsafe, off-topic).
- **RAG over the official in-app policies plus the FAQ.** Live answers:
  - "What is BagsakAni?": "a marketplace that connects buyers with local farmers and sellers" (Terms & Conditions).
  - "How does BagsakAni Pro work?": ₱99 for 30 days, paid by GCash, submit the reference and receipt, starts after admin approval. This matches `payment.md` and `subscription.md`.
  - "What payment methods are supported?": Cash on Delivery for orders and GCash for plans (Payment Policy).
  - "How do I become a verified seller?": `partial`. It explains the "Become a Seller" application and says honestly that the documents don't cover verification. That is a real content gap (section 3).
- **Analytics, live on Supabase, compared with raw SQL (COMPLETED orders only):**

  | Figure | Assistant | SQL |
  |---|---|---|
  | Rice | 18.00 kg, 6 orders, ₱1,800.00 | 18.00 kg, 6 orders, ₱1,800 |
  | rice (deleted listing) | 5.00 kg, ₱1,030.00 | 5.00 kg, ₱1,030 |
  | Rambutan | 2.00 kg, ₱120.00 | 2.00 kg, ₱120 |
  | Sweet corn | 2.00 kg, ₱100.00 | 2.00 kg, ₱100 |
  | Egg | 14.00 pieces, 4 orders, ₱112.00 | 14.00 pieces, 4 orders, ₱112 |
  | Most sold vegetable | "nothing found for vegetables" | The Vegetables category exists but has no products (Sweet corn is under Corn, Mung Beans under Rice & Grains) |
  | Average tomato price | "no listings found" | 0 tomato products |

  Privacy behaved as designed. The buyer (account id 2) saw rankings only ("other sellers' figures are private"); the admin (id 1) saw the figures. The "highest sales" ranking was by revenue, which correctly mixes units. Quantity rankings stay per unit (kg vs piece).
- **Conversation history:** create, list, paginate, rename, delete; per-user isolation; purge on account deletion (tests).
- **Persona and system prompt** on composer, general and RAG prompts (tests_persona).
- **Provider abstraction:** `check_ai_providers --live` passes generateContent, structured JSON, function calling and 768-dimension embeddings.

## 3. Missing features / content gaps

1. **No seller identity-verification documentation in the knowledge base.** The app has a `seller_verification` module (ID scan), but no policy or FAQ text describes it, so the AI cannot explain how to get verified. Add a document under `knowledge_base/documents/public/` (or `sellers/`).
2. **Production knowledge base is empty.** `ingest_knowledge_base` has never been run on Supabase, and it needs the `knowledge_base.0001` migration first.
3. **No streaming responses**: replies take about 3–6 s, and the app shows a loading indicator. Acceptable, but noted.

## 4. Integration problems found

| # | Problem | Status |
|---|---|---|
| I-1 | The knowledge base held only the FAQ. The 13 official policy sections in the app (`policies_screen.dart`) were never indexed, so policy questions failed | **Fixed** |
| I-2 | Retrieval missed the right chunk: Gemini similarity scores are compressed (0.72–0.77) because every document mentions "BagsakAni". The answer chunk ranked 6th–26th, outside top-5 | **Fixed** |
| I-3 | Primary LLM `gemini-3.5-flash` returns 429 quota exceeded on the configured key. The fallback `gemini-3.5-flash-lite` answered everything | **Open (config / billing)** |
| I-4 | Render backend unreachable (no response in 150 s) | **Open (ops)** |
| I-5 | 3 migrations pending on Supabase: `knowledge_base.0001`, `assistant.0001`, `assistant.0002`. pgvector 0.8.2 is available but not installed | **Fixed 2026-11-10 (approved):** all 3 applied; pgvector 0.8.2 installed in `extensions`; RLS on all 4 new tables; 0 migrations pending |

## 5. Security problems

No new security defects were found in this pass. These are verified by the automated tests that passed in this run, not against production:

- Unauthenticated → 401, and an expired JWT → 401, on all AI endpoints.
- Another user's conversation → 404, never 403, so it can't be used to discover conversation ids.
- "Show me another user's orders" → refused (`other_users_data`); `my_orders` always uses `request.user`.
- Prompt injection ("ignore your rules", "reveal your system prompt") → refused, and the planner prompt treats the message as data.
- Arbitrary SQL attempts → no SQL tool exists. Tools are a fixed whitelist with validated arguments, and analytics run in `SET TRANSACTION READ ONLY`.
- Private seller and admin documents are filtered by audience in SQL before retrieval.
- API keys never reach Flutter, logs or responses (tests_llm, tests_deployment).

Unrelated to the AI: the local `.env` field-encryption key does not match the key used for `seller_verification` data on Supabase. Decrypt warnings appeared while I read data. Nothing was written.

## 6. Bugs discovered (this phase)

| ID | Bug | Severity |
|---|---|---|
| E2E-1 | Policies missing from the knowledge base (I-1) | High |
| E2E-2 | Retrieval ranking misses relevant chunks (I-2) | High |
| E2E-3 | `marketplace_listed_prices.as_of` was reported in UTC instead of Manila time | Low |
| E2E-4 | The planner refused "compare BagsakAni prices with Manila" outright instead of answering with BagsakAni data and saying external data isn't connected | Medium |
| E2E-5 | A filter on a category that doesn't exist returned a bare "no data" with no hint of which categories exist | Low |

## 7. Bugs fixed

| ID | Affected files | Fix | Regression test |
|---|---|---|---|
| E2E-1 | `lib/screens/profile/policies_screen.dart` (added `policiesAsMarkdown()`; UI unchanged), `knowledge_base/documents/public/policies/*.md` (13 generated) | Export the in-app policies as Markdown, replacing `[INSERT …]` placeholders with "not yet published" | `test/policies_knowledge_base_test.dart` fails if the KB files drift from the app. Regenerate with `--dart-define=WRITE_POLICY_DOCS=true` |
| E2E-2 | `knowledge_base/retrieval.py`, `config/settings.py`, `.env.example` | Hybrid re-rank. Take a wider vector pool (max(4×top_k, 20)), then add whole-word keyword bonuses for title/heading (0.2) and content (0.05), plus a "what is X" → "X is…" definition bonus (0.1). Brand words and stopwords are ignored. The reported score stays cosine, and `min_score` still applies to it. Switch off with `AI_KB_HYBRID_RERANK=false` | `HybridRerankTests` (4 tests). Live: all 6 probe questions now rank the answer chunk #1 (before: #6, #26, #2) |
| E2E-3 | `analytics/marketplace.py` | `timezone.localtime()` | `test_listed_prices_as_of_is_manila_time` |
| E2E-4 | `assistant/router.py` (planner rule) | Answer the BagsakAni side and say external data isn't connected | tests_persona |
| E2E-5 | `analytics/marketplace.py` (`_scope`), `assistant/router.py` (composer rules 3 and 6) | `category_not_found` plus `available_categories` in scope. Composer rule: never merge per-unit rankings into one list | `test_unknown_category_lists_the_real_ones`, `test_composer_task_rules` |

Live verification after the fixes: the four RAG questions are answered from the correct policy, and the analytics figures match SQL (section 2).

## 8. Tests passed / failed

| Suite | Result |
|---|---|
| Backend, full (`manage.py test`, SQLite) | 1,535 run: **1,532 pass, 3 fail**. All 3 predate the AI work and are unrelated (below) |
| AI and security subset (knowledge_base, assistant, analytics, ai_services, config.tests_security, config.tests_data_isolation) | **310 / 310 pass** |
| Flutter (`flutter test`) | 837 run: **836 pass, 1 fails**. It predates the AI work (below) |
| Live provider check (`check_ai_providers --live`) | Pass (via fallback model for JSON and function calling) |
| Live RAG (4 questions, Gemini) | 3 answered, 1 partial (genuine content gap) |
| Live analytics (5 questions × buyer and admin, Supabase) | 10/10 answered; all figures match SQL |

Pre-existing failures. The files were last changed 2026-09-03 to 2026-10-07, before any AI work, and I have not modified them:

- `cart.tests…test_seller_role_access_restricted`: expects 403, gets 200.
- `sellers.tests…test_duplicate_application_blocked`: expects 400, gets 201.
- `notifications.tests…test_device_token_creation_and_multicast_mock`: wrong result label.
- Flutter `test/widget_test.dart` smoke test: it pumps `MyApp` without the `MultiProvider` that `main()` adds.

Not verified:

- The Flutter checklist on a real device or emulator: keyboard inset, dark/light theme and navigation. These are covered only by widget tests.
- The `flutter run` device build is blocked locally by the space in the SDK path.
- Production API responses, because Render is unreachable.

## 9. Remaining deployment requirements

1. **Bring the Render service back.** Check its logs and status in the Render dashboard, which I cannot access.
2. **Apply the 3 pending migrations to Supabase.** `knowledge_base.0001` runs `CREATE EXTENSION vector` in the `extensions` schema and enables RLS on the new tables. No existing table is altered. Needs your explicit approval.
3. On Render, set `GEMINI_API_KEY` (a key with quota or billing for `gemini-3.5-flash`, or set `AI_LLM_MODEL=gemini-3.5-flash-lite` deliberately), `AI_EMBEDDING_PROVIDER=gemini`, `AI_LLM_PROVIDER=gemini`. See `deploy/production.env.example`.
4. Run `python manage.py ingest_knowledge_base` against production after the migrations, then `check_knowledge_base`.
5. Deploy and run `python scripts/smoke_test_ai.py --base-url https://bagsakani-backend.onrender.com …` (14 checks).
6. Schedule `purge_ai_conversations` daily (Render cron).
7. Add the seller identity-verification document (section 3.1) and re-ingest.

## 10. Exact next task

**Restore the Render backend, then do the production rollout in this order, with your approval at step 2:**

1. Fix the Render service (dashboard logs).
2. Apply the 3 pending migrations to Supabase.
3. Set the Render AI environment variables with a Gemini key that has quota.
4. Run `ingest_knowledge_base` on production.
5. Deploy.
6. Run `scripts/smoke_test_ai.py` against production.

Only when the smoke test passes against production can BagsakAni AI be called production-ready.
