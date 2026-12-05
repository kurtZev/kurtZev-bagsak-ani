# BagsakAni — Full Pitch Preparation Guide

> For a 5–10 minute capstone pitch plus panel Q&A.
> Builds on `docs/PITCH.md` (the shorter 5-minute, 3-presenter version). Use this one when you have more time or want deeper preparation.
> Every feature claim below was checked against the codebase on 27 Nov 2026. Items marked **⚠ YOU PROVIDE** are facts only your team can supply — do not fill them with guesses.

---

## Part 0 — Understand your own project first

### The core idea in one breath
Farmers can grow food. Buyers want food. **The problem is that they can't find each other quickly, at the right time, with enough trust to transact.** BagsakAni is a *matching* tool, not a farming tool.

### The matching problem, broken into four parts
Use these four words in your pitch and in your answers. They are the backbone of everything.

| Gap | What it looks like for the farmer | What it looks like for the buyer | What BagsakAni does |
|---|---|---|---|
| **Discovery** | "Who nearby needs 3 sako of eggplant today?" | "Which farm near me has eggplant, and how much?" | Listings by category, search, nearby-store map with distance |
| **Timing** | Harvest peaks, produce is perishable, no time to hunt for buyers | Needs supply on a specific day | Bagsak Presyo deals, pre-orders, new-harvest alerts, push notifications |
| **Trust** | Will this buyer actually show up and pay? | Is this seller real? Is the produce fresh? | Seller ID verification, AI freshness scan, ratings and reviews, order history |
| **Coordination** | Endless back-and-forth on Messenger about price, quantity, place | Same | Structured order (quantity, unit, price), in-app chat tied to the order, meet-up / pickup / delivery choice, order status tracking |

**Why this framing is strong:** a panel can easily say "farmers already sell, so what's new?" The answer is: *the selling isn't new — the matching is broken.* Middlemen exist precisely because they solve matching (they know who has supply and who has demand). BagsakAni tries to make that matching available to the farmer directly.

### What is real vs. what is not — know this cold

**✅ Implemented (in the code, working in the app, backed by ~1,500 automated backend tests)**
- One account, switch between Buyer and Seller mode
- Product listings with real farm units (kg, sako, tali, crate, tray, piece), categories, search, home feed
- Cart → checkout → order, with statuses: Pre-order, To Pay, To Ship, To Receive, Completed, Cancelled
- Receiving method chosen separately from payment: **Meet-up, Store Pickup, or Delivery**
- Payment method recorded on the order: Cash on Delivery, GCash, Maya, Bank Transfer *(the app records the choice; it does **not** process the money — buyer pays seller directly)*
- Real-time buyer–seller chat (WebSocket) and push notifications (Firebase)
- Nearby stores on a map with distance; service area locked to the **4th District of Iloilo** (Passi City, Anilao, Banate, Barotac Nuevo, Dingle, Dueñas, Dumangas, San Enrique) using boundary data on the server
- Seller identity verification (ID check, mobile OTP, admin review) → verified badge
- AI freshness scan of product photos (Google Gemini), with a usage allowance per plan
- Seller plans: Free, 14-day Pro Trial, Pro ₱99/30 days, Premium ₱399/90 days — paid by GCash, receipt checked and approved by an admin
- Bagsak Presyo (discounted surplus) deals, bulk pricing, pre-orders, scheduled sales (Pro+)
- Ratings and reviews; follow a store
- Anita AI assistant — answers using live marketplace data and a help knowledge base
- English, Filipino and Hiligaynon language files; dark mode; large text and touch targets
- Banner ads (Google Mobile Ads)
- Backend hosted on Render; a security audit was done and fixes applied (Nov 2026)

**🧪 Built, but not yet validated with real users** — say "built and working in testing", never "proven"
- Whether farmers in the district will actually adopt it (no pilot yet)
- Accuracy of the AI freshness scan on real local produce (it is an *assistive* check, not a guarantee)
- Bagsak Presyo alerts and chat under real-world load
- Hiligaynon wording — **⚠ YOU PROVIDE:** has a native speaker reviewed it? If not, say "Hiligaynon translation in progress."
- Hosting cost and performance at pilot scale

