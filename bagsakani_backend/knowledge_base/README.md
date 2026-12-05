# knowledge_base — documentation RAG store for the BagsakAni AI assistant

Ingestion pipeline: **document → extract text → chunk → embed → store (pgvector)**.
Query pipeline: **question → embed → cosine search (filtered by audience) → chunks with citations**.

Marketplace data (products, prices, stock, orders, sales) is **not** stored here; the assistant
queries it live with access checks. See `docs/AI_ASSISTANT_SPEC.md` at the repo root.

## Layout

| Path | Purpose |
|---|---|
| `ai_services/embeddings.py` | Embedding providers (`gemini`, `hashing`), configured by `AI_EMBEDDING_*` only |
| `knowledge_base/models.py` | `KnowledgeDocument`, `KnowledgeChunk` (pgvector `vector` column) |
| `knowledge_base/security.py` | File-name rules and credential scan |
| `knowledge_base/loaders.py` | Markdown / TXT / PDF text extraction |
| `knowledge_base/chunking.py` | Heading-aware chunking with overlap |
| `knowledge_base/ingestion.py` | Discovery, change detection, embedding reuse, storage, pruning |
| `knowledge_base/retrieval.py` | `search()`, `search_for_user()`, `audiences_for_user()` |
| `knowledge_base/documents/` | The source files (`public/`, `sellers/`, `admin/`) — see its README |

## Setup

1. Install dependencies (adds `pgvector`, `pypdf`):

       pip install -r requirements.txt

2. Configure (defaults shown; see `.env.example`):

       AI_EMBEDDING_PROVIDER=gemini
       AI_EMBEDDING_MODEL=gemini-embedding-001
       AI_EMBEDDING_DIMENSIONS=768
       AI_EMBEDDING_API_KEY=        # blank = reuse GEMINI_API_KEY

3. Apply the migration (enables pgvector on Supabase, creates two tables, enables RLS on them):

       python manage.py migrate knowledge_base

4. Check, then ingest:

       python manage.py check_knowledge_base            # add --live to test one embedding call
       python manage.py ingest_knowledge_base --dry-run
       python manage.py ingest_knowledge_base

5. Try retrieval:

       python manage.py search_knowledge_base "How do I pay?"
       python manage.py search_knowledge_base "Bagsak Presyo" --as seller --full

On Render, run step 4 from the Shell tab (or as a one-off job) after deploying document changes.
Unchanged files make no API calls, so re-running is cheap.

## Commands

| Command | What it does |
|---|---|
| `ingest_knowledge_base [paths…] [--dry-run] [--force] [--prune]` | Index all or some files. `--force` re-processes unchanged files (still reuses vectors). `--prune` deletes rows whose file is gone. Exits non-zero if any file failed. |
| `search_knowledge_base "question" [--as public\|seller\|admin] [--top-k N] [--min-score X] [--category C] [--full]` | Retrieval as a given audience. |
| `check_knowledge_base [--live]` | pgvector status, provider config (key shown only as set/not set), counts by status and model. |

## Behaviour

- **Re-indexing:** a file is skipped when its bytes, `CHUNKER_VERSION` and embedding identity are unchanged.
  Changed files are re-chunked; chunks whose exact embedded text already has a vector for the same
  model reuse it. Old chunks are replaced in one transaction only after all new vectors are ready.
- **Duplicates:** identical chunks inside a document are stored once (unique `document + content_hash`).
- **Changing the embedding model/dimensions:** no migration. Re-run ingestion; retrieval only compares
  vectors of the configured identity, so mixed old/new vectors are never compared.
- **PDFs:** text layer only. Scans/images are recorded as `NO_TEXT`; password-protected or corrupt PDFs as `FAILED`.
- **Security:** only `.md/.markdown/.txt/.pdf` inside the documents folder; `.env*`, key/credential-like
  names, hidden and `_` files are refused; text matching credential patterns rejects the whole document
  (status `REJECTED`, matched value never logged). Audience is enforced in SQL from the user's role.
