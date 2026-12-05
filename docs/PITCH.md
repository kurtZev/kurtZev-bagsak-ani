# BagsakAni — Innovation Pitch

> **5 minutes presentation + 3 minutes Q&A · 3 presenters**
> Category: **Agriculture** (also touches business and the environment)

---

## 0. Disclosure of existing work (say this at the start or put it on slide 1)

- BagsakAni is an **existing student-developed prototype** built by the BagsakAni Team.
- Flutter Android app + Django REST backend (Supabase Postgres, WebSocket chat, Firebase Auth/FCM, Google Gemini AI).
- All presenters are members of the team and are authorized to present it.
- Third-party services used: Firebase, Supabase, Google Gemini, Google Maps, Google Mobile Ads, GCash (manual receipt check).

---

## 1. Problem statement and target users (≈ 1 min · Presenter 1)

### The problem
Small farmers in the **4th District of Iloilo** harvest perishable produce but:

1. **They sell through middlemen** (*viajeros*/traders) who set the price, so farmers keep a small share of what buyers pay.
2. **Surplus spoils.** When a harvest peaks, there is no fast way to reach nearby buyers, so produce is dumped or sold at a loss ("bagsak presyo").
3. **Buyers can't find or trust local produce.** Households and small food businesses don't know which farm nearby has what, at what price, or how fresh it is.
4. **No trust layer.** Buying from an unknown seller online has no ID check, no freshness proof, no reviews.

> ⚠️ Add 1–2 real figures with sources before presenting (e.g., PSA farmgate vs. retail price gap, DA/FAO food-loss estimates for fruits and vegetables in the Philippines). **Do not invent numbers.** Format: "According to [source, year], …".

### Target users
| User | Who they are | Their pain |
|---|---|---|
| **Sellers** | Individual farmers and small agri-businesses | Low farmgate price, spoilage, no online presence |
| **Buyers** | Households, small resellers, carinderias/food businesses | Can't find fresh, fairly priced produce nearby |

Context: many users have **budget Android phones**, use them **outdoors in sunlight**, and some have **low tech familiarity**.

---

## 2. Proposed solution and key features (≈ 1 min · Presenter 1 → 2)

**BagsakAni** ("harvest drop") is a **hyper-local marketplace app** where farmers sell their harvest **directly** to nearby buyers — no middleman.

### Key features
**For buyers**
- Browse by category, search, and see **nearby stores on a map** with distance.
- **Bagsak Presyo deals** — discounted surplus/peak produce, nearest buyers alerted first.
- Cart → checkout with **delivery or meet-up**, choice of payment method, order tracking.
- **Chat with the seller** in real time; ratings and reviews after the order.

**For farmers/sellers**
- Add products with photos, real units (**kg, sako, tali, crate, tray, piece**), bulk prices, pre-orders, scheduled sales.
- **AI Freshness Scan** — the product photo is checked by AI before listing.
- Seller dashboard, incoming orders, store profile with map pin, sales summary.
- **Seller identity verification** — ID check, mobile OTP, and admin review → verified badge.

**For everyone**
- **Anita AI** — an in-app assistant that answers questions using *real marketplace data only* (prices, stores, your orders) and the BagsakAni help knowledge base.
- One account switches between **Buyer mode and Seller mode**.
- Available in **English, Filipino and Hiligaynon**; dark mode; large touch targets and text for outdoor use.
- Push notifications for orders, chats and deals.

---

## 3. Innovation and differentiation (≈ 1 min · Presenter 2) — *25 pts, the biggest criterion*

| Existing options | Limitation | BagsakAni |
|---|---|---|
| Facebook groups / Marketplace | No freshness proof, no seller verification, posts get buried, no ordering flow | Structured listings, verified sellers, full order flow |
| Shopee / Lazada | National, built for shipped goods, high fees, not for same-day perishables | **Hyper-local** (one district), meet-up or local delivery, units farmers actually use |
| Traditional traders (middlemen) | Farmer has no price control | Farmer **sets their own price** and sells direct |

