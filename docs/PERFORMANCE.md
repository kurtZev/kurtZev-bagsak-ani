# BagsakAni performance audit — 2026-11-25

## Baseline (production, measured from the Philippines with curl)

| Request | Time |
|---|---|
| `/healthz` after idle (cold start) | **46.4 s** |
| `/healthz` warm | 0.43 s |
| `/api/categories/` warm (1 SQL query) | ~1.0 s |
| `/api/products/` warm (20 cards) | **5.6–6.4 s** |
| `/api/products/?search=tomato` (no results) | 1.7 s |

Responses are already Brotli-compressed by Render/Cloudflare (product page: 2.7 KB on the wire).

## Root causes (measured)

1. **N+1 queries on every product list.** One page of 20 cards ran **91 SQL queries**: images, variants, scheduled sales and the shop's following count were fetched once per card, and ratings and follower counts once per shop. Each query is a round trip to Supabase (about 60 ms from Render; 91 queries ≈ 5.5 s, which matches the measurement). SQL execution itself is ~1 ms (`EXPLAIN ANALYZE`), so indexes are not the bottleneck at the current data size (9 products, 22 orders).
2. **Personalized feed scored the whole catalog with queries.** With a signed-in buyer, `rank_newsfeed_products` ran ~7 interest queries for *every matching product*, not only the 20 on the page, so cost grew with the catalog.
3. **New database connection on every request.** With the transaction pooler (port 6543), `CONN_MAX_AGE=0` opened a fresh TLS connection per request. Measured: ~1.2 s to connect versus ~140 ms per query from the Philippines.
4. **Flutter opened a new HTTPS connection per request.** It used top-level `http.get`/`http.post`, so no keep-alive.
5. **Home screen waited for GPS (up to 5 s) before starting any request.**
6. **Cold start:** Django boots in ~1.8 s locally. The remaining ~44 s is Render's free instance spinning up.

## Changes

| Area | File(s) | Change |
|---|---|---|
| Product lists | `products/services/listing.py` (new), `products/views.py`, `sellers/views.py` | One queryset loads seller/user/subscription, category, images, variants, bulk tiers and upcoming sales for every card list (list, feed, search, detail GET, mine, favorites, featured, bagsak-presyo, seller shop). Favorites and the seller shop now carry the placement annotations, which removes one query per card. |
| Nested shop figures | `products/serializers.py` (`ProductListSerializer`), `accounts/follows.py`, `sellers/serializers.py` | Ratings and follower/following counts for all shops on a page are loaded in 3 grouped queries. `following_count` is cached per account. |
| Cover photo | `products/models.py` | `current_ai_image_reference` reuses the prefetched gallery. |
| Feed scoring | `products/services/recommendation_engine.py` | `BuyerInterestProfile` loads the buyer's history in 7 queries and scores every product in memory with identical rules. The per-product function is kept and still used for notifications. |
| DB connections | `config/settings.py`, `requirements.txt` | psycopg connection pool (Django native), health-checked, prepared statements stay off (safe with Supavisor transaction mode). |
| Thread connections | `products/views.py`, `accounts/emails.py` | Background threads now return their DB connection. Without this, every product view would have leaked a pooled connection. |
| Flutter HTTP | `lib/services/api_service.dart` | One reused `http.Client` (keep-alive), kept per Zone so `http.runWithClient` test mocks still work. |
| Flutter home | `lib/screens/home/home_screen.dart` | Categories and notifications start before the GPS fix. Card images decode at 600 px instead of full size. |
| Tests | `products/tests_query_budget.py` (new) | Pins query counts so they do not grow with page size, shop count or catalog size. Proves the batched score equals the original for every factor and that the feed order is unchanged. |

## After (measured)

| Measurement | Before | After |
|---|---|---|
| SQL queries, `/api/products/` (20 cards, sqlite test DB) | 91 | **9** |
| SQL queries, personalized feed | ~7 × catalog size + ~90 | **constant (≤ 22)** |
| `/api/categories/` warm, against real Supabase from PH, pool off → on | 1.04–1.10 s | **0.30–0.35 s** |
| `/api/products/` against real Supabase from PH (9 queries × ~170 ms on this link) | n/a | 2.1–2.5 s |

**Expected on Render (estimate, not measured):** ~60 ms per query × 9, plus no connect cost, puts warm `/api/products/` at roughly **0.6–1.0 s** end to end from the Philippines, down from 5.6–6.4 s. Re-measure after deploy:

```bash
curl -s -o /dev/null -w "ttfb=%{time_starttransfer}\n" https://bagsakani-backend.onrender.com/api/products/
```

## Deployment notes

- **No migrations.** No schema or data changes.
- **Dependency:** `psycopg[binary,pool]` (already in `requirements.txt`; Render installs it on build).
- **New optional env vars** (defaults are fine):
  - `DB_POOL` (`true`; set `false` to restore connect-per-request)
  - `DB_POOL_MIN_SIZE` (1)
  - `DB_POOL_MAX_SIZE` (8)
  - `DB_POOL_TIMEOUT` (15 s)
  - `DB_POOL_MAX_IDLE` (240 s)
  - `DB_POOL_MAX_LIFETIME` (1800 s)
- **API contracts unchanged.** Response fields and ordering are identical.

## Remaining bottlenecks and next steps (ranked by impact ÷ cost)

1. **Cold start, 46 s.** This is the Render free tier. *Render Starter (~US$7/month) removes spin-down* and is the most cost-effective fix. The existing `/healthz` pinger works around the problem rather than fixing it.
2. **Region distance.** Supabase runs in Tokyo (`ap-northeast-1`). Check the Render service region: Singapore is closest to both the Philippines and Tokyo. Each query costs one Render→Supabase round trip.
3. **Rate-limit counters in a Postgres table** (`DatabaseCache`). Each throttled request makes extra DB round trips. Render Key Value (free 25 MB tier), with `REDIS_URL` set, moves these counters and the chat channel layer to Redis. The code already supports it.
4. **Image bandwidth.** Uploads are capped at 1200 px / q85 (~150–300 KB each), so a 20-card page is ~3–5 MB on mobile data. Generating ~400 px thumbnails at upload (Pillow, a new field plus a migration) would cut that by ~80%. Supabase image transforms are a paid-plan feature.
5. Fold the 3 shop-stat queries into the main product query as subqueries (saves ~2 round trips per list).
6. Flutter: cache the access token in memory (saves a secure-storage read per request) and keep a stale-while-revalidate copy of categories.
7. Not audited in depth: chat WebSocket lifecycle and message pagination, orders/cart query counts. Use the `tests_query_budget.py` pattern to check them next.

## Pre-existing test failures (not caused by these changes)

- **Backend:** `cart.tests…test_seller_role_access_restricted`, `notifications.tests…test_device_token_creation_and_multicast_mock`, `sellers.tests…test_duplicate_application_blocked`. All three fail in isolation and are in untouched code.
- **Flutter:** `widget_test.dart` (missing Provider), and `seller_edit_product_screen_test.dart` (2 tests). These fail identically with the changes reverted.
