# Brag Plan: BagsakAni

## What is this app?
A Flutter marketplace where farmers in Iloilo's 4th District (Barotac Nuevo, Passi City, San Enrique…) sell produce directly to nearby buyers — with an AI Freshness Scan that earns a 24-hour "Fresh & Verified" badge and "Bagsak Presyo" price drops that alert nearby buyers when supply overflows.

## The angle
From the field to the phone in one morning. The video follows one crate of tomatoes: photographed by the farmer, scanned by AI, verified fresh, then "bagsak presyo'd" to nearby buyers — and pinned on the map. The name is the joke and the promise: *bagsak* = drop. Prices drop, freshness doesn't.

## Hook (first 2-3 seconds)
Full-bleed real tomato photo (assets/images/tomatoes.jpg) with a slow push-in. Big white type: "Harvested this morning." then "Sold by lunch."

## Key moments (the middle)
- Add Product screen: tap "Analyze Freshness" → scan line sweeps the tomato photo → "Tomatoes · 95% confidence" → the white-on-green "Fresh & Verified" pill pops on.
- The product card price drops ₱80 → ₱55 with the orange 🔥 "31%" flame badge, and a nearby-buyer alert slides in.
- Shop pins drop one by one onto a map: Barotac Nuevo, Passi City, San Enrique.

## Outro / punchline
Logo lands on the strong cue. "BagsakAni" + "Prices drop. Freshness doesn't." + the app's own "Get started" button.

## User flow worth showing
Seller: Add Product with cover photo → Analyze Freshness → Fresh & Verified badge.
Seller: activate Bagsak Presyo → buyers nearby get alerted.
Buyer: sees nearby shops on the map.

## Tone
- Preset: app-store
- Creative direction: sunny provincial farm-market launch ad
- Interpretation: clean feature beats, warm green palette, confident but friendly; motion does the energy, text holds long enough to read.

## Format: landscape — 1920x1080
## Duration: 21.5s

## Visual identity (from the project)
- Background: #FFFFFF / #F3F8F4 (veryLight) / #E8F2EC (lightGreen)
- Accent: #175B2A (primary), #2E7D4F (secondary); Bagsak orange #D84315, price red #C13B0D
- Text: #26352B, soft #5C665F
- Display font: Poppins 800 (bundled in assets/fonts — Bold used)
- Body font: Poppins Regular/Medium
- Strongest visual element: Fresh & Verified pill, Bagsak Presyo flame badge + struck-through price, the logo (cart + sprout + map pin)

## Share copy (draft)
BagsakAni: farmers in Iloilo's 4th District snap a photo, get an AI "Fresh & Verified" badge, and drop prices straight to nearby buyers.

## Audio direction
- Role: warm upbeat bed + consistent light UI layer
- Music: happy-beats-business-moves-vol-1 (120 BPM), volume ~0.35, fade in 0.4s, fade out over last 1.2s
- Music cue guidance: bundled preset read (cues/…vol-1….music-cues.json). Beat grid every ~0.50s from 3.02s. Strong cues: 16.02, 17.02, 18.52. Lock logo reveal to 3.02 (beat), result badge to 9.02 (beat), map pins to 16.02/16.52/17.02 (labels are short and stay on screen, so 0.5s spacing is fine because the full set holds afterwards), outro logo to 18.52 strong cue.
- Audio-reactive treatment: subtle if the extraction helper is available; otherwise skipped (documented).
- SFX posture: moderate, motion-matched
- Audio-coupled moments: tap on Analyze Freshness (click), scan hum not needed, badge pop (bell), price drop (soft impact), alert banner (drop), pins (wood knock each), logo (bell)
- Restraint rule: no stacked sounds; nothing louder than 0.8.

## Storyboard

### Scene 1 — Hook — 0.0–3.0s (3.0s)
Tomato photo full-bleed, slow push-in, dark bottom gradient. "Harvested this morning." at 0.2s, "Sold by lunch." at 1.4s; both hold to 2.9s.
Sequential/interaction: two lines one after another.
Audio intent: music fades in; soft drop on line 2.
Transition mood: clean wipe → Scene 2

### Scene 2 — Reveal — 3.0–5.5s (2.5s)
Light-green bg. Logo pops on 3.02 beat, "BagsakAni" wordmark, subline "Fresh produce from Iloilo's 4th District farms." holds ~1.8s.
Audio intent: bell-ish reveal.
Transition mood: slide → Scene 3

### Scene 3 — AI Freshness Scan — 5.5–11.0s (5.5s)
Phone mockup (left) of Add Product: app bar "Add Product", cover photo tomatoes, "AI Freshness Scan" card with "Analyze Freshness" button. Tap at ~6.4s → "Analyzing freshness..." + scan line sweeps photo → at 9.02 result card "Freshness Result · Tomatoes · 95% confidence" and "Fresh & Verified" pill pops. Right side caption: "AI Freshness Scan" + "Fresh & Verified — valid for 24 hours."
Sequential/interaction: simulated tap, progress, result.
Audio intent: click, then bell on badge.
Transition mood: slide → Scene 4

### Scene 4 — Bagsak Presyo — 11.0–15.5s (4.5s)
Phone shows buyer product card (tomatoes photo, "Tomatoes · per kg", ₱80). At ~11.9 price drops: ₱80 strikes through, ₱55 in #C13B0D, 🔥 31% badge. At ~12.9 alert banner slides down: "Bagsak Presyo near you — Tomatoes ₱55/kg · Barotac Nuevo". Right caption: "Bagsak Presyo" + "Overflowing supply? Drop the price. Alert nearby buyers."
Audio intent: soft impact on drop, drop sound on banner.
Transition mood: slide → Scene 5

### Scene 5 — Shops on the map — 15.5–18.5s (3.0s)
Stylized green map (roads, river). Pins drop at 16.02 / 16.52 / 17.02: Barotac Nuevo, Passi City, San Enrique (labels stay). Caption: "Shops near you, on the map."
Audio intent: wood knock per pin.
Transition mood: clean → Scene 6

### Scene 6 — Outro — 18.5–21.5s (3.0s)
White bg, logo lands at 18.52 strong cue, "BagsakAni", "Prices drop. Freshness doesn't.", "Get started" pill.
Audio intent: bell; music fades out.

**Music mood for this video:** upbeat
**Audio summary:** a bright business-beats bed carries a light UI sound layer, with bells on the badge and the final logo.
