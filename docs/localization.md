# BagsakAni languages: English, Filipino, Hiligaynon

The whole app can be shown in **English** (default), **Filipino (Tagalog)** or
**Hiligaynon (Ilonggo)**. People choose it in **Settings → Language → App
language**. The choice applies at once on every screen, in buyer and seller
mode, without signing anyone out or touching the cart. It is saved on the phone
and loaded before the first frame.

## How it is built

| Piece | File |
|---|---|
| gen-l10n config | `l10n.yaml` (`flutter: generate: true` in `pubspec.yaml`) |
| Translations (source of truth) | `lib/l10n/app_en.arb` (template), `app_fil.arb`, `app_hil.arb` |
| Generated, typed accessors | `lib/generated/app_localizations*.dart` (do not edit) |
| Language state + persistence | `lib/localization/locale_provider.dart` (`LocaleController`), `locale_storage.dart` (SharedPreferences key `app_language`) |
| Global accessor, delegates | `lib/localization/l10n.dart` |
| Backend `error_code` → message | `lib/localization/error_codes.dart` (used by `ApiException.message`) |
| Language picker | `lib/screens/profile/language_screen.dart` |
| String inventory (all keys, 3 languages) | `docs/localization_inventory.csv` |

* Code reads text through the generated, strongly typed getters:
  `l10n.save`, `l10n.order(order.orderNumber)`, `l10n.cart(count)`.
  `l10n` is a global (`localeController.strings`) so services, models and
  validators can produce text too, not only widgets.
* A language change rebuilds every element (the same mechanism the theme
  switch uses in `MyApp`), so open routes update immediately.
* Hiligaynon has no Flutter framework translations, so Material/Cupertino
  widgets (date picker, text-selection menu, back tooltips) borrow the Filipino
  set. Any missing app key falls back to English.
* Placeholders and plurals use ICU syntax in the ARB files, never string
  concatenation, e.g. `"{count, plural, =1{1 item} other{{count} items}}"`.
* Dates use translated month names (`lib/utils/dates.dart`). Peso formatting
  and all prices/calculations are unchanged.

## Backend

* Refusals already carry a stable `error_code`; the app maps known codes to
  the chosen language (`error_codes.dart`, `SubscriptionErrors`,
  `FreshnessErrors`) and only shows the server's English text for unknown codes.
* `NotificationPreference.language` (`en`/`fil`/`hil`, default `en`, migration
  `0008`) is exposed on the existing `/api/notifications/preferences/` endpoint.
  The app sends it after sign-in and whenever the language changes.
* `notifications/i18n.py` holds order, chat, subscription and review
  notification text in all three languages; `notifications/services.py` uses
  it. Users who never chose a language (older app versions) get exactly the
  same English text as before.

## BagsakAni AI (Anita AI) in three languages

* The app sends the chosen language as `Accept-Language: en | fil | hil` on every
  API request (`ApiService`). No endpoint changed; requests without it (older
  app versions) stay English.
* `ai_services/language.py`: `AppLanguageMiddleware` keeps the language for the
  request; `reply_language_instruction()` adds a `REPLY_LANGUAGE` line to
  every AI prompt:
  * the assistant planner (clarifying questions) and reply composer
    (`assistant/router.py`),
  * help-documentation answers (`knowledge_base/answering.py`),
  * the AI Freshness Scanner's written assessment and indicators
    (`ai_services/freshness_service.py`; status, score and product name are
    unchanged).
  In English mode the model still answers in Filipino or Hiligaynon if the user
  writes in that language.
* Fixed AI wording the model never writes (refusals, "not in the
  documentation", "couldn't summarize", errors such as "The assistant is busy")
  is translated in `ai_services/messages.py` and applied with `localize()`.
* Safety checks are language-independent: number grounding, permissions and
  data tools behave exactly as before. Product names, shop names, peso amounts
  and dates are kept as given.
* LLM response caching keys include the prompt, so answers in different
  languages are cached separately.
* Tests: `assistant/tests_language.py` (backend) and the "AI requests tell the
  backend the app language" test in `test/localization_test.dart`.

## Adding or changing text

1. Add the key to `lib/l10n/app_en.arb` (with an `@key` placeholder block if it
   has placeholders), then the same key to `app_fil.arb` and `app_hil.arb`.
2. Run `flutter gen-l10n` (it also runs on `flutter pub get`, `run`, `build`).
3. Use it as `l10n.yourKey`. `test/localization_test.dart` fails if the three
   files do not have the same keys; `build/untranslated_messages.json` lists
   anything untranslated.

## Deliberately not translated

* User-generated content: product names/descriptions, reviews, chat messages,
  shop names, addresses (shown as written).
* Brand and plan names: BagsakAni, Anita AI, Bagsak Presyo, Pro, Premium,
  Free/Pro Trial plan names, GCash.
* Place names (Iloilo towns, barangays) and the town filter values.
* Values sent to the backend: order/payment/subscription status codes, day
  codes (`MON`…), seller types, produce types and verification document types
  (the menus show translated labels; the stored value stays English).
* Official document names in seller registration (DTI, SEC, RSBSA…).
* Developer-only text: debug logs, `scanLog`, the policies → knowledge-base
  Markdown export (`policiesAsMarkdown`, kept English to match the backend KB).
* Other server text without an `error_code` (outside the AI) comes from the
  server in English. Two developer-only AI validation messages (bad `before` /
  `conversation_id` parameters, never sent by the app) stay English.
* Notifications created outside `notifications/services.py` (Bagsak Presyo /
  new-harvest alerts in `products/services/alerts.py`, recommendation,
  follower, seller-verification and buyer-subscription notifications) are still
  English; they can use `notification_text()` the same way.

## Translation notes

Filipino uses everyday Tagalog with common Taglish marketplace words (order,
cart, checkout, seller plan). Hiligaynon uses conversational Ilonggo
(*manugbakal* buyer, *manugbaligya* seller, *mangunguma* farmer, *presko*
fresh, *Palihog… tilawi liwat* please… try again). The translations were
written for this app and have **not yet been reviewed by native speakers**;
a review of `docs/localization_inventory.csv`, especially the legal text in
the Policies screen, is recommended before release.
