# Anita AI and BagsakAni logo assets

Anita AI is the user-facing name of the BagsakAni assistant. Backend modules, API
endpoints (`/api/ai/...`), models and Dart classes (`AiAssistantScreen`,
`AiChatService`, `AiAssistantButton`) keep their names on purpose. Only the visible
branding changed.

## Files

| Asset | Source sticker (official sheet) | Used for |
|---|---|---|
| `assets/images/branding/bagsakani_logo.png` | Official logo (cart + plant + pin outline) | Splash, login, register, About BagsakAni |
| `assets/images/anita_ai/anita_default.png` | Row 2, left: smiling, holding the BagsakAni phone | Everyday pose (`AnitaExpression.normal`), answers that could not be fully verified |
| `assets/images/anita_ai/anita_happy.png` | Row 1, left: wink + thumbs-up (wordmark cropped off) | Verified answers |
| `assets/images/anita_ai/anita_wave.png` | Row 3, left: "Let's Go!", arms up | Welcome / empty chat |
| `assets/images/anita_ai/anita_thinking.png` | Row 2, middle: hand on chin (speech bubble removed) | "Anita is thinking" indicator |
| `assets/images/anita_ai/anita_question.png` | Row 2, middle: full sticker with "May Tanong Ka?" | Answers that ask the user to choose/clarify |
| `assets/images/anita_ai/anita_error.png` | Row 2, middle: hand on chin with "?" (bubble removed) | "Couldn't open this conversation" error |
| `assets/images/anita_ai/anita_icon.png` | Head crop of the phone sticker | Floating "Ask Anita" button, chat header, round avatars |

All files are transparent PNGs. Sticker poses are padded to 512x512.

## Regenerating

The crops were made with `docs/anita_ai_extract_assets.py` (Pillow) from the
480x678 sticker sheet and the 1152x922 logo. The sticker sheet is low-resolution,
so the poses are upscaled from about 150px. They look fine at the sizes the app
uses (40 to 132 logical px), but a high-resolution export of the sticker sheet
(2000px or wider) would make them sharper. Re-run the script on it with
coordinates scaled to match.

## Code

- `lib/widgets/anita_avatar.dart`: `AnitaAvatar(expression:, size:, circular:)`,
  the `AnitaExpression` enum (asset mapping) and `AnitaBrand` (name, tagline, copy).
- `lib/widgets/bagsakani_logo.dart`: `BagsakAniLogo(height:)`.
