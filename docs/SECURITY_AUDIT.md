# BagsakAni Security, Privacy and Data Protection Audit

**Date:** 2026-11-25  **Scope:** Flutter app (`lib/`, `android/`, `ios/`), Django backend (`bagsakani_backend/`), Channels/Daphne chat, storage, payments, deployment config.
**Method:** Manual code review plus the automated test suites, against OWASP ASVS 4, the OWASP API Security Top 10 (2023) and OWASP MASTG. No live system, production database, Supabase project, Firebase project or Render service was accessed. Every test used synthetic accounts and in-memory data.

> This report does not certify that BagsakAni is secure or that it complies with the Data Privacy Act of 2012 (RA 10173). It records what the code does today, what was fixed, and what still has to be checked by hand in the hosted services.

---

## 1. Summary

The codebase already had more security controls than most projects its size. Earlier work added object-level ownership checks, private storage for IDs and receipts, encrypted ID fields, token revocation after a password reset, wide rate limiting, Firebase `check_revoked`, Keystore/Keychain token storage, and a suite of data-isolation tests. Those controls were checked and are listed in §6.

This audit found **9 confirmed issues fixed in code**, **3 confirmed issues that need the owner to act** (they involve secrets, signing keys or bucket layout, which the audit did not change), and a set of items in the hosted services that cannot be checked from the code.

| ID | Severity | Status | Title |
|----|----------|--------|-------|
| SA-01 | **High** | Fixed | Public images kept EXIF GPS coordinates and device data |
| SA-09 | **High** | Owner action | Live secrets and personal data stored in the working copy |
| SA-10 | **High** | Owner action | Android release builds signed with the debug key |
| SA-02 | Medium | Fixed | No pixel-dimension limit on images (decompression bomb) |
| SA-03 | Medium | Fixed | Access tokens lived 24 h and cannot be revoked one at a time |
| SA-04 | Medium | Fixed | GCash reference reuse not checked for buyer plans |
| SA-05 | Medium | Fixed | Chat messages had no length limit; typing events had no throttle |
| SA-06 | Medium | Fixed | WebSocket stayed authenticated after its token expired |
| SA-07 | Medium | Fixed | Production settings failed open (`DEBUG` default, HSTS 0) |
| SA-11 | Medium | Fixed (run the move command after deploy) | Chat images were stored in the public bucket |
| SA-12 | Medium | Recommended | WebSocket access token sent in the query string |
| SA-08 | Low | Fixed | Stored image bytes could disagree with the extension and Content-Type |
| SA-13 | Low | Recommended | No server-side logout or refresh-token revocation |
| SA-14 | Low | Recommended | `CORS_ALLOW_ALL_ORIGINS` defaults to True |
| SA-15 | Low | Recommended | Token storage falls back to SharedPreferences |
| SA-16 | Low | Recommended | Database TLS uses `sslmode=require`, not `verify-full` |
| SA-17 | Info | Note | Firebase client API keys are in the app (expected) |

---

## 2. Confirmed vulnerabilities fixed