- **Search index:** exact cosine search (no ANN index). Fine for thousands of chunks. If the KB grows
  past ~50k chunks, add a partial HNSW index for the active dimension, e.g.
  `CREATE INDEX ... USING hnsw ((embedding::vector(768)) vector_cosine_ops) WHERE embedding_model = '…'`
  and cast in the query.

## RAG question answering (`knowledge_base/answering.py`)

    question -> validate -> embed + retrieve (audience-filtered in SQL) -> re-check access
             -> select context (per-document cap, character budget) -> LLM (JSON) -> validate citations

Entry points:

- `answer_for_user(user, question, top_k=None, category=None)` — the normal entry; access comes from the user.
- `answer_question(question, audiences, ...)` — lower level; callers must derive `audiences` server-side.
- `POST /api/knowledge-base/ask/` — `{"question": "...", "category"?: "help", "top_k"?: 1-10}`.
  Requires a JWT; throttle scope `knowledge_base_ask` (`AI_RAG_RATE`, default 30/h per user).

Response (`RAGAnswer.to_dict()`):

| Field | Meaning |
|---|---|
| `status` | `answered`, `partial` (part covered, or sources disagree) or `not_found` |
| `answer` | Short answer in the question's language. For `not_found` always the fixed wording. |
| `sources` | Cited sources only: `id`, `document_id`, `title`, `section`, `category`, `page_start/end`, `score`. File paths are not exposed. |
| `general_information` | General farming info, separate from official BagsakAni info (show it with a "General information" label). |
| `documents_conflict` | The cited documents disagree; the answer says so instead of choosing. |
| `llm_called`, `model`, `retrieved_count`, `context_count`, `top_score`, `elapsed_ms` | Diagnostics |

Errors: `400 {"code": "INVALID_QUESTION"}`, `401` without login, `429` throttled,
`503 {"code": "AI_BUSY" | "AI_TIMEOUT" | "AI_UNAVAILABLE" | "AI_NOT_CONFIGURED" | "AI_BLOCKED" | "AI_BAD_RESPONSE"}`.
Messages are safe to show; upstream details stay in the server log.

Guarantees enforced in code:

- No retrieved chunk above `AI_RAG_MIN_SCORE` → fixed not-found answer, **LLM not called**.
- Every chunk is re-checked against the caller's audience before it enters the prompt.
- `answered`/`partial` must cite a source that was actually provided, or it becomes `not_found`.
  Unknown citations are dropped; `[S1]` markers are stripped from the text.
- Document and question text is fenced as untrusted data; fence tags inside it are neutralized.
- Logs contain a 12-character question hash, lengths, counts, scores, status and model — never question or document text.

LLM settings (`AI_LLM_*`) are separate from embeddings (`AI_EMBEDDING_*`) and the freshness scanner.

## Testing without Flutter

Unit tests (offline: SQLite, `hashing` embeddings, scripted fake LLM):

    python manage.py test knowledge_base

From the command line, with real embedding and LLM calls:

    python manage.py ask_knowledge_base "How do I pay?"
    python manage.py ask_knowledge_base "Paano ako magbabayad?" --as seller --json
    python manage.py ask_knowledge_base "How do I pay?" --user someone@example.com   # that account's real access

Over HTTP (any client, e.g. curl or Postman), with a token from `POST /api/auth/login/`:

    curl -X POST http://localhost:8000/api/knowledge-base/ask/ \
         -H "Authorization: Bearer <access token>" -H "Content-Type: application/json" \
         -d '{"question": "How do I get my order?"}'

Tune `AI_RAG_MIN_SCORE` with `search_knowledge_base "question" --min-score 0` to see real scores for
on- and off-topic questions.

## Tests

    python manage.py test knowledge_base

Tests use the SQLite test database and the offline `hashing` provider — no network, key or pgvector needed.
`tests_answering.py` covers relevant retrieval, no relevant documents, incomplete/conflicting documentation,
multiple documents, unauthorized access (service and API) and LLM/embedding provider errors.
