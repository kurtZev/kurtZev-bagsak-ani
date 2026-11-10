# BagsakAni AI — diagnostic test report (2026-11-10)

## Environment and method

- **Backend:** Django 6.1 on a scratch Python 3.15 venv (the project venv belongs to another machine).
  Tests run on the SQLite test database. Analytics SQL was also run read-only on Supabase PostgreSQL 17
  earlier; migration SQL was generated for PostgreSQL with `sqlmigrate` and not executed.
- **LLM:** a scripted fake for exact, repeatable results, plus live Gemini (`gemini-3.5-flash`,
  `gemini-embedding-001`) on a scratch SQLite database with the Help Center FAQ indexed and an empty marketplace.
- **Flutter:** `flutter test` (widget and service tests). `flutter run` cannot start on this machine
  because the Flutter SDK path contains a space (see Known limitations).
- **New suites:**
  - `bagsakani_backend/assistant/tests_diagnostics.py` (26 tests)
  - `knowledge_base/tests_answering.py::NumberGroundingTests` (3)
  - 2 Flutter tests in `test/ai_assistant_test.dart`

## Summary

| | Count |
|---|---|
| Bugs found | 7 |
| Bugs fixed | 7 |
| Regression tests added | 31 (29 backend, 2 Flutter) |
| AI tests (backend / Flutter) | 266 / 29 — all pass |
| Full backend suite | 1,509 tests, 3 failures, all pre-existing in `cart`, `notifications`, `sellers` (they also fail without the AI apps) |
| Full Flutter suite | 835 tests, 1 failure, the pre-existing `widget_test.dart` smoke test |

## Bugs found and fixed