### SA-01: Public images kept EXIF GPS and device metadata (High)
- **Component:** `config/upload_validation.py`, `products/serializers.py`, `reviews/serializers.py`
- **Description:** Uploads were checked for type, size and integrity, then saved byte for byte. Phone photos carry EXIF, including the GPS position where the photo was taken, the device model and timestamps. Product, profile, shop, banner, review and chat images are served from the **public** `media` bucket, so anyone holding an image URL could read the uploader's location (often a home or farm). Separately, product galleries (`new_images`) and review photos threw away the validator's return value, so any cleaning done in the validator would never have reached storage.
- **Impact:** Exposes the exact locations of buyers and sellers (personal information under RA 10173) and identifies their devices.
- **Reproduce:** As a test user, upload a JPEG with GPS EXIF as a profile picture, download it from its URL, and run `exiftool`: the GPS tags are present.
- **Fix:** `validate_image_upload` now re-encodes every image by default (`strip_image_metadata`). It applies the EXIF orientation to the pixels, keeps only the colour profile, and writes no EXIF, XMP or text chunks. Gallery and review validators now return the cleaned copies. Private flows that send the original to ID Analyzer (ID photos, selfies) and the admin QR code pass `strip_metadata=False`. The freshness scan token is bound to the SHA-256 of the photo as the app sent it, so the cleaned file carries `source_sha256` and `apply_scan_token(..., fingerprint=)` checks against that value. Scan-then-publish keeps working.
- **Verification:** `config.tests_security_audit.ImageMetadataStrippingTests` and `ProfileImageUploadStripsGpsTests` pass. The full suite shows no regressions (§8).
- **Note:** Images uploaded **before** this fix still have their metadata. Run a one-off job that re-saves existing objects in the `media` bucket (`products/`, `profiles/`, `shops/`, `shop_banners/`, `reviews/`, `chat_images/`) through `strip_image_metadata`. Test it on a copy of the bucket first.

### SA-02: No image dimension limit (Medium)
- **Component:** `config/upload_validation.py`
- **Description:** A few-KB PNG can declare a 50-megapixel canvas. `verify()` never decodes the pixels, but re-encoding (or Gemini pre-processing) would decode them and exhaust the worker's memory.
- **Fix:** Images larger than `UPLOAD_MAX_IMAGE_PIXELS` (default 40 MP) are refused before decoding.
- **Verification:** `test_oversized_canvas_is_refused` passes.

### SA-03: 24-hour access tokens (Medium)
- **Component:** `config/settings.py` (`SIMPLE_JWT`)
- **Description:** A leaked access token (from a device backup, a proxy log or a shared screen) worked for 24 hours. Individual access tokens cannot be revoked.
- **Fix:** `ACCESS_TOKEN_LIFETIME` now defaults to 60 minutes (`JWT_ACCESS_TOKEN_MINUTES`). The app already renews tokens before they expire (`ApiService.getValidAccessToken`) and retries once on a 401, so users see no change.
- **Verification:** `test_access_tokens_are_short_lived` passes. The Flutter suite passes.

### SA-04: GCash reference reuse for buyer plans (Medium)
- **Component:** `subscriptions/buyer_services.py`
- **Description:** Seller plan requests refuse a GCash reference that is already pending or approved anywhere (`services._reference_in_use`). Buyer plan requests did not check. One real payment could be submitted from several buyer accounts, or one seller payment could be reused for a buyer plan. An admin's manual review was the only safeguard.
- **Reproduce:** Two test buyers each submit Buyer Premium with reference `1234567890123`. Both requests were accepted as PENDING.
- **Fix:** Buyer submissions now run the same check, comparing both the reference as typed and its normalised form (spaces and dashes removed). A reuse is refused with `409 REFERENCE_ALREADY_USED`.
- **Verification:** `BuyerReferenceReuseTests` passes.

### SA-05: Unbounded chat messages; unthrottled typing frames (Medium)
- **Component:** `chat/models.py`, `chat/serializers.py`, `chat/consumers.py`
- **Description:** `Message.content` is an unbounded `TextField`. REST and WebSocket both accepted messages of any length, which were stored and pushed to the other participant. Typing frames were broadcast with no rate limit.
- **Fix:** `MAX_MESSAGE_CHARS = 2000` is enforced on both paths. Typing frames are capped at 60 per minute per user (`chat_typing`); extra frames are dropped silently. The consumer also ignores frames that are not JSON objects.
- **Verification:** `test_rest_refuses_oversized_message` and `test_websocket_refuses_oversized_message` pass.

