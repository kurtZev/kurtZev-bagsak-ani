# Hyperframes Composition Brief: BagsakAni

## Objective
Create a short launch-style brag video for BagsakAni.

## Output
- Composition directory: `brag-output/composition/`
- Rendered video: `brag-output/brag.mp4`
- Format: landscape — 1920x1080, 30fps
- Duration: 21.5s

## Source Material
- Project root: repo root (Flutter app + Django backend)
- Primary files read: lib/theme/app_theme.dart, lib/screens/home/splash_screen.dart, lib/screens/home/home_screen.dart, lib/widgets/product_card.dart, lib/widgets/freshness_badge.dart, lib/widgets/freshness_check_panel.dart, lib/screens/seller/seller_add_product_screen.dart, lib/models/product.dart
- Assets used: assets/images/logo.png, assets/images/tomatoes.jpg, assets/fonts/Poppins-*.ttf
- Copy that must appear verbatim: "Add Product", "AI Freshness Scan", "Analyze Freshness", "Analyzing freshness...", "Freshness Result", "Fresh & Verified", "Bagsak Presyo", "Get started", town names Barotac Nuevo / Passi City / San Enrique

## Creative Direction
- Tone preset: app-store — sunny provincial farm-market launch ad
- Hook: tomato photo + "Harvested this morning." / "Sold by lunch."
- Outro: logo + "Prices drop. Freshness doesn't." + "Get started"
- Avoid: generic SaaS language, abstract filler, redesigning the app's look

## Visual Identity
- Background #FFFFFF / #F3F8F4 / #E8F2EC; text #26352B / #5C665F; accent #175B2A, #2E7D4F; Bagsak orange #D84315; price red #C13B0D
- Fonts: Poppins (local TTFs)

## Storyboard
See `brag-plan.md`. Scenes: Hook 3.0s · Reveal 2.5s · AI Freshness Scan 5.5s · Bagsak Presyo 4.5s · Map 3.0s · Outro 3.0s.

## Audio
- Music: assets/music/happy-beats-business-moves-vol-1-by-ende-dot-app.mp3 at 0.35, fade in/out
- Cue guidance: bundled preset JSON; beat locks at 3.02, 9.02, 16.02/16.52/17.02 (beat grid), 18.52 (strong cue)
- Audio-reactive: skipped — the hyperframes-creative extraction helper is not installed in this environment
- SFX: click on tap, bell on badge + logo, soft impact on price drop, drop on alert banner, wood knocks on pins; chosen from skill sfx library, 0.55–0.8 volume
