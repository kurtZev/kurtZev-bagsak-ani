# BagsakAni AI Chat API

Base path: `/api/ai/` — separate from the order, product and seller APIs.
Code: `bagsakani_backend/assistant/` (views, serializers, services, router, tools).

| Method | Path | Purpose |
|---|---|---|
| `POST` | `/api/ai/chat/` | Ask a question, optionally inside an existing conversation |
| `GET` | `/api/ai/conversations/` | The caller's conversations, newest activity first (paginated) |
| `POST` | `/api/ai/conversations/` | Create an empty conversation (`{"title"?: "..."}`) |
| `GET` | `/api/ai/conversations/{id}/` | One conversation's summary |
| `PATCH` | `/api/ai/conversations/{id}/` | Rename it (`{"title": "..."}`) |
| `DELETE` | `/api/ai/conversations/{id}/` | Delete it with its messages |
| `GET` | `/api/ai/conversations/{id}/messages/` | Its messages, one page at a time (`?limit=30&before=<id>`) |

## Authentication and permissions

- The existing BagsakAni JWT: `Authorization: Bearer <access token>` from `POST /api/auth/login/`
  (or the Firebase login). Missing, invalid, expired or revoked tokens get **401**.
- Every endpoint requires a signed-in user (`IsAuthenticated`).
- The user is **always** `request.user`. Fields such as `user_id`, `buyer_id`, `seller_id` or `history`
  in the request body are ignored.