### SA-06: WebSocket outlived its token (Medium)
- **Component:** `chat/middleware.py`, `chat/consumers.py`
- **Description:** The token was checked only at connect. A socket stayed open and able to send for as long as the connection lived, even after the token expired or the account's sessions were revoked.
- **Fix:** The middleware stores the token's `exp` in the scope. The consumer closes with code 4401 on the first frame received after expiry. The app's existing 4401 handler renews the session and reconnects.
- **Residual risk:** An idle socket that sends nothing still receives broadcasts until it reconnects. Closing it proactively would need a server-side timer, which is a possible follow-up.
- **Verification:** `test_socket_closes_once_its_token_expires` passes. The existing `chat.tests_ws_auth` tests pass.

### SA-07: Production settings failed open (Medium)
- **Component:** `config/settings.py`
- **Description:** `DEBUG` defaults to True, so a Render service missing the variable would serve debug pages showing settings, SQL and stack traces. `SECURE_HSTS_SECONDS` defaulted to 0. `ALLOWED_HOSTS` defaults to `*`.
- **Fix:** The app refuses to boot when `RENDER=true` (set by Render on every service) and DEBUG is on. With DEBUG off, the defaults are now: HSTS 1 year, `SECURE_REFERRER_POLICY=same-origin`, HttpOnly session cookie, and an optional `SECURE_SSL_REDIRECT` (exempting `/healthz`). A warning is printed when `ALLOWED_HOSTS` is `*` in production.
- **Verification:** `test_debug_is_refused_on_render` passes.

### SA-11: Chat images in the public bucket (Medium)
- **Component:** `chat/models.py`, `config/storage_backends.py`, `config/settings.py`
- **Description:** Chat attachments were saved to the public `media` bucket. Their random UUID names meant nobody could guess them, but anyone who got hold of a URL (a forwarded link, a log, a screenshot of a share sheet) could open the photo forever without signing in. Chat photos can show receipts, addresses or faces.
- **Fix:** `Message.image` now uses `get_chat_storage`, a private Supabase storage that only hands out signed URLs. URLs last `SUPABASE_CHAT_URL_EXPIRE_SECONDS` (default 3600). That is long enough for an open chat screen, and every message-list fetch signs them again. Signed URLs are only serialized for conversation participants: the REST views and WebSocket already refuse anyone else. Photos go to the existing private bucket under `chat_images/` by default, so no new bucket is needed. Set `SUPABASE_CHAT_BUCKET` to use a dedicated one. Migration `chat.0004` changes only Django's model state; it runs no SQL.
- **Existing photos:** `python manage.py move_chat_images_private` reports counts (dry run). `--apply` copies each public object into private storage, and `--apply --delete-public` then removes the public copies. Photos already copied are skipped, so it is safe to re-run. **Run `--apply` right after deploying.** Until then, older chat photos show as broken images, because their messages now point at private storage. Once you have checked a few in the app, run `--delete-public` so the old public URLs stop working.
- **Not changed:** when an account is deleted, its chat messages stay for the other participant (shown as "Deleted user"), and so do their photos. That matches the current deletion policy.
- **Verification:** `ChatImagePrivateStorageTests` checks the field's storage and that URLs are signed with the configured expiry. `MoveChatImagesCommandTests` checks the dry run, the copy and the public delete. The existing chat and WebSocket tests pass.

### SA-08: Bytes and extension could disagree (Low)
- The storage layer sets Content-Type from the extension. A JPEG named `.png` passed validation and was served as `image/png`. Re-encoding now writes the format the extension names.

---

## 3. Confirmed issues that need owner action

### SA-09: Secrets and personal data in the working copy (High)
This folder is not a Git repository, so `.gitignore` gives it no protection. If it is zipped, synced, shared or used as a demo source, the following go with it:

- `bagsakani_backend/.env` and `.env.render.local`: database password, Supabase S3 keys, Gemini key, possibly an SMTP app password
- `bagsakani_backend/firebase-credentials.json`: a Firebase Admin SDK private key
- `db.sqlite3`, `sqlite_data_backup*.json`, `bagsakani_sqlite_dump.json`, `data.json`: user records
- `media/seller_verifications/`: one seller verification document; `media/chat_images/`: chat images

