# BagsakAni Redesign Plan (draft, 2026-12-09)

Farm, fish and livestock produce, from the people who grow it to the people who need it.
Start: Western Visayas (Iloilo first). Later: the whole Philippines.

This plan answers each question that was asked, then gives the build order.
Nothing here has been built yet.

---

## 0. What exists today (from reading the code)

- Flutter app (Android first) + Django backend on Supabase Postgres. Firebase Auth. FCM push. Google ads.
- One account, two modes (Buyer / Seller).
- "Matching" today only goes one way: when a farmer posts, nearby buyers who seem interested get a
  push (`products/services/recommendation_engine.py`, "nearest first, then who wants it").
  **Buyers cannot say what they need.** There is no demand side, so there is nothing to match against.
- AI freshness scan with Gemini on product photos (`freshness_status`, `freshness_score`).
- Seller subscriptions Free / Pro / Premium paid by GCash; buyer plans too.
- Pre-order fields already exist (`is_preorder`, `expected_harvest_date`, `preorder_quantity`).
- Limited to Iloilo 4th District (`config/district4_boundaries.py`).

---

## 1. Three sectors: agriculture, fisheries, livestock

One app, one catalogue, three sectors. Each sector needs different "trust facts".

| Sector | Examples | What the buyer needs to see | Rules to respect |
|---|---|---|---|
| Crops | rice, palay, vegetables, fruit, root crops, mango (Guimaras) | harvest date, grade/size, unit (kg, sako, kaing, tali) | none special |
| Fish & seafood | bangus, tilapia, galunggong, shrimp, crabs, shells, dried fish | **catch time** (hours, not days), live/fresh/chilled/dried, iced or not | BFAR rules; fish delivery must use an iced box |
| Livestock & poultry | live pigs, goats, cattle, native chicken, eggs | live weight, age, vaccination, health/vet papers | **Meat must pass an NMIS-accredited slaughterhouse.** Live animals need a vet / shipping permit to move between towns. ASF checkpoints for pigs. The app sells **live animals and eggs** directly; meat only from accredited sellers |

**Standard catalogue, not free text.** Every listing and every need picks from one fixed list
(e.g. "Tomato", "Bangus", "Native chicken (live)"), with a picture for each. This is the single
most important change: matching, DA prices and search all depend on both sides using the same name.
Farmers who cannot read pick the picture.

---

## 2. Matching (the core of the redesign)

### 2.1 The idea
Two lists meet in the middle:

- **Supply**: what is for sale now + what will be harvested / caught soon (harvest calendar).
- **Needs**: what buyers say they want ("Kinahanglan ko" / "What I need"), optional, set ahead.

The matcher runs every time either list changes, and also every few minutes as a sweep.

### 2.2 One account, Buyer and Seller
Keep one account, but **drop the mode switch**. The home screen has two big picture buttons:
**Magbaligya (Sell)** and **Magbakal (Buy)**. Each person's sell side and buy side are separate
records, and the matcher never matches a person with their own listing.
A carinderia owner who also raises chickens just uses both buttons. No hidden "mode" to get lost in.

### 2.3 Buyer types
At sign-up the buyer picks one picture: **Household, Carinderia / eatery, Restaurant, Hotel / resort,
Sari-sari / reseller, School / feeding program, Institution, Processor**.
The type sets sensible defaults:

| Type | Typical need | Delivery | Payment |
|---|---|---|---|
| Household | small, mixed, often weekly | pickup or cheap delivery | cash / GCash |
| Carinderia | daily, early morning (before 6 am), rice + vegetables + fish | delivery the night before or dawn | cash, sometimes credit |
| Hotel / resort | fixed weekly list, consistent quality, large | scheduled delivery | invoice, 15-30 day terms (later phase) |
| Reseller | bulk, price-sensitive | pickup, truck | cash on pickup |
| School / feeding | fixed menu, fixed budget, by week | scheduled | institutional (later phase) |

The app can offer a **ready-made list** per type ("Carinderia starter list") the buyer just edits,
so nobody has to build a list from scratch.

### 2.4 A "need"
- What (from the catalogue), how much, unit
- How often: once / every day / every week (+ which day)
- By when (date and time window)
- Optional: highest price, grade, "allow a similar product" (e.g. any leafy greens), delivery or pickup

### 2.5 How the matcher decides (simple, explainable, no black box)

