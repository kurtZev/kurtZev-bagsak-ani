# BagsakAni knowledge base documents

Files here are the source of truth for the AI assistant's documentation
answers. Edit a file, then run:

    python manage.py ingest_knowledge_base

Only changed files are processed, and only new text is sent to the embedding API.

## Where a file goes decides who can read it

| Folder      | Who the assistant may show it to         |
|-------------|------------------------------------------|
| `public/`   | Everyone (buyers, sellers, guests)       |
| `sellers/`  | Approved sellers and administrators      |
| `admin/`    | Administrators only                      |

The second-level folder is the category, e.g. `public/policies/payment-policy.md`
has category `policies`. This README (at the top level) is never ingested.

## Supported files

- Markdown (`.md`, `.markdown`) — preferred. Use `#` headings; each chunk keeps
  its heading path so answers can cite "Payment Policy > GCash".
- Plain text (`.txt`).
- PDF (`.pdf`) with a real text layer. Scanned or photographed PDFs have no
  text and are recorded as "No readable text" (no OCR).

Optional Markdown front matter:

    ---
    title: Payment Policy
    category: policies
    audience: sellers    # can only make a file MORE restricted than its folder
    ---

## Never put these here

- Secrets: `.env` files, API keys, passwords, tokens, private keys, service
  account JSON. Such file names are refused, and text that looks like a
  credential makes the whole document be refused.
- Private seller or buyer data: verification documents, IDs, receipts,
  addresses, phone numbers. The assistant reads marketplace data live from the
  database with access checks; it must never be copied into documents.
- Marketplace numbers (prices, stock, sales). They go stale; the assistant
  queries them live.

Files or folders starting with `.` or `_` are ignored (use `_drafts/` for work in progress).