**Action:** Move the credential files out of the project folder. Keep production secrets only in Render's environment variables or secret files. Delete or encrypt the local dumps and media. If this folder was ever shared, rotate the Supabase S3 keys, the DB password, the Gemini key and the Firebase service-account key. No files were moved or deleted by this audit.

### SA-10: Release build signed with the debug key (High)
`android/app/build.gradle.kts` signs `release` with `signingConfigs.getByName("debug")`. Create an upload keystore, reference it from a git-ignored `key.properties`, and enroll in Play App Signing. Keep the keystore out of the project folder.

### SA-12: WebSocket token in the query string (Medium)
`ChatWebSocketService` connects to `wss://…/ws/chat/<id>/?token=<jwt>`. Query strings can appear in edge-proxy and APM logs. The backend already accepts `Authorization: Bearer`. **Recommendation:** on Android and iOS, connect with `IOWebSocketChannel.connect(uri, headers: {'Authorization': 'Bearer …'})` behind a conditional import, keeping `?token=` only for the web build. SA-03 limits the exposure to 60 minutes.

---

## 4. Other recommendations
- **SA-13:** Logout only clears tokens on the device. Add `rest_framework_simplejwt.token_blacklist`, blacklist the refresh token on logout, and turn on `ROTATE_REFRESH_TOKENS` with `BLACKLIST_AFTER_ROTATION` (the app must save the rotated refresh token). This needs a migration.
- **SA-14:** Set `CORS_ALLOW_ALL_ORIGINS=False` in Render, with an explicit `CORS_ALLOWED_ORIGINS` if a web build exists. Credentials are already off, so the risk is low.
- **SA-15:** `ApiService._storeToken` falls back to SharedPreferences if secure storage throws. Consider failing closed (no saved session) on Android and iOS.
- **SA-16:** Use `DB_SSLMODE=verify-full` with Supabase's CA certificate to defend against TLS interception.
- **SA-17:** The keys in `firebase_options.dart` and `google-services.json` are public client identifiers, not secrets. Restrict them in Google Cloud Console (by package name and SHA-1) and consider Firebase App Check.

---

## 5. Items to check by hand (cannot be confirmed from code)
| Area | What to check |
|------|---------------|
| Supabase RLS | The app uses no Supabase client, so all data goes through Django. Still, enable RLS with **no** anon/authenticated policies on every `public` table, so a leaked anon key reads nothing through PostgREST. |
| Storage policies | `seller-verifications` is private with no anon SELECT policy. `media` is public-read but not listable by anon. Check both buckets' allowed MIME types and size limits. |
| Encryption at rest | Supabase encrypts Postgres and Storage at rest (AES-256, provider-managed). Confirm this for your plan and region, and check backup retention (PITR). |
| DB role | Django connects as the `postgres` superuser via the pooler. Consider a dedicated role without superuser or `BYPASSRLS`. |
| Render | `DEBUG=False`, a real `SECRET_KEY`, explicit `ALLOWED_HOSTS` and `CSRF_TRUSTED_ORIGINS`, `REDIS_URL` for shared rate limits, and secrets set as env vars only. |
| Firebase | API key restrictions, email-enumeration protection on, the Admin SDK key in a Render secret file, and key rotation every year. |
| Brevo / Gemini / ID Analyzer | Keys only in Render. Gemini usage caps set in Google Cloud. |

---