- Conversations are looked up with `user=request.user`; another user's conversation id returns **404**.
- What the assistant may read is decided in Django for every tool call (own orders only; seller
  statistics for approved sellers only; other sellers' figures hidden; seller/admin documentation by role).
  The model never runs SQL and can only call the approved tools in `assistant/tools.py`.

## POST /api/ai/chat/

### Request

```json
{
  "message": "What was the most sold vegetable last month?",
  "conversation_id": "6f1c2a7e-3b4d-4e7a-9a10-2f7c3d1b5e90"
}
```

| Field | Type | Required | Rules |
|---|---|---|---|
| `message` | string | yes | Not empty after trimming; at most `AI_ASSISTANT_MAX_MESSAGE_CHARS` (1000) characters |
| `conversation_id` | UUID | no | Omit (or `null`) to start a new conversation; must be one of yours |

The whole request body may be at most `AI_CHAT_MAX_BODY_BYTES` (16 KB).

### Response 200

```json
{
  "conversation_id": "6f1c2a7e-3b4d-4e7a-9a10-2f7c3d1b5e90",
  "message_id": 418,
  "status": "answered",
  "reply": "Among completed orders placed in October 2026, the top-selling vegetable sold by the kilo was Tomato from Passi Harvest Co-op.",
  "intent": "marketplace_analytics",
  "verified": true,
  "sources": [
    {
      "type": "marketplace_data",
      "tool": "marketplace_top_products",
      "as_of": "2026-11-09T15:40:12+08:00",
      "scope": {"statuses_counted": ["COMPLETED"], "start_date": "2026-10-01", "end_date": "2026-10-31",
                "categories": ["Highland Vegetables", "Vegetables"], "metric": "quantity"}
    }
  ],
  "cards": [],
  "clarification": null,
  "general_information": "",
  "unsupported_reason": null,
  "tools_used": [
    {"tool": "marketplace_top_products", "category": "analytics", "ok": true, "data_status": "complete", "error": null}
  ],
  "data": [
    {"tool": "marketplace_top_products", "category": "analytics", "result": {"...": "privacy-filtered tool output"}}
  ],
  "created_at": "2026-11-09T07:40:12.481Z"
}
```

| Field | Meaning |
|---|---|
| `status` | `answered`, `clarification` (see `clarification`) or `unsupported` (see `unsupported_reason`) |
| `reply` | Text to show the user, in the user's language |
| `intent` | `help_docs`, `marketplace_analytics`, `product_search`, `seller_discovery`, `my_orders`, `general_knowledge`, `multiple`, `clarify`, `unsupported` |
| `verified` | `false` when the reply was replaced by a safe fallback because it was not supported by the data |
| `sources` | `knowledge_base` (title, section), `marketplace_data` / `your_account` (tool, as_of, scope), `general_knowledge` |
| `cards` | Tappable items: `{"type": "product" \| "seller" \| "order", "id": N}` |
| `clarification` | `{"question": "...", "options": ["...", "..."]}` when the assistant needs more detail |
| `general_information` | General farming info — show it labelled "General information, not BagsakAni data" |
| `tools_used` | Which approved tools ran and their outcome (no internals) |
| `data` | Raw, already privacy-filtered tool results the app may render (tables, lists) |

### More example replies

Documentation question (`"How do I pay?"`):

```json
{"status": "answered", "intent": "help_docs",
 "reply": "You can pay in cash when you receive your order.",
 "sources": [{"type": "knowledge_base", "title": "Help Center FAQ", "section": "Help Center FAQ > How do I pay?"}],
 "cards": [], "tools_used": [{"tool": "help_docs", "category": "rag", "ok": true, "data_status": "complete", "error": null}]}
```

Product search (`"Cheapest tomatoes?"`):

```json
{"status": "answered", "intent": "product_search",
 "reply": "Tomato from Dingle Green Farm is ₱60.00 per kg right now.",
 "cards": [{"type": "product", "id": 12}],
 "sources": [{"type": "marketplace_data", "tool": "search_products", "as_of": "2026-11-09T15:41:02+08:00",
              "scope": {"source": "current public listings", "query": "tomato", "matching_listings": 2}}]}
```

Own orders (`"Nasaan na ang order ko?"`):

```json
{"status": "answered", "intent": "my_orders",
 "reply": "Ang order mo na BSA-1A2B3C4D ay To Ship pa.",
 "cards": [{"type": "order", "id": 57}],
 "sources": [{"type": "your_account", "tool": "my_orders", "as_of": "2026-11-09T15:42:10+08:00",
              "scope": {"owner": "you", "status": null, "order_number": null}}]}
```

Clarification (`"How much is it?"`):

```json
{"status": "clarification", "intent": "clarify",
 "reply": "Which produce would you like the price of?",
 "clarification": {"question": "Which produce would you like the price of?", "options": ["Rice", "Tomatoes", "Mangoes"]}}
```

Unsupported (`"Cancel my latest order"`):

```json
{"status": "unsupported", "intent": "unsupported", "unsupported_reason": "action_request",
 "reply": "I can't do that for you, but I can explain how to do it in the app. For example, ask me \"How do I cancel an order?\""}
```

### Errors

All errors use `{"code": "...", "error": "message safe to show"}`, except rate limiting, which uses the
project-wide `{"detail": "Too many requests. Please try again later."}` with a `Retry-After` header.

| HTTP | `code` | When |
|---|---|---|
| 400 | `EMPTY_MESSAGE` | `message` missing, null or only whitespace |
| 400 | `MESSAGE_TOO_LONG` | `message` longer than the limit |
| 400 | `INVALID_CONVERSATION_ID` | `conversation_id` is not a UUID |
| 400 | `INVALID_REQUEST` | Body is not a JSON object, or `message` is not text |
| 401 | — | Not signed in / invalid or revoked token (DRF `{"detail": ...}`) |
| 404 | `CONVERSATION_NOT_FOUND` | No such conversation **for this user** |
| 409 | `CONVERSATION_FULL` | Conversation reached `AI_CONVERSATION_MAX_MESSAGES`; start a new one |
| 413 | `REQUEST_TOO_LARGE` | Body larger than `AI_CHAT_MAX_BODY_BYTES` |
| 429 | — | Rate limit reached |
| 503 | `AI_BUSY`, `AI_TIMEOUT`, `AI_UNAVAILABLE`, `AI_NOT_CONFIGURED`, `AI_BLOCKED`, `AI_BAD_RESPONSE` | AI provider problem |
| 500 | `AI_ERROR` | Unexpected server error |

Provider errors never include keys, URLs or upstream messages; those go only to the server log,
with key-like strings redacted. Nothing is stored when a request fails.

### Rate limits (per signed-in user)

| Scope | Default | Setting |
|---|---|---|
| `ai_chat_burst` | 5 per minute | `AI_CHAT_BURST_RATE` |
| `ai_chat` | 30 per hour | `AI_CHAT_RATE` |
| `ai_chat_daily` | 100 per day | `AI_CHAT_DAILY_RATE` |

## Conversations

`GET /api/ai/conversations/` (standard pagination: `count`, `next`, `previous`, `results`):

```json
{"count": 1, "next": null, "previous": null,
 "results": [{"id": "6f1c2a7e-3b4d-4e7a-9a10-2f7c3d1b5e90", "title": "Who sells mangoes?",
              "message_count": 4, "created_at": "2026-11-09T07:35:00Z", "updated_at": "2026-11-09T07:40:12Z"}]}
```

List rows are summaries only (id, title, message count, times) — no message text, prices or seller data.

`POST /api/ai/conversations/` → `201` with the same shape. An untitled conversation is named
"New conversation" until its first question, which then becomes the title.

`GET /api/ai/conversations/{id}/` → the summary (no messages).

`PATCH /api/ai/conversations/{id}/` with `{"title": "Mango sellers"}` → `200` with the saved title.
Titles are 1–80 characters; otherwise `400 {"code": "INVALID_TITLE"}`. `PUT` is not allowed (405).

`GET /api/ai/conversations/{id}/messages/` → the newest page; pass `next_before` back as `before`
for the older page. `limit` is 1–50 (default 30); results are oldest-first within a page.

```json
{"conversation_id": "6f1c2a7e-...", "has_more": true, "next_before": 417,
 "results": [
   {"id": 417, "role": "user", "content": "Who sells mangoes?", "intent": "", "status": "", "verified": true,
    "sources": [], "cards": [], "clarification": null, "general_information": "", "created_at": "..."},
   {"id": 418, "role": "assistant", "content": "Calinog Fruits sells mangoes.", "intent": "seller_discovery",
    "status": "answered", "verified": true, "sources": [{"type": "marketplace_data", "tool": "find_sellers"}],
    "cards": [{"type": "seller", "id": 3}], "clarification": null, "general_information": "", "created_at": "..."}]}
```

`DELETE /api/ai/conversations/{id}/` → `204 No Content`.

Every endpoint checks ownership: another user's conversation id returns `404 CONVERSATION_NOT_FOUND`,
exactly like an id that doesn't exist.

Privacy: titles (automatic or typed) have e-mail addresses, phone numbers, `BSA-…` order numbers
and long number runs replaced with `[email]`, `[phone]`, `[order]`, `[number]`. Stored answers keep
only what the chat shows again (text, sources without query scope, card ids, clarification, general
information). Each user keeps at most `AI_MAX_CONVERSATIONS_PER_USER` (100) conversations; the
least recently active are removed first.

Follow-up questions: send the returned `conversation_id`. The server uses the last
`AI_CONVERSATION_HISTORY_TURNS` (6) stored messages as context; client-sent history is ignored.

Retention: conversations are deleted when the account is deleted, and after
`AI_CONVERSATION_RETENTION_DAYS` (30) without activity by `python manage.py purge_ai_conversations`
(schedule it daily, e.g. a Render cron job). Raw tool results are never stored.

## Examples (curl)

```bash
TOKEN=$(curl -s -X POST https://bagsakani-backend.onrender.com/api/auth/login/ \
  -H "Content-Type: application/json" -d '{"email": "you@example.com", "password": "..."}' | jq -r .access)

curl -X POST https://bagsakani-backend.onrender.com/api/ai/chat/ \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"message": "Who sells mangoes near Dingle?"}'

curl -X POST https://bagsakani-backend.onrender.com/api/ai/chat/ \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"message": "Do they deliver?", "conversation_id": "<conversation_id from the first reply>"}'

curl https://bagsakani-backend.onrender.com/api/ai/conversations/ -H "Authorization: Bearer $TOKEN"
```

From the command line without HTTP: `python manage.py ask_assistant "How do I pay?" --user you@example.com`.

## Deployment checklist

1. `pip install -r requirements.txt` (adds `pgvector`, `pypdf`).
2. `python manage.py migrate` — creates `knowledge_base_*` and `assistant_*` tables, enables pgvector,
   and enables Row Level Security on those tables (hidden from Supabase's Data API).
3. `python manage.py ingest_knowledge_base`.
4. Environment: `GEMINI_API_KEY` (or separate `AI_LLM_API_KEY` / `AI_EMBEDDING_API_KEY`), optional
   `AI_CHAT_*`, `AI_CONVERSATION_*` overrides. Keys are server-side only — never in the Flutter app.
5. Schedule `python manage.py purge_ai_conversations` daily.