### What is new
1. **Bagsak Presyo alerts** — turns surplus into a *time-sensitive local deal* sent to the nearest buyers first, instead of letting it spoil.
2. **AI Freshness Scan at listing time** — freshness becomes a visible trust signal, not just a seller's claim.
3. **Grounded AI assistant (Anita AI)** — it is not allowed to invent numbers; every price, product or stock figure comes from the live database, and each answer is labelled with its source.
4. **Two-layer trust** — seller identity verification (ID + OTP + admin review) plus buyer reviews.
5. **Built for the real user** — local units (sako, tali), Hiligaynon language, outdoor-readable design for budget phones.

**One-line pitch:** *"BagsakAni lets an Iloilo farmer turn a surplus harvest into a same-day sale to verified nearby buyers — with AI-checked freshness — instead of selling it cheap to a middleman or letting it rot."*

---

## 4. Demonstration (≈ 1.5 min · Presenter 3, Presenter 2 assists)

Run on a real phone (mirror the screen). Have accounts already logged in. **Record a backup video** in case Wi-Fi fails.

**Seller flow (≈ 45 s)**
1. Open Seller mode → **Add Product** → take/upload a photo of produce.
2. Run the **AI Freshness Scan** → show the result.
3. Set price per unit (e.g., per kg / per tali), turn on **Bagsak Presyo** → publish.

**Buyer flow (≈ 45 s)**
4. Switch to Buyer mode → the deal appears in **Bagsak Presyo** / notification.
5. Open the **nearby stores map** → open the product → show verified badge, freshness, price and unit.
6. Add to cart → checkout (meet-up or delivery) → order placed.
7. Quick look at **chat with seller** and ask **Anita AI**: "Where can I buy tomatoes near me?"

*(Optional if time allows: seller receives the order and marks it accepted.)*

---

## 5. Feasibility, implementation requirements and expected impact (≈ 1 min · Presenter 3)

### Technical feasibility — it already works
- **Working prototype**: Flutter Android app + Django REST API, Supabase Postgres, real-time chat (Django Channels/WebSocket), Firebase Auth and push notifications, Google Gemini for freshness and the assistant.
- Deployed on cloud hosting (Render) — low cost to run at pilot scale.
- Automated tests on the backend; a full **security and privacy audit** was done (Nov 2026).

### Implementation requirements
| Need | Detail |
|---|---|
| People | Small dev team, 1–2 admins for seller verification and payment checks, field partner for farmer onboarding |
| Partners | Municipal Agriculture Offices / DA, farmer cooperatives, barangay officials (for onboarding and trust) |
| Tech | Cloud hosting, database, AI API credits, Play Store publishing, Google Maps |
| Users | Farmers need only an Android phone and mobile data; onboarding sessions with co-ops |

### Rollout plan
1. **Pilot** — 1–2 municipalities in the 4th District with a farmer cooperative.
2. **Measure** — listings, completed orders, price received vs. trader price, unsold produce.
3. **Expand** — the rest of the district, then other Iloilo districts (the service area is a configurable boundary).

### Sustainability (business model)
- **Seller plans**: Free (basic, 5 AI scans/month) · 14-day Pro Trial · **Pro ₱99 / 30 days** · **Premium ₱399 / 90 days** (more listings, AI scans, promotion, analytics, store customization). Paid via GCash, verified by admin.
- **Buyer subscription** option and **banner ads**.
- Marketplace basics (browse, order, chat, bulk pricing, pre-orders) stay **free for everyone**, so no farmer is locked out.

### Expected impact
- **Farmers**: higher income by selling direct and setting their own price; less spoilage through Bagsak Presyo.
- **Buyers**: fresher, fairly priced local produce with clear prices and units.
- **Community & environment**: less food waste, shorter supply chain (less transport), money stays in the local economy.
- **Digital inclusion**: farmers gain an online store in their own language.

> Present impact as *expected/targeted* — there are no pilot numbers yet. Do not claim user counts or sales.

---

## 6. Closing line (10 s · Presenter 1)

> *"BagsakAni — from harvest to household, direct, fresh and fair. Salamat!"*

---

## 7. Timing and speaker split (all 3 members participate)