**🔭 Future plans (not built — always say "planned" or "next")**
- Integrated online payment / escrow through a payment gateway (today payment is between buyer and seller)
- AI scan add-on packs (₱19 / ₱49 / ₱129) — designed in the code but switched **off**; nothing sells them yet
- Pilot with a farmer cooperative or Municipal Agriculture Office
- Expansion to other Iloilo districts (the service area is configurable, so this is mostly setup, not a rewrite)
- iOS version, delivery partner integration, price trend insights for farmers

> Rule for the whole pitch: **"It does X" only for the ✅ list. "It is designed to / we will test / we plan to" for everything else.**

---

## Part 1 — The pitch narrative

### The story arc (memorize the shape, not the words)
1. **A person** — a farmer in Dingle with a peak harvest and no buyer lined up.
2. **The gap** — buyers exist 10 km away, but neither side knows about the other in time. The middleman fills the gap and sets the price.
3. **The cost** — the farmer earns less, produce spoils, buyers pay more and can't verify freshness.
4. **The shift** — the problem isn't production. It's matching.
5. **The solution** — BagsakAni makes discovery, timing, trust and coordination happen in one local app.
6. **Proof it's real** — live demo of a working prototype.
7. **Why it lasts** — free core marketplace, paid seller tools, start small in one district.
8. **The ask** — what you need next (pilot partners, feedback, support).

### Why existing methods are inefficient
- **Middlemen / viajeros:** they solve matching, but they control price. The farmer has little bargaining power.
- **Facebook groups and Marketplace:** free and popular, but posts get buried within hours, there's no structured ordering, no freshness proof, no seller verification, and every deal is a long chat thread.
- **Shopee / Lazada:** built for shipped, non-perishable goods across the country. Not designed for same-day vegetables sold by the *tali* or *sako* to someone in the next barangay.
- **Word of mouth / market stalls:** works, but only reaches people you already know, and only when you're physically there.

### What makes BagsakAni different (the honest version)
It's not "the first online agri-marketplace." Others exist. Your difference is the **combination**:
1. **Hyper-local by design** — one district, distance-aware, meet-up and pickup are first-class options.
2. **Built for how farmers actually sell** — local units, bulk prices, pre-orders for upcoming harvests, surplus deals.
3. **Trust signals built in** — verified sellers, AI freshness check, reviews.
4. **Built for the real user** — budget Android phones, outdoor readability, three languages.

### Why the 4th District of Iloilo
- It's an agricultural area your team knows and can physically reach for onboarding.
- Small enough to make meet-ups and local delivery realistic.
- A small area means a marketplace can reach "enough sellers and buyers" faster — a marketplace with 30 active sellers in one district is more useful than 300 sellers spread across the country.
- **⚠ YOU PROVIDE:** one or two sourced facts about agriculture in the district (main crops, number of farmers, share of land in farming). Sources: PSA, DA Region VI, provincial agriculture office, LGU websites. Format: *"According to [source, year], …"*

### Expected impact (always phrased as *expected*)
- **Farmers:** a direct channel to buyers, control over their own price, a way to move surplus before it spoils.
- **Buyers:** easier to find fresh local produce, clear prices and units, more trust in the seller.
- **Community:** money stays local, shorter supply chain, less food waste, farmers gain digital skills.

---

## Part 2 — The slides (target: 8 minutes + demo inside)

Design rules for every slide: **one idea per slide, max ~20 words of text, one big visual.** Use the app's real screenshots, not stock photos of tech. Use the BagsakAni logo and Poppins font for consistency.

---

### Slide 1 — "From Harvest to Household"
- **Key message:** We're BagsakAni, and we fix how farmers and buyers find each other.
- **Content:** Logo · "BagsakAni" · tagline · team names and roles · "Capstone Project, [school], 2026" **⚠ YOU PROVIDE names/school**
- **Visual:** Logo on a clean background, a phone mockup showing the home screen.
- **Script:**
  > "Good [morning], panel. We're [team name]. Imagine a farmer in Dingle. This week her eggplants are at their peak. She has more than she can sell at the market, and if she doesn't sell in three days, they spoil. Ten kilometers away, a carinderia owner needs eggplant tomorrow — and has no idea she exists. That gap, between someone who has food and someone who needs it, is what BagsakAni is built to close."
- **Transition:** "So let's look at why that gap exists."

---