## 6. Existing controls verified (kept unchanged)
- **Object-level access:** orders, addresses, cart, conversations and seller profiles are filtered by `request.user`, with cross-user tests in `config/tests_data_isolation.py` and `config/tests_security.py`. WebSocket connections are refused (4403) for non-participants.
- **Roles:** ADMIN cannot be chosen at sign-up. `role` is read-only on the profile endpoint. Selling requires an approved `SellerProfile`. Admin endpoints use `IsAdminRole` or `IsAdminUser`.
- **Payments:** receipts and verification documents live in the private bucket and are served through 300-second signed URLs. Price, status and review fields are server-set. Approval is admin-only and records `reviewed_by`. One pending request per user is enforced by a DB constraint. Seller-side reference reuse is checked.
- **Auth:** PBKDF2 hashing (Django default) and strong password validators. Firebase tokens are verified with `check_revoked=True`. Sessions are revoked after a password reset (`sessions_revoked_at`). Email codes are single-use with an attempt limit. Login, register, reset and verification endpoints are throttled per IP and per account. Account deletion removes files and Firebase records.
- **Uploads:** an extension allow-list, a real Pillow decode, PDF magic-byte checks, per-field size caps and `DATA_UPLOAD_MAX_NUMBER_FILES=25`. SVG and HTML are never accepted.
- **Injection:** ORM only. The one raw `cursor.execute` is a constant `SET TRANSACTION READ ONLY`. No `eval`, `subprocess` or `pickle`. Admin HTML uses `format_html`.
- **Secrets:** a `SECRET_KEY` fallback is refused in production. The Gemini and ID Analyzer keys are server-only. ID name, birth date and mobile number are encrypted at rest.
- **Mobile:** tokens stored in Keystore/Keychain, `allowBackup=false`, HTTPS-only base URL, no `badCertificateCallback`, tokens never logged, and location requested only when the user acts, with clear purpose strings.

---

## 7. Environment variables and deployment changes
| Variable | Default | Notes |
|----------|---------|-------|
| `JWT_ACCESS_TOKEN_MINUTES` | `60` | New. Access-token lifetime. |
| `SECURE_HSTS_SECONDS` | `31536000` (when DEBUG is off) | Default changed from 0. |
| `SECURE_SSL_REDIRECT` | `False` | New, opt-in. Render already redirects. |
| `UPLOAD_MAX_IMAGE_PIXELS` (Django setting) | 40,000,000 | New, optional. |
| `SUPABASE_CHAT_BUCKET` | the `SUPABASE_VERIFICATION_BUCKET` value | New, optional. Private bucket for chat photos. |
| `SUPABASE_CHAT_URL_EXPIRE_SECONDS` | `3600` | New. Lifetime of a signed chat-photo URL. |
| `DEBUG` | `True` | Must be `False` on Render; the app now refuses to boot otherwise. |
| `ALLOWED_HOSTS` | `*` | Set to the Render hostname. |
| `CORS_ALLOW_ALL_ORIGINS` | `True` | Recommend `False`. |

Migration `chat.0004` changes model state only and runs no SQL. Redeploy (`build.sh` runs `migrate`), then run `python manage.py move_chat_images_private --apply` in the Render shell. Confirm `/healthz` responds, the app signs in, and an old and a new chat photo both load. Then run `move_chat_images_private --apply --delete-public`.

---

## 8. Test results
| Suite | Result |
|-------|--------|
| New `config.tests_security_audit` (18 tests) | **All pass** |
| Django full suite, before changes | 1535 run, **3 failures** (pre-existing, listed below) |
| Django full suite, after changes (including SA-11) | 1553 run, **3 failures** (the same 3; no new failures) |
| `manage.py check --deploy` (DEBUG off, throwaway key) | 8 warnings: HSTS subdomains/preload and SSL redirect (expected on Render), no `REDIS_URL`, ID Analyzer keys and `IDENTITY_FIELD_ENCRYPTION_KEY` not set locally |
| Flutter `flutter test` (after `flutter pub get`; `pubspec.lock` unchanged) | 843 pass, **3 failures**: `seller_edit_product_screen_test` (2 tests) and the `widget_test` boot smoke test. No Dart code was changed in this audit, so these failures are not caused by it. |

