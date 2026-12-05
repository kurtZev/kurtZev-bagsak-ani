# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

- **Buyers**: households, small resellers and food businesses in the 4th District of Iloilo who want to buy fresh produce straight from nearby farms. Many use low- to mid-range Android phones, often outdoors or in bright sunlight, some with low tech familiarity.
- **Sellers**: individual farmers and agri-businesses selling their harvest. Same device and environment constraints as buyers, plus they work with their hands busy or dirty in the field and market. They list products, answer chats, accept and fulfil orders, and manage a subscription plan.

One account can switch between Buyer mode and Seller mode.

## Product Purpose

BagsakAni ("bagsak ani" — harvest drop) is a local marketplace where farmers sell their harvest directly to nearby buyers. Success means a buyer can find fresh produce near them, trust its freshness and price, and order it in a few taps; and a farmer can list a harvest, get it seen, and turn surplus into sales before it spoils.

## Positioning

- **Bagsak Presyo**: sellers drop the price on surplus or near-peak produce and nearby buyers are alerted, nearest first.
- **Freshness scan**: product photos are checked by an AI freshness assessment before listing.
- **Hyper-local**: limited to the 4th District of Iloilo; stores are shown on a map with distance, and buyers meet or receive deliveries locally.
- **Verified sellers**: identity verification (ID check, mobile code, admin review) separate from the buyer-facing verified badge.

## Operating Context

- Buyer flow: home/browse (categories, Bagsak Presyo deals, nearby stores map) → product detail → cart → checkout (address, delivery/meet-up, payment method) → order confirmation → order tracking → review.
- Seller flow: dashboard → add/edit product (photos, freshness scan, units, Bagsak Presyo) → incoming orders → order detail/fulfilment → store profile and map → seller tools → subscription (Free / Pro / Premium, paid by GCash with admin-verified receipts) → identity verification.
- Shared: login/register (Firebase Auth with email-link verification), password reset, chat with seller (WebSocket), notifications (FCM), profile, settings, dark mode, help center, policies.
- Banner ads are shown via Google Mobile Ads.

## Capabilities and Constraints

- Flutter app, Android-first. Material 3. Provider for state.
- Data source of truth: the Django REST API (`bagsakani_backend`) on a Supabase Postgres database, plus a chat WebSocket. No direct Supabase client in the app.
- No fake, mock, or placeholder data in the app. If a design needs data that does not exist, it is raised as a product decision, not invented.
- UI-layer changes only unless approved: API calls, providers, routes and business logic stay intact.
- No new packages without approval.
- Units of sale vary by product (kg, sako, tali, crate, tray, piece); currency is Philippine peso (₱).

## Brand Commitments

- Name: BagsakAni. Logo at `assets/images/logo.png`. Typeface in use: Poppins (bundled).
- Feel: fresh, trustworthy, grounded, local. Not a generic startup-green template; no AI-default looks (purple gradients, glass cards everywhere, emoji-as-icons, identical card grids).
- Voice: plain English with existing Filipino/Taglish product terms kept (Bagsak Presyo, tali, sako). No Hiligaynon added without confirmed wording.

## Evidence on Hand

- Real listings, stores, orders, reviews and subscription plans come only from the backend.
- Bundled images in `assets/images/` (logo, sample produce photos) must not be used as stand-ins for real listings.
- No testimonials, sales figures or user counts exist; none may be invented.

## Product Principles

1. Readable and tappable outdoors on a budget phone comes before decoration.
2. Price, unit and freshness are the trust signals; show them exactly and consistently.
3. Plain words over clever ones; a farmer who rarely uses apps must understand every screen.
4. Every network-backed screen says what is happening: loading, empty, failed, offline.
5. Buyer and Seller modes are one product with one visual system.

## Accessibility & Inclusion

- Minimum 48dp touch targets; text must survive large system font settings (app already applies a 1.1× text boost, capped at 1.6×).
- Strong contrast for bright outdoor light, in both light and dark themes.
- Light motion suitable for low-end devices; honor the system "remove animations" setting.