### Slide 2 — "It's Not a Farming Problem. It's a Matching Problem."
- **Key message:** Farmers and buyers both exist — they just can't find each other in time, with trust.
- **Content:** Four icons: **Discovery · Timing · Trust · Coordination** — one short line each.
- **Visual:** Two circles (Farmers / Buyers) with a broken bridge between them; a middleman standing in the gap.
- **Script:**
  > "When we talked about agriculture, our first thought was production. But farmers already grow. Buyers already buy. What's broken is the matching. A farmer doesn't know who needs her harvest today. A buyer doesn't know which farm nearby has it, or whether it's fresh. So a middleman steps in — and because he controls the connection, he controls the price. [⚠ Add one sourced fact here, e.g. farmgate vs. retail price gap.] Facebook helps a little, but posts get buried in hours and every sale is a long chat thread."
- **Transition:** "So who exactly are we building for?"

---

### Slide 3 — "Two Sides, One Market"
- **Key message:** We serve small farmers and local buyers in one district first.
- **Content:**
  - **Sellers:** small farmers, agri-businesses — need buyers on time, fair price
  - **Buyers:** households, carinderias, food vendors, resellers — need fresh, nearby, reliable supply
  - **Starting area:** 4th District of Iloilo — 8 LGUs (map)
- **Visual:** Map of the 4th District with the 8 LGUs labeled.
- **Script:**
  > "We serve two groups. Sellers: small farmers and agri-businesses who need buyers on time and at a fair price. Buyers: households, carinderias, food vendors and resellers who need fresh supply nearby. We deliberately start in one area — the 4th District of Iloilo, Passi City and seven municipalities. A marketplace only works when there are enough people on both sides, and a small area gets us there faster. [⚠ Optional sourced fact about farming in the district.]"
- **Transition:** "Here's how BagsakAni connects them."

---

### Slide 4 — "BagsakAni: Find, Trust, Order, Meet"
- **Key message:** One app handles all four parts of the matching problem.
- **Content:** Four columns mapping problem → feature:
  - Discovery → nearby map, search, categories
  - Timing → Bagsak Presyo deals, pre-orders, alerts
  - Trust → verified sellers, AI freshness check, reviews
  - Coordination → orders, chat, meet-up / pickup / delivery
- **Visual:** Four phone screenshots in a row, one per column.
- **Script:**
  > "BagsakAni is a local marketplace app where farmers sell directly to nearby buyers. Every feature answers one part of the matching problem. To be discovered, sellers appear on a map with distance. To beat the clock, a farmer with surplus can post a Bagsak Presyo deal, or take pre-orders before harvest. For trust, sellers go through ID verification, product photos get an AI freshness check, and buyers leave reviews. And for coordination, orders, chat and meet-up planning all happen in one place instead of a long Messenger thread."
- **Transition:** "Let me show you — this is the working app."

---

### Slide 5 — "Live Demo"
- **Key message:** It's real and it works.
- **Content:** Just the title and the five steps as small labels. The phone screen is the content.
- **Visual:** Mirrored phone screen.
- **Script:** See **Part 4 — Demo script**.
- **Transition:** "So that's the app. Now, what makes it different from what people already use?"

---

### Slide 6 — "Why Not Just Use Facebook?"
- **Key message:** Others connect people in general; BagsakAni is built for local, perishable, trusted farm trade.
- **Content:** Comparison table:

| | Facebook / Marketplace | Shopee / Lazada | Middleman | **BagsakAni** |
|---|---|---|---|---|
| Local & distance-aware | Partly | No | Yes | **Yes** |
| Farm units (sako, tali) | No | No | Yes | **Yes** |
| Structured orders | No | Yes | No | **Yes** |
| Seller verification | No | Partly | — | **Yes** |
| Freshness signal | No | No | No | **AI check** |
| Farmer sets price | Yes | Yes | No | **Yes** |

- **Visual:** The table, with the BagsakAni column highlighted.
- **Script:**
  > "The question we hear most is: why not Facebook? Facebook is great for reaching people, but it wasn't designed for farm trade. Posts get buried, there's no order flow, no way to verify a seller, no freshness signal. Shopee and Lazada are built for shipping non-perishable goods across the country. The middleman is local and fast — but he sets the price. BagsakAni combines what works: local and fast like the middleman, structured like Shopee, but the farmer keeps control of the price. We're not claiming we're the only agri app. We're saying this combination, built for one district's farmers, is what's missing."
- **Transition:** "Of course, it has to sustain itself. Here's how."

---