Pre-existing failures, not caused by and not changed by this audit:
1. `cart.tests.test_seller_role_access_restricted` expects a 403, but sellers can use the cart (every account is also a buyer). This is a product decision.
2. `sellers.tests.test_duplicate_application_blocked` expects a 400, but re-applying updates the single pending application. There is one row per user (OneToOne), so this is not a security issue.
3. `notifications.tests.test_device_token_creation_and_multicast_mock` is a mock/FCM test-setup issue.

Not executed: tests against live Supabase, Firebase, Render, Brevo or Gemini (out of scope by design), dynamic scanning, and dependency CVE scanning (`pip-audit` and `flutter pub outdated` are recommended in CI).

---

## 9. Privacy and data retention checklist (RA 10173)
- [x] Location is requested only when the user acts, with purpose strings. No background location.
- [x] GPS is stripped from newly uploaded public images (SA-01). **[ ]** Re-process existing images.
- [x] Seller IDs and receipts are private. ID images are deleted after `SELLER_VERIFICATION_TEMP_IMAGE_HOURS`.
- [x] AI conversations are purged after `AI_CONVERSATION_RETENTION_DAYS` (30). Run `purge_ai_conversations` on a schedule.
- [x] Account deletion is available in the app.
- [ ] Define retention periods for orders, chat messages, receipts and logs, and publish them in the privacy policy.
- [ ] Check that the privacy policy names every processor: Supabase, Firebase/Google, Render, Brevo, Gemini, ID Analyzer, AdMob.
- [ ] Document the process for access and correction requests, and appoint a Data Protection Officer if NPC registration thresholds apply.
- [ ] Exclude personal data from crash and analytics reporting. AdMob is present: review its consent and ATT requirements.
- [x] Chat images are in private storage (SA-11). **[ ]** Run `move_chat_images_private --apply`, then `--delete-public`.

## 10. Production security checklist
- [ ] SA-09: move and rotate secrets; delete local dumps and media.
- [ ] SA-10: release keystore and Play App Signing.
- [ ] Render: `DEBUG=False`, explicit `ALLOWED_HOSTS` and `CSRF_TRUSTED_ORIGINS`, `CORS_ALLOW_ALL_ORIGINS=False`, `REDIS_URL`.
- [ ] Render: set a dedicated `IDENTITY_FIELD_ENCRYPTION_KEY` (Fernet) so rotating `SECRET_KEY` does not make encrypted ID fields unreadable. Back the key up separately from the database.
- [ ] Supabase: RLS on all tables, bucket policies reviewed, PITR on, least-privilege DB role, `verify-full` TLS.
- [ ] Firebase: API key restrictions, App Check, enumeration protection.
- [ ] Scheduled jobs: AI conversation purge, verification temp-image cleanup, buyer subscription expiry.
- [ ] CI: `manage.py check --deploy`, `pip-audit`, the Django and Flutter suites.

## 11. Logging and incident response
**Never log:** passwords, tokens, OTPs, signed URLs, receipt or ID images, or ID numbers. The current loggers follow this rule. Keep Render log access limited to maintainers.

- **Compromised account:** deactivate the user in admin, or reset their password (this sets `sessions_revoked_at` and revokes all JWTs). Revoke their Firebase refresh tokens and review their orders and payments.
- **Leaked credential:** rotate it at the provider first (Supabase keys or DB password, `SECRET_KEY`, which logs out every user, the Firebase key, Brevo, Gemini). Update Render, redeploy, then review the provider's access logs.
- **Exposed private image:** delete or replace the object in Supabase. Signed URLs expire within 5 minutes. For a public-bucket object, rename or delete it to break the URL.
- **Unauthorized DB access:** rotate the DB password, check Supabase audit logs, restore from PITR if data was changed, and assess whether the NPC must be notified (RA 10173 sets a 72-hour notification window for breaches of sensitive personal information).