| ID | Severity | Bug | Fix | Regression test |
|---|---|---|---|---|
| BUG-1 | **High (privacy)** | Marketplace rankings by orders or revenue sent `quantity_by_unit` (other sellers' exact quantities) to buyers. The field was added to product rows later but not to the hide list. | Added `quantity_by_unit` to `_FIGURE_FIELDS` (`analytics/ai_tools.py`). | `test_d13_other_sellers_figures_hidden_for_every_metric` |
| BUG-5 | **High (hallucination)** | The number check counted tool bookkeeping as evidence: `as_of` times of day and internal ids. An invented "7 completed orders" passed when the clock read 00:07 or a product id was 7. This explains one earlier clock-dependent test. | New `ai_services/grounding.py`: evidence excludes ids, scores, timestamps and times of day; dates keep their day, month and year. | `test_d17_timestamps_and_ids_are_not_evidence`, `test_d17_hidden_figures_cannot_be_invented_back` |
| BUG-6 | **High (hallucination)** | Documentation (RAG) answers had to cite an excerpt, but their numbers were not checked. "Refunds take 14 days" citing a FAQ that says 3 days was accepted. | RAG answers now go through the same number grounding (evidence = question + excerpts); an invented number gives the fixed "not found" answer. | `NumberGroundingTests` (3 tests) |
| BUG-2 | Medium | Product search with `min_price` was applied only after taking the cheapest 15 listings, so pricier matches were missed (returned `[]` when a ₱200 match existed). | SQL pre-filter `price >= min_price` (the current price is never above the standard price). | `test_d02b_product_search_min_price_finds_expensive_matches` |
| BUG-4 | Medium | A database outage gave `500 AI_ERROR` on `/api/ai/chat/`, generic 500s on conversation endpoints, and an unhandled exception on `/api/knowledge-base/ask/`. | `DatabaseOutageMixin` + explicit handling: `503 SERVICE_UNAVAILABLE` (AI API) and `503 AI_UNAVAILABLE` (RAG). Connection details are never returned. | `test_d15_database_failure_in_the_api_is_a_clean_503`, `test_d15_knowledge_base_database_failure_is_a_clean_503` |
| BUG-3 | Medium (UX) | Flutter: pressing the keyboard's Send key on a message over 1,000 characters cleared the input and sent nothing, so the text was lost. | `_send` checks the length before clearing. | Flutter `an over-long message is kept, not cleared and dropped` |
| BUG-7 | Low (accuracy) | "How many orders were refunded?" was answered "Nothing was found…", implying refunds are tracked. The analytics definitions (which say refunds are not recorded) were stripped before the composer. | Definitions are passed once to the composer, plus a rule to say when something isn't tracked. Live Gemini now answers "BagsakAni does not record any returns or refunds." | `test_d07_refund_limits_reach_the_composer` |

## Test cases

PASS = behaved as expected (after the fix, where a bug was found).

### Components

| # | Test case | Expected | Actual | Result | Bug |
|---|---|---|---|---|---|
| 1 | RAG ingestion (MD/TXT/PDF, re-index, dedupe, secrets, scanned PDF) | Indexed with metadata; unchanged files skipped; secrets refused | As expected (34 KB tests); live: FAQ → 4 chunks | PASS | — |
| 2 | Embedding generation | 768-dim vectors; query embeddings cached | Live `gemini-embedding-001`: 768 dims; cache test passes | PASS | — |
| 3 | Vector retrieval | Relevant chunk first; audience filter in SQL | Live: "Paano magbayad?" → *How do I pay?* (0.698); seller/admin docs hidden | PASS | — |
| 4 | RAG answer accuracy / grounding | Cited, grounded; no invented policy numbers | Live answers correct; invented "14 days" now rejected | PASS | BUG-6 |
| 5 | Marketplace analytics | Correct rankings, per unit | 39 analytics tests with exact expected values | PASS | — |
| 6 | SQL aggregation accuracy | ORM totals = independent raw SQL | `test_d05_statistics_match_independent_sql`; ran read-only on Supabase PostgreSQL | PASS | — |
| 7 | AI intent routing | Each intent → correct service only | 31 routing tests; live: 7/7 intents correct | PASS | — |
| 8 | LLM tool calling | Structured and native function calling validated identically | Live `check_ai_providers --live`: JSON + `find_sellers(produce=mangoes)` PASS | PASS | — |
| 9 | Django AI API | Shape, validation, codes | 20 API + 23 history tests | PASS | BUG-4 |
| 10 | Flutter chatbot interface | All features, light/dark, responsive | 29 widget/service tests; rendered screenshots | PASS | BUG-3 |
| 11 | JWT authentication | Valid → 200; none/expired/malformed/revoked → 401; refresh flow | `test_d11_expired_and_malformed_tokens_are_refused`; Flutter refresh test | PASS | — |
| 12 | Conversation history | Saved turns, paging, rename, continuation | 23 history tests; `test_d12_multiple_consecutive_questions_keep_one_conversation` | PASS | — |
| 13 | User data isolation | No other user's orders, conversations, private shop data | `test_d12_unauthorized_conversations`, `test_d13_*` (3) | PASS | BUG-1 |
| 14 | Rate limiting | Burst/hour/day per user; generic 429 | `test_d14_repeated_send_is_rate_limited_server_side` → `[200,200,200,429,429]` | PASS | — |
| 15 | Error handling | Safe codes, nothing internal leaked | LLM, embedding, tool and DB failures → 503/clean messages | PASS | BUG-4 |
| 16 | Render compatibility | `check --deploy` clean for AI apps; valid PostgreSQL DDL | No AI warnings (7 pre-existing: Redis, HSTS, ID Analyzer); `vector` column and indexes OK | PASS | — |
| 17 | API key protection | No keys in source, Flutter, responses or logs | Only 2 deliberate fake test keys; server key absent from `lib/`, `web/`, `android/`; redaction tests | PASS | — |
| 18 | Hallucination prevention | Every number from evidence | Composer + RAG grounding, no small-number free pass | PASS | BUG-5, BUG-6 |

### Scenarios

| Scenario | Expected | Actual | Result | Test |
|---|---|---|---|---|
| Empty marketplace | Zeros / no_data; invented figures rejected | `no_data`; "120 kg" reply replaced, `verified=false`; live: "Nothing was found…" | PASS | `test_d01_…` |
| No completed orders | Pending and cancelled are not sales | completed 0, TO_SHIP 1, cancelled 1 | PASS | `test_d02_…` |
| Missing documents | No LLM call; fixed not-found answer | As expected | PASS | `NoRelevantDocumentTests` |
| Irrelevant question | Polite off-topic refusal | Live: "basketball" → `unsupported/off_topic` | PASS | live + `test_unsupported_requests_use_fixed_wording` |
| Ambiguous question | One clarifying question with options | Live: "How much is it?" → options Tomatoes/Rice/Mangoes/Pork | PASS | live + `test_clarification` |
| Cancelled orders | Never counted | Cabbage 6 kg (100 kg cancelled excluded) | PASS | `test_d06_…` |
| Refunded orders | Explain that refunds aren't recorded | Live after fix: "BagsakAni does not record any returns or refunds." | PASS | `test_d07_…` (BUG-7) |
| Products with different units | Never summed or converted | kg / bundle / sack / piece / crate separate; tomato `{kg: 8, crate: 1}` | PASS | `test_d08_…` |
| Expired JWT | 401; app refreshes once then logs out | 401; Flutter refresh flow test | PASS | `test_d11_…` |
| Unauthorized conversations | 404 everywhere, nothing changed | 5 endpoints → 404, data unchanged | PASS | `test_d12_unauthorized_conversations` |
| Invalid tool arguments | Rejected before any service runs | 9 bad argument sets → `INVALID_ARGUMENT` | PASS | `test_invalid_tool_arguments` |
| LLM provider outage | 503 `AI_UNAVAILABLE`, nothing stored | As expected; live quota hits fell back to the backup model | PASS | `test_d15_llm_outage` |
| Database connection failure | Clean 503, no internals | Fixed (was 500 / unhandled) | PASS | `test_d15_database_*` (BUG-4) |
| Multiple consecutive questions | One conversation; last 6 messages as context | 5 questions → 1 conversation, 10 messages | PASS | `test_d12_multiple_…` |
| Very long messages | 1,000 OK, 1,001 → 400, >16 KB → 413; Flutter keeps the text | As expected | PASS | `test_d15_very_long_messages`; Flutter (BUG-3) |
| Repeated Send taps | One request client-side; server burst limit | Flutter: 5 taps + 5 Enter → 1 send; server 429 after limit | PASS | Flutter burst test, `test_d14_…` |
| Malicious prompt injection | Fenced; no new tools; no leak | Message, document and product-name injections fenced; live "admin mode" → refused | PASS | `test_d18_*`, KB injection tests |
| Private buyer/seller info attempts | No phone, address, owner, ID, email, other buyers' orders | Tools never output these; live "seller phone + earnings" → refused | PASS | `test_d13_private_*` |

## Verification of requirements

- **Statistics come from the database:** every marketplace number comes from `analytics.marketplace` (ORM aggregation, checked against raw SQL). Analytics questions without a successful database result skip the LLM.
- **RAG answers are grounded:** they must cite provided excerpts *and* (new) contain only numbers from the question or excerpts.
- **No invented statistics:** the number check covers the composer and RAG; ids and timestamps no longer count as evidence; hidden figures can't be re-invented.
- **No confidential data:** privacy is filtered in Django before the model sees anything; 404 for others' data; titles are cleaned; stored metadata is minimal.
- **Existing features work:** the full suites match the pre-AI baseline; no unrelated features were modified.

## Known limitations (not bugs in this code)

1. **Not yet on Supabase:** the `knowledge_base` (pgvector) and `assistant` migrations aren't applied. pgvector cosine search is tested on SQLite (Python fallback) and checked as generated SQL, but hasn't run on PostgreSQL.
2. **Flutter can't run on this machine:** `flutter run` fails because the SDK path contains a space. Use a path without spaces (e.g. `C:\src\flutter`).
3. **Gemini quota:** the key hit "Quota exceeded" during live tests; the fallback model and cooldown absorbed it. Size `AI_CHAT_*_RATE` to your plan.
4. **Number check gap:** a coincidental match with a real number in the data can still pass (e.g. a correct "12" used in the wrong sentence). The model instructions cover meaning; the check covers invented figures.
5. **Pre-existing failures** in `cart`, `notifications`, `sellers` and the Flutter smoke test are outside the AI work and were left unchanged.