### Slide 7 — "Free to Sell. Pay to Grow."
- **Key message:** The core marketplace is free; sellers pay only for tools that help them sell more.
- **Content:**
  - **Free:** 10 products, 5 AI scans/month, all marketplace basics
  - **Pro Trial:** 14 days free for every new seller
  - **Pro — ₱99 / 30 days:** 50 products, 30 AI scans, promotions, scheduled sales, analytics
  - **Premium — ₱399 / 90 days:** more products, 150 AI scans per term, multiple store locations, sales reports
  - Plus: banner ads, optional buyer subscription
- **Visual:** Three plan cards (the app's own subscription screen screenshot works well).
- **Script:**
  > "Our rule is simple: no farmer is locked out. Browsing, ordering, chatting, bulk pricing and pre-orders are free for everyone. Every new seller gets a 14-day Pro trial. After that, sellers who want to grow can pay ₱99 for 30 days for Pro — more listings, more AI scans, promotions and analytics — or ₱399 for 90 days for Premium. Payment is through GCash, verified by an admin. We also have banner ads. These prices are our starting assumption — we will test them with real farmers in the pilot and adjust."
- **Transition:** "Now, a quick look at what's under the hood."

> ⚠ Don't put revenue projections on this slide unless you've done the math with clearly labeled assumptions. If asked, use the formula in Part 3.

---

### Slide 8 — "Built to Work, Built to Grow"
- **Key message:** It's a real, deployed system using reliable, standard tools.
- **Content:**
  - **App:** Flutter (Android)
  - **Server:** Django REST API, hosted on Render
  - **Database:** Supabase (PostgreSQL)
  - **Real-time:** WebSocket chat, Firebase push notifications and sign-in
  - **AI:** Google Gemini for freshness checks and the assistant
  - **Security:** audit done; private storage for IDs and receipts; encrypted ID numbers
- **Visual:** Simple 3-box diagram: Phone (Flutter) → Server (Django) → Database (Supabase), with Firebase and Gemini on the side.
- **Script:**
  > "In simple terms: the app on the phone is built with Flutter. It talks to our server, built with Django, which holds all the business rules — who can see what, plan limits, order status. The data lives in Supabase, a managed PostgreSQL database. Chat is real-time, notifications come through Firebase, and Google's Gemini AI powers the freshness check. We also ran a security audit and fixed what we found — for example, ID documents and payment receipts are stored privately, and ID numbers are encrypted."
- **Transition:** "So where does this go next?"

---

### Slide 9 — "Pilot, Measure, Expand"
- **Key message:** We have a working product; the next step is proving it with real users.
- **Content:**
  - **Now:** working prototype, deployed, tested
  - **Next:** pilot with 1 cooperative / 1–2 LGUs
  - **Measure:** active sellers, completed orders, repeat buyers, farmer price vs. trader price, unsold produce
  - **Then:** rest of the district → other Iloilo districts
  - **Later:** online payments, delivery partners, price insights
- **Visual:** A 3-step horizontal timeline.
- **Script:**
  > "Here's where we honestly are. The app is built and working. What we haven't done yet is prove it with real farmers — and that's our next step. We want to pilot with one farmer cooperative or Municipal Agriculture Office. We'll measure what matters: how many orders get completed, whether buyers come back, and most importantly, whether farmers earn more than they would selling to a trader. If it works, we expand across the district, and because our service area is a configurable boundary, adding new districts is setup work, not a rebuild."
- **Transition:** "Let me close with why this matters."

---

### Slide 10 — "Let's Close the Gap"
- **Key message:** The food is there. The buyers are there. BagsakAni connects them.
- **Content:** Tagline · the ask · contact/QR **⚠ YOU PROVIDE what you're asking for**
- **Visual:** Back to the farmer image or logo; one line of text.
- **Script:** See **Part 6 — Closing statement**.

### Timing plan (adjust to your slot)
| Slide | 5-min version | 8–10-min version |
|---|---|---|
| 1 Opening | 0:30 | 0:45 |
| 2 Problem | 0:45 | 1:00 |
| 3 Users | 0:20 | 0:45 |
| 4 Solution | 0:35 | 0:45 |
| 5 Demo | 1:30 | 2:30 |
| 6 Difference | 0:30 | 1:00 |
| 7 Business | 0:25 | 1:00 |
| 8 Tech | 0:15 | 0:45 |
| 9 Next steps | 0:15 | 0:45 |
| 10 Close | 0:15 | 0:30 |

For 5 minutes: merge slides 3+4 and 8+9.

---

## Part 3 — The business case

### Customers and what they need
| Customer | Core need | Value BagsakAni gives |
|---|---|---|
| Small farmer | Sell harvest on time at a fair price | Direct reach to nearby buyers, own pricing, surplus deals, pre-orders |
| Agri-business / larger grower | Steady buyers, professional presence | Store profile, analytics, promotions, multiple locations (Premium) |
| Household buyer | Fresh, affordable, nearby produce | Map, clear price per unit, freshness and trust signals |
| Carinderia / food vendor / reseller | Reliable supply, bulk quantities | Bulk pricing, pre-orders, chat with the farmer, repeat orders |

**Who pays?** Sellers who want growth tools. Buyers and basic sellers use it free. That matters: you need lots of buyers for sellers to find value, so you don't charge the side you most need to attract.

### Revenue model (implemented)
- Seller subscriptions: Pro ₱99/30 days, Premium ₱399/90 days
- Banner ads
- Optional buyer subscription

**How to explain revenue without inventing numbers** — show the *formula*, not a forecast:
> Monthly subscription revenue ≈ (Pro sellers × ₱99) + (Premium sellers × ₱133, i.e. ₱399 ÷ 3)
>
> Monthly cost ≈ hosting + database + AI API usage + admin time
>
> Break-even = the number of paying sellers where revenue ≥ cost.

**⚠ YOU PROVIDE:** your actual monthly hosting / database / AI costs. With those, you can say: "We break even at about N paying sellers." That one number is far more convincing than a made-up market size.

### Advantages of starting in the 4th District
- Small enough to reach critical mass (enough sellers and buyers to be useful)
- Meet-up and local delivery are realistic distances
- Your team can do face-to-face onboarding
- Local trust networks (barangay, co-ops, LGU agriculture offices) can vouch for the app
- Lessons learned are cheap to fix before expanding

### Challenges — say them before the panel does
1. **Chicken-and-egg:** buyers won't come without sellers, sellers won't list without buyers.
2. **Low tech familiarity** among some farmers.
3. **Habit:** people are used to Facebook, Messenger and middlemen.
4. **Trust:** fear of scams, no-shows, or unpaid orders.
5. **Payment is off-platform** today, so the app can't guarantee payment.
6. **AI cost and accuracy:** each freshness scan costs money and isn't perfect.
7. **Willingness to pay** for subscriptions is untested.

### Practical strategy for the first users
- **Start with sellers, in clusters.** Onboard 10–20 farmers from one co-op or barangay first, so buyers see a full shelf.
- **Do the setup for them.** Team members sit with farmers and create their first listings together (photos, prices, units).
- **Bring buyers who already buy in bulk.** Visit carinderias, eateries and resellers in Passi City or Dumangas; they have repeat demand.
- **Partner for credibility.** Municipal Agriculture Offices, DA, barangay officials and co-ops lend trust.
- **Keep the free tier generous.** The 14-day Pro Trial and free marketplace remove the cost barrier.
- **Use Bagsak Presyo as the hook.** "Surplus sold this week" is an easy, concrete benefit to explain to a farmer.
- **Collect feedback weekly** in the pilot and fix fast.

### How it expands
- **Inside the district** — municipality by municipality.
- **Other Iloilo districts** — the service area is a boundary setting on the server.
- **Other provinces** — same model with a local partner co-op.
- **New revenue later** — AI scan add-on packs (already designed, switched off), integrated payments, delivery partnerships, data insights for LGUs (aggregated, never personal data).

---

## Part 4 — Live demo script (2½ minutes)

### Setup before you go on stage
- Two phones (or one phone + emulator): **Phone A logged in as buyer, Phone B logged in as seller.** Don't use mode switching mid-demo unless you must — two devices is faster and clearer.
- A real-looking product already listed by the seller account (real photo, price, unit, freshness result). Use real test data your team created — not stock images.
- Screen mirroring tested on the venue's projector.
- **Wake the server 10–15 minutes before.** If your Render backend is on a free plan, it sleeps after inactivity and the first request can take close to a minute. Open the app and load the home feed just before you present.
- Do Not Disturb on, brightness up, battery charged, notifications from other apps off.

### The script
| Step | Time | Do | Say |
|---|---|---|---|
| **1. Discover** | 0:30 | Buyer phone: open home → tap a category or search "eggplant" → open the nearby stores map | "I'm a carinderia owner in Passi City. I need eggplant. I search — and I see which sellers have it and how far away they are." |
| **2. Check** | 0:30 | Open the product → point at price, unit, freshness result, verified badge, reviews → tap the seller's store | "Before I buy, I can see the exact price per kilo, the AI freshness check, that this seller is verified, and what other buyers said." |
| **3. Order** | 0:30 | Add to cart → checkout → choose **Meet-up** and **Cash on Delivery** → place order | "I add 3 kilos, choose to meet up with the seller, pay cash on meet-up, and place the order. Done in a few taps." |
| **4. Seller receives** | 0:30 | Seller phone: show the notification → open the order → accept / move to To Ship | "On the farmer's phone, the order arrives right away. She sees exactly what was ordered and accepts it." |
| **5. Coordinate** | 0:30 | Open chat from the order → send "Pwede ta magkita sa plaza alas 8?" → show it arrive on the buyer phone | "And instead of a long Messenger thread, they coordinate the meet-up right here, tied to the order." |

**If you have time left:** show the seller's Add Product screen with the AI freshness scan, or ask Anita AI "Where can I buy tomatoes near me?" Cut these first if you're running long.

**Keeping it under 3 minutes:**
- Rehearse with a timer at least 5 times.
- Never type long text — pre-fill search history or tap categories.
- One presenter talks, another operates the phone.
- If a screen loads slowly, keep talking about what it's doing — don't stand in silence.

### Backup plan if internet or the app fails
1. **Recorded demo video** (screen recording of the exact same 5 steps, ~2 minutes). Keep it **on the laptop offline**, not on Google Drive.
2. **Screenshot slides** of each step, in order, as hidden slides after Slide 5.
3. **What to say:**
   > "Looks like the connection isn't cooperating — that happens in the field too, which is exactly why we designed every screen to show loading and offline states. Let me show you the same flow from a recording we made this morning."
   Then play the video and narrate exactly as you would live. Stay calm; panels judge how you handle problems.
4. Offer to do a live demo after the session if they want.

---

## Part 5 — Panel questions and answers

Answer style: **direct answer first, one reason, one example. Under 30 seconds.** If you don't know: "We haven't measured that yet; here's how we would."

**The problem**

1. **What exactly is the problem you're solving?**
   Matching. Farmers and buyers both exist in the district, but they can't find each other at the right time with enough trust. That's why middlemen control the price. We make discovery, timing, trust and coordination easier.

2. **How do you know this problem is real? Did you talk to farmers?**
   **⚠ YOU PROVIDE.** If you interviewed anyone, say how many and one thing they said. If not, be honest: "Our evidence so far is [sources/observation]. Validating it with farmers directly is the first goal of our pilot."

3. **Isn't the real problem low production or bad roads, not matching?**
   Those are real problems, and an app can't fix roads. But even when farmers produce enough, they still lose value when they can't find buyers in time. That's the part software can actually help with.

**Competition**

4. **Why would anyone use BagsakAni instead of Facebook Marketplace?**
   Facebook is good for reach but bad for transactions: posts get buried, there's no order tracking, no seller verification, no freshness signal. We keep the local reach and add structure and trust. And we'll likely coexist — sellers can share their BagsakAni store link on Facebook.

5. **There are already agri-marketplace apps. How are you different?**
   Most are national or aimed at shipping. We're hyper-local — one district, distance-aware, meet-up and pickup built in, local units like sako and tali, three local languages. We're not claiming to be first; we're claiming to fit this district better.

6. **What stops a bigger company from copying you?**
   Nothing stops copying features. Our advantage is local presence — the relationships with farmers and co-ops in the district, and starting where big platforms don't focus.

**Business**

7. **How do you make money?**
   Seller subscriptions — Pro at ₱99 for 30 days and Premium at ₱399 for 90 days — plus banner ads. The core marketplace stays free so nobody is locked out.

8. **Will small farmers actually pay ₱99?**
   We don't know yet — that's an assumption we'll test in the pilot. That's why the basic plan is free and every seller gets a 14-day Pro trial: they only pay once they've seen value. The prices can be adjusted.

9. **Why not take a commission on each sale instead?**
   Payment happens directly between buyer and seller right now, so we can't reliably collect a commission. A flat subscription is simpler and predictable for the farmer. Commission could come later if we integrate online payments.

10. **When do you break even?**
    **⚠ YOU PROVIDE** your monthly costs. Then: "Our running cost is about ₱X a month, so we break even at around N Pro subscribers." If you don't have this: "We've identified our cost items — hosting, database, AI usage — and calculating break-even is part of our pilot plan."

**Adoption**

11. **How will you get farmers to use it, especially older ones?**
    Face-to-face onboarding through co-ops and the agriculture office. We set up their first listings with them. The app uses simple words, big buttons, local units, and Filipino and Hiligaynon. And a family member can help manage the store.

12. **How do you solve the chicken-and-egg problem?**
    Start with sellers in one cluster so buyers see a full shelf, then bring in buyers who already buy in bulk — carinderias and resellers — who have repeat demand.

**Trust and quality**

13. **How do you stop fake sellers or scams?**
    Sellers go through ID verification, a mobile code, and admin review before getting a verified badge. Buyers leave ratings and reviews. Meet-up and cash on delivery mean the buyer sees the goods before paying.

14. **What if the AI says produce is fresh but it isn't?**
    The freshness scan is an assistive check, not a guarantee, and the app says so. It's one signal next to reviews and seller verification. We haven't measured its accuracy on local produce yet — that's something we'll test in the pilot.

15. **Can't a seller upload a photo of different, fresher produce?**
    Yes, a photo can't prove it's the exact produce. That's why we don't rely on the AI alone — reviews and verified identity make cheating costly, and the buyer sees the goods at meet-up before paying.

16. **What happens if a buyer doesn't show up or doesn't pay?**
    Today, the app records the order, the chat and the history, and reviews build reputation over time. We don't yet have penalties or escrow — online payment and no-show handling are on our roadmap.

**Security and privacy**

17. **How do you protect users' personal data?**
    Sign-in is through Firebase with email verification and phone OTP. Every order, product and chat checks that you own it before showing it. ID documents and payment receipts are in private storage, ID numbers are encrypted, and photo location data is removed on upload. We ran a security audit and fixed the issues. We follow the Data Privacy Act of 2012 by collecting only what's needed.

18. **Do you handle people's money?**
    No. For orders, the buyer pays the seller directly — the app only records the chosen method. For subscriptions, sellers pay by GCash and an admin verifies the receipt. Integrated online payments are a future step and would go through a licensed payment provider.

**Technical**

19. **What happens if the server or the internet goes down?**
    The app shows clear loading, empty, failed and offline states instead of freezing, and it shows the last loaded home feed while it reconnects. If the AI service fails, the seller can still list. On the server side, we use managed hosting and a managed database with backups. **⚠ Confirm your backup setup in Supabase before saying "backups."**

20. **Can it handle many users?**
    For the pilot, yes. The server doesn't keep user state between requests, so we can add more server capacity, and the database is managed PostgreSQL. We haven't load-tested at large scale yet — we'll do that before expanding beyond the district.

21. **Why Flutter, Django and Supabase?**
    Flutter lets us build a smooth Android app now and iOS later from one codebase. Django is mature, secure by default, and great for business rules and an admin panel — which we use for seller verification and payment approval. Supabase gives us a managed PostgreSQL database, so we don't run our own database server.

22. **Why Android only?**
    Most of our target users use budget Android phones. Flutter means an iOS version is possible later without rewriting the app.

**Feasibility and sustainability**

23. **What makes this feasible for a student team?**
    It's already built and deployed — we just showed it working. It uses managed services, so running costs are small at pilot scale. What we need next isn't more code, it's real users and a partner.

24. **What happens to the project after you graduate?**
    **⚠ YOU PROVIDE** your honest plan — e.g. hand-over to a co-op or LGU, continuing as a team, or seeking incubation. Panels respect a clear, honest answer more than a big promise.

25. **What's the biggest risk to this project?**
    Adoption. The tech works; the risk is whether enough farmers and buyers change their habits. That's why our next step is a small, measured pilot rather than a big launch.

---

## Part 6 — Delivery

### 30-second opening statement
> "Good morning. A farmer in Dingle has a peak harvest of eggplant this week. If she doesn't sell it in three days, it spoils. Ten kilometers away, a carinderia owner needs eggplant tomorrow — and has no idea she exists. So a middleman connects them, and takes most of the value. The food is there. The buyers are there. What's missing is the connection. We're [team], and this is BagsakAni — a local marketplace that helps farmers in the 4th District of Iloilo find the right buyers, at the right time, with trust."

### One-sentence description
> **"BagsakAni helps farmers in Iloilo's 4th District find the right buyers at the right time — by making local produce easy to discover, trust, order and pick up."**

Shorter version for the slide: **"Connecting harvest to household — direct, fresh, and fair."**

### Closing statement
> "Farmers don't need help growing food. They need help reaching the people who want it. BagsakAni is built and working today. What we need now is the chance to prove it with real farmers — [⚠ your ask: a pilot partner / feedback / support for a cooperative pilot]. Let's close the gap between harvest and household. Thank you — salamat."

### Phrases to avoid
| Avoid | Why | Say instead |
|---|---|---|
| "Revolutionary," "game-changer," "disrupt" | Sounds like hype | "A practical way to…" |
| "There's no competition" | Panels know there is | "Others exist; we're built for this district" |
| "Farmers will definitely use it" | Untested | "We expect / we'll validate in the pilot" |
| "The AI guarantees freshness" | False | "The AI gives an assistive freshness check" |
| "It's 100% secure" | Nothing is | "We ran a security audit and fixed what we found" |
| "Secure payments" | You don't process payments | "Payment is directly between buyer and seller" |
| "Thousands of users" / any market-size number without a source | Invented | A sourced figure, or nothing |
| "Basically, it's like Shopee for farmers" | Undersells the matching story | "It solves the matching problem between farmers and buyers" |
| "Sorry, it's just a capstone…" | Undercuts you | "It's a working prototype ready for a pilot" |
| "Um, I'm not sure, I think…" | Weak | "We haven't measured that yet. Here's how we would." |
| Heavy jargon (JWT, REST, WebSocket) unprompted | Loses non-technical panelists | Plain words; save terms for technical questions |

### Tips for presenting confidently
- **Know the story, not the script.** Memorize the arc (Part 1) and your opening and closing word for word. Everything else, speak naturally.
- **Talk to the panel, not the slides.** Glance at the slide, then turn back.
- **Own the honesty.** Saying "we haven't tested that yet" calmly sounds more credible than over-claiming.
- **Pause after key lines** — especially "It's a matching problem."
- **During the demo, narrate the user, not the buttons.** "The buyer sees…" not "Now I click the third button."
- **Split roles clearly.** One person per section, one operator for the phone, one person assigned to watch the time.
- **For Q&A, decide in advance** who answers business, tech, and user questions. Don't all jump in.
- **Repeat or rephrase hard questions** before answering — it buys you thinking time.
- **Practice in front of someone who doesn't know the project.** If they can't explain BagsakAni back to you in one sentence, simplify.

### Pre-pitch checklist

**Content — ⚠ things only you can supply**
- [ ] 1–2 sourced statistics on the problem (price gap, food loss, farming in the district)
- [ ] Results of any farmer/buyer interviews or surveys (or an honest "not yet")
- [ ] Team names, roles, school, adviser
- [ ] Monthly running costs (hosting, database, AI API) for the break-even answer
- [ ] Your "ask" for the closing slide
- [ ] Confirmation that Hiligaynon text was reviewed by a native speaker (or say "in progress")
- [ ] Confirmation of database backups in Supabase
- [ ] Whether ads use real or test ad units (don't claim ad revenue if they're test units)
- [ ] Post-graduation plan for the project

**Slides**
- [ ] 10 slides, each with one idea and a real app screenshot
- [ ] Hidden backup slides with demo screenshots after Slide 5
- [ ] Exported to PDF as well, saved offline on the laptop and a USB drive

**Demo**
- [ ] Buyer and seller test accounts logged in on two devices
- [ ] A complete product listing ready (photo, price, unit, freshness result, reviews)
- [ ] Backend woken up 10–15 minutes before
- [ ] Screen mirroring tested on the venue projector
- [ ] Backup demo video saved offline
- [ ] Phones charged, Do Not Disturb on, brightness up
- [ ] Mobile hotspot as backup internet

**Delivery**
- [ ] Full run-through with a timer at least 3 times; demo alone 5 times
- [ ] Q&A practice: someone reads you random questions from Part 5
- [ ] Each member knows the "✅ / 🧪 / 🔭" lists in Part 0
- [ ] Opening and closing memorized