| Time | Section | Speaker |
|---|---|---|
| 0:00–0:15 | Intro, team, disclosure | Presenter 1 |
| 0:15–1:15 | Problem & target users | Presenter 1 |
| 1:15–2:00 | Solution & key features | Presenter 2 |
| 2:00–2:45 | Innovation & differentiation | Presenter 2 |
| 2:45–4:15 | Live demo | Presenter 3 (Presenter 2 operates phone) |
| 4:15–4:50 | Feasibility, sustainability, impact | Presenter 3 |
| 4:50–5:00 | Closing | Presenter 1 |

Practice with a timer — 5 minutes goes fast. If the demo runs long, cut the Anita AI step.

---

## 8. Q&A preparation (judges may ask about these)

**Technical feasibility**
- *Is it real or a mock-up?* — It is a working app with a live backend; we just demoed it.
- *What if the AI is wrong about freshness?* — The scan is an assistive check shown with a disclaimer, not a guarantee; reviews and seller verification are the other trust layers. If the AI service is down, the app falls back gracefully and the seller can still list.
- *Can it scale?* — Stateless REST API, managed Postgres, Redis-backed chat; the service area is a configurable boundary, so expanding is configuration, not a rewrite.

**Security**
- Firebase Auth with email verification and phone OTP; JWT access tokens are short-lived and revoked after password reset.
- Ownership checks on every order, product and chat; rate limiting on sensitive endpoints.
- IDs and payment receipts are in **private storage**; ID numbers are **encrypted**.
- Uploaded photos have **GPS/EXIF data stripped**, and image size/type is validated.
- The AI assistant treats product descriptions and reviews as data, not instructions (prompt-injection safe), and only sees what the user is allowed to see.
- We ran a security audit against OWASP ASVS / API Top 10 / MASTG and fixed the issues found.

**Privacy (Data Privacy Act of 2012, RA 10173)**
- We collect only what is needed: account info, location for nearby stores, and ID only for sellers who apply.
- Seller phone, full address and ID documents are never shown publicly or to the AI.
- Users can **delete their account** from the app. Policies screen explains data use.
- Honest note: formal DPA compliance (NPC registration, DPO) is part of the rollout plan, not yet done.

**Sustainability**
- Subscriptions + ads cover hosting and AI costs; AI scans are capped per plan to control cost.
- Partnering with LGUs/co-ops lowers onboarding cost.

**Implementation / adoption**
- *Farmers aren't tech-savvy?* — Simple screens, big buttons, Filipino and Hiligaynon, onboarding through co-ops; one account handles buying and selling.
- *Payments?* — Cash on meet-up/delivery or GCash; seller plan payments are checked by an admin against the GCash reference (duplicate references are blocked).
- *Delivery?* — The seller chooses delivery or meet-up; we don't run a logistics fleet, which keeps costs low.
- *Why only the 4th District?* — Focus makes local trust and same-day sales possible; we prove it there first, then expand.

---

## 9. How this maps to the scoring rubric

| Criterion | Pts | Where we earn it |
|---|---|---|
| Innovation and originality | 25 | §3 — Bagsak Presyo alerts, AI freshness scan, grounded AI assistant, hyper-local + local language |
| Relevance and significance of the problem | 20 | §1 — middlemen, spoilage, food waste; add real sourced figures |
| Technical feasibility | 20 | §5 — working prototype, tech stack, security audit, rollout plan |
| Potential impact and usefulness | 15 | §5 — farmer income, less waste, buyer access, digital inclusion |
| Quality of prototype or demonstration | 10 | §4 — live end-to-end demo + backup video |
| Presentation and response to questions | 10 | §7 timing, §8 Q&A prep, all three members speak |

---

## 10. Checklist before the event
- [ ] Add 1–2 sourced statistics to the problem slide
- [ ] Assign real names to Presenter 1 / 2 / 3
- [ ] Demo accounts (seller + buyer) logged in; sample product photo ready
- [ ] Backend awake (Render may sleep — open the app 5 minutes before)
- [ ] Backup screen-recording of the full demo
- [ ] Phone charged, screen mirroring tested, mobile hotspot as backup
- [ ] Rehearse to under 5:00 at least 3 times