1. **Hard filters**: same product (or an allowed substitute); ready by the buyer's date;
   within delivery reach (farmer's own vehicle range or an open-rider area); not the buyer's own
   listing; seller verified; within the buyer's price limit.
2. **Score** each candidate farmer (weights editable in Admin):
   - distance (nearer = fresher + cheaper delivery)
   - can fill the whole quantity (fewer farmers per order = simpler)
   - reliability (orders delivered on time, few cancellations)
   - freshness facts (harvest/catch date)
   - price vs the DA reference price
   - **fair share**: small farmers who have not sold today get a boost, so the biggest seller does not take everything
3. **Fill**: give the order to the best farmer; if one farmer cannot fill it, split across the
   next best (at most 3 farmers, all inside one delivery run so the rider picks up from all).
4. **Farmer confirms** with one tap (or voice "Oo"). No answer in a set time → offer goes to the next farmer.

Every match shows the buyer *why*: "3.2 km away · harvested yesterday · 98% on time".

### 2.6 Partial or no match
| Result | What the buyer sees | What happens next |
|---|---|---|
| Full | "Found all 50 kg" | confirm, pay, delivery booked |
| Partial | "Found 30 of 50 kg from 2 farmers" | buyer chooses: **take 30 now**, **take 30 and keep looking for 20**, **wait**, or **allow a substitute** |
| None | "No one has it yet. We will keep looking until Friday." | the need stays open; a match notifies the buyer; at the deadline it closes, nothing is charged |

**No match is still useful**: open needs become a **demand signal to farmers**:
"12 buyers near you want 300 kg tomatoes this week" / "Hotels in Boracay want 200 kg of tilapia monthly".
That tells farmers what to plant and catch, which is the real long-term value for them.

### 2.7 Recommendations by location and bulk
- **Where to buy** (buyer): nearest farmers that can fill the need, grouped into one delivery run.
- **Where to sell** (farmer): "Your 10 sako of eggplant: 4 open needs within 15 km", and
  for large volumes, show resellers, hotels and processors first.
- **Bulk**: needs above a set size go to cooperatives and farmer groups first, because they can
  pool from many members (see section 8 on assisted selling).

---

## 3. Freshness without relying on AI

AI photo scoring is not reliable and cannot judge fish, eggs or live animals. Replace it with
**facts that are hard to fake**, and keep AI only as a quiet helper:

1. **Harvest / catch date and time** on every listing, shown big: "Harvested yesterday", "Caught 4 hours ago".
2. **Photo taken in the app camera only** (no gallery upload), stamped with date and place.
   Old photo = listing marked "photo is old".
3. **Listings expire automatically** by product type (leafy greens 2 days, fish 1 day, root crops 14 days, rice 6 months; table in Admin).
4. **Buyer checks on receipt**: "Was it fresh? Yes / No + photo" in one tap.
   This becomes the farmer's freshness rating, the strongest signal over time.
5. **Freshness promise**: if the buyer reports bad produce with a photo within 2 hours of delivery,
   refund or replacement. The farmer's payout waits until that window closes.
6. AI scan stays optional: if it flags a photo, staff take a look. It never blocks a farmer by itself.

---

## 4. Daily DA prices (where to get them)

| Source | What it has | Format | Use |
|---|---|---|---|
| **DA Region 6 Bantay Presyo**: westernvisayas.da.gov.ph/bantay-presyo/Daily-price-index | daily retail prices in Western Visayas markets | web page that loads its table with JavaScript; also posted on the "DA 6 Bantay Presyo" Facebook page | **main source** for our region. Needs a daily job with a headless browser, or ask DA-6 for the data file directly (better) |
| **DA national Daily Price Index**: da.gov.ph/price-monitoring | daily prevailing retail prices (Metro Manila markets) | PDF per day, `wp-content/uploads/YYYY/MM/Daily-Price-Index-<Month>-<D>-<YYYY>.pdf` | fallback and national comparison; parse the PDF daily |
| **PSA OpenSTAT**: openstat.psa.gov.ph | **farmgate** prices by region (monthly), palay/corn weekly | tables you can download | what farmers are actually paid; used for the suggested farm price |

How the app uses them, every day at ~10 am:
- Store each price with date, source and market.
- On the farmer's listing screen: "DA price today in Iloilo markets: ₱80-₱100/kg.
  Suggested farm price: ₱60-₱70." (DA prices are **retail**; the suggested farm price is lower, using the PSA farmgate gap.)
- Show a warning (not a block) when a price is far above the DA price.
- Respect DA **price ceilings / SRPs** and **price freezes** during a declared calamity (Price Act), which *are* hard limits.
- If the day's DA data fails to load, show yesterday's price with its date. Never show a guessed price.

**Do this early**: write to DA-6 (AMAD, Agribusiness and Marketing) and ask for a daily data feed or
a partnership. Scraping a page that changes is fragile; an agreement is not, and it also gives the app credibility.

---

## 5. Commission and money (5% farmer, 10% rider)

Show it **before** the farmer agrees, in pesos, not percent:

> Sale: ₱1,000 · BagsakAni 5%: ₱50 · **You receive ₱950**

Rider screen: "Delivery fee ₱120 · BagsakAni 10%: ₱12 · **You receive ₱108**"
(the copied delivery system already supports a per-app platform %; the Women app uses 5%, BagsakAni will be set to 10%).

- Buyer pays: product price + delivery fee. No hidden buyer fee.
- Cash on delivery is the reality for many. When cash is used, the 5%/10% becomes a balance that is
  taken from the next GCash payout, or settled through the cooperative.
- GCash / Maya / QR Ph for digital payment; money is held until the buyer confirms receipt (or 24 h passes).

### Is a subscription needed? **No, not for farmers.**
- Farmers have small, seasonal, uncertain income. A monthly fee before they have sold anything
  makes them leave. Commission only charges when they earn.
- Remove the farmer Free/Pro/Premium plans and the "AI scans per plan" limits.
- Remove banner ads: they cost data, confuse first-time users, and look untrustworthy.
- Optional later, for **business buyers only**: a "Business" plan for hotels/restaurants
  (invoices with OR, payment terms, standing orders, account manager). They can pay and they get real value.
- Other income later: delivery commission, sponsored listings for input suppliers (seeds, feeds),
  and paid programmes with LGUs / DA (e.g. running a Kadiwa-style online store for a town).

---

## 6. Reservation, explained simply

Two kinds:

**A. Reserve what is for sale now** ("Ireserba")
- Buyer taps Reserve → stock is held for them for a set time (default 2 hours, or until the chosen pickup/delivery time, maximum 24 h).
- Other buyers see less stock immediately.
- Not paid or picked up in time → the hold drops automatically and the stock comes back.
- Repeated no-shows lower the buyer's reliability, and after 3 they must pay to reserve.

**B. Reserve a future harvest or catch** ("Pre-order")
- Farmer posts "About 200 kg tomato, ready Dec 20".
- Buyer reserves 50 kg and pays a **20% deposit** (held by BagsakAni, not given to the farmer yet).
- Near harvest, the farmer confirms the real quantity. If less is harvested, buyers are filled in the
  order they reserved, and the rest get their deposit back automatically.
- Farmer cannot deliver → full refund to the buyer, and the farmer's reliability drops.
- Buyer cancels within 48 h of harvest → the deposit goes to the farmer (the farmer already harvested for them).

Standing needs (every Monday 20 kg rice) are automatic reservations that repeat.

---

## 7. Delivery: copy the SmartPath delivery system, do not touch the Women one

**Copy, don't share.** `~/smartpath-delivery` is now shaped for SmartPath Women and is live for them.
We make a **separate copy** called **BagsakAni Delivery** with:
- its own Supabase project, its own website/rider app/admin, its own GitHub repo
- all Women-specific parts removed (Women integration, Women keys, Women CI secrets, Women domain)
- **its CI deploy turned off until it points at the new project**, so it can never deploy over Women's production by mistake

It already has much of what BagsakAni needs: rider app with offline mode, documents and approval,
admin console, areas, delivery runs that pick up from several places in one trip (matches
multi-farmer orders), "own riders" per group, fuel-based fees, holidays, SOS, ratings and chat.

### Two kinds of delivery
1. **Farmer's own vehicle**: the farmer (or the co-op) registers their vehicle once. Their
   orders go to them first. They still use the rider app to mark picked up / delivered (so the buyer
   can track and the freshness timer works). Section 11 asks whether the 10% applies here.
2. **Open riders**: anyone can apply and is reviewed before taking jobs:
   driver's licence, OR/CR, police/NBI clearance, selfie, vehicle photos.
   Vehicle classes matter more than in a food app:
   motorcycle (small orders) · tricycle / e-trike · multicab / pickup (sako, crates) · **truck** (bulk, live animals).
   Fish jobs require an iced/insulated box; live-animal jobs require a vehicle cleared for it.

BagsakAni (marketplace) asks BagsakAni Delivery for a quote and books it through the delivery
system's partner API, the same way Women does today.

### Two separate super admin platforms
- **BagsakAni Admin**: farmers, buyers, verification, catalogue, DA prices, commissions, matching weights, disputes, refunds, payouts.
- **BagsakAni Delivery Admin**: riders, vehicles, documents, areas, dispatch, rider payouts, SOS.
Separate logins and staff. Delivery staff never see farmer payments, and the other way round.

---

## 8. As simple as possible (for people who rarely read or use apps)

Many farmers and fishers are older, use a cheap Android phone with little data, and some read
with difficulty. Many customers (nanays, carinderia owners) buy by habit at the palengke.
Design for them first:

1. **Pictures before words.** Every product, unit (sako, kaing, tali, tray, banyera, head) and action has a picture. (Real illustrations, not emoji.)
2. **Voice everywhere.** A speaker button reads each screen aloud; a mic button lets them say
   "Lima ka sako sang kamatis" instead of typing. Languages: **Hiligaynon, Kinaray-a, Aklanon/Capiznon, Tagalog, English**. Wording checked by native speakers before release.
3. **Three taps to sell**: take a photo → pick the product picture → number pad for amount and price
   (DA price already filled in as a suggestion) → Post.
4. **One main button per screen**, big (at least 56 dp), high contrast for sunlight.
5. **No typing passwords**: sign in with phone number + a code, or Google; a 4-digit PIN after that.
6. **Assisted selling ("Katuwang")**: a co-op leader, barangay agri technician, or trained young
   helper can sell **on behalf of** farmers who have no phone, with each farmer's money and record kept separate.
   This person matters more than any feature. Pay them a small share of the 5%.
7. **Works with weak signal**: saves actions on the phone and sends them when signal returns; small images; light app.
8. **Texts the farmer's own way**: important alerts can open the phone's own SMS app with a ready message (no paid SMS gateway).
9. **Payment the way they already pay**: cash allowed; GCash shown as a QR to scan.
10. **Trust in person**: verification through the **Municipal Agriculture Office**, **RSBSA** number (farmers),
    **FishR** number (fisherfolk), or co-op membership. These people already know them.

---

## 9. Starting in Western Visayas, then the country

Western Visayas today = **Aklan, Antique, Capiz, Guimaras, Iloilo** (Negros Occidental moved to the Negros Island Region in 2024).

| Phase | Where | Why |
|---|---|---|
| 1. Pilot (3 months) | Iloilo 4th District farmers → **Iloilo City** buyers (carinderias, restaurants, hotels, households) | the app is already built for the 4th District; the city is close and has the buyers |
| 2 | All of Iloilo + **Guimaras** (mango, fruit) | same delivery reach by road/RoRo |
| 3 | **Capiz** (seafood: Roxas City) + **Aklan** (Boracay hotels and resorts = big, steady demand) | strong supply + strong buyers |
| 4 | **Antique**, then other regions one at a time | copy the playbook: local DA office + co-ops + one buyer group first |

Per province, before launch: one **DA / LGU agriculture office** partner, two or three **co-ops**
(they bring many farmers at once), one **buyer group** (a hotel association, a market vendors' group,
a school feeding programme), and riders recruited locally. Open the app in a town only when
both sides are present, because an app with sellers and no buyers (or the reverse) dies quickly.

Partners to approach: DA-6 (AMAD for prices, and the **Kadiwa** programme), BFAR-6, LGU Municipal Agriculturists,
ATI (training), CDA-registered co-ops, hotel/resort associations (Boracay), DepEd/DSWD feeding programmes.

---

## 10. Build order (proposed)

| Step | What | Notes |
|---|---|---|
| 1 | Standard catalogue (3 sectors, pictures, units, shelf life) | everything else depends on it |
| 2 | DA price job + price screen for farmers | start the DA-6 request in parallel |
| 3 | Needs (buyer side) + matcher + partial/none handling + farmer confirm | the heart of the redesign |
| 4 | Reservation (hold + pre-order with deposit) | builds on the existing pre-order fields |
| 5 | Commission shown in pesos; remove farmer subscriptions, AI gate and ads | |
| 6 | BagsakAni Delivery: copy, clean, new project, own-vehicle + open riders, link by partner API | Women system untouched |
| 7 | Simple UI pass: pictures, voice, languages, assisted selling, offline | test with real farmers in a barangay, not just in the office |
| 8 | BagsakAni Admin + Delivery Admin finished; pilot in Iloilo | |

---

## 11. Decisions needed from the owner

1. **Backend**: keep the current Django backend (works, has tests) and add to it, or move to
   Supabase like the delivery system and your other apps? Recommendation: **keep Django for now**, change it step by step.
2. **Farmer's own vehicle**: does the 10% delivery commission apply when the farmer delivers
   with their own vehicle? Recommendation: **no**. The farmer keeps the whole delivery fee, since the 5% already applies to the sale.
3. **Deposit for pre-orders**: 20%, or a different amount?
4. **Who owns this repo** (kurtZev on GitHub) and where the new BagsakAni Delivery repo and Supabase project should live.
