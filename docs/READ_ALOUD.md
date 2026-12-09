# Read aloud ("Read to me") and voice input

For farmers, fishers and buyers who read with difficulty. Every main screen
has a speaker button in its top bar. Tapping it reads the screen's key words
aloud; tapping it again stops.

## How it works

```
screen  ->  list of SpeechParts  ->  ReadAloudPlanner  ->  clip or phone voice
```

- A screen describes what to say as `SpeechPart`s
  (`lib/services/read_aloud/speech_parts.dart`):
  - `PhrasePart('home.sell', (s) => s.simpleHomeSellSpoken)`: a fixed UI phrase with an id;
  - `TextPart(product.name)`: data, spoken as written;
  - `PesoPart(150)`: spoken "isang daan at limampung piso" / "one hundred fifty pesos";
  - `NumberPart(5, unit: 'sako')`: spoken "lima sako" / "five sack".
- `ReadAloudPlanner` decides, per part:
  1. **Recorded clip first.** If `assets/voice/<lang>/<id>.mp3` is listed in
     `assets/voice/manifest.json`, that clip is played.
  2. **Phone voice otherwise.** English uses the `en-PH` voice and Filipino the
     `fil-PH` voice (the phone's own text-to-speech, through `flutter_tts`).
  3. **Hiligaynon has no phone voice** on Android or iOS. When the app is in
     Hiligaynon, a phrase with a recorded Hiligaynon clip plays the clip; every
     other phrase is read from the **Filipino** strings with the Filipino voice.
     Numbers and prices are read in Filipino.
- Numbers are written out as words before the phone voice reads them
  (`spoken_amounts.dart`), so ₱150 is never read as "P-one-five-zero".
- **Settings → Read aloud** turns the speaker buttons off and on, and has
  "Speak slowly" (on by default, for older users).
- If the phone has no Filipino voice installed, Android falls back to its
  default voice. On most phones: Settings → Accessibility → Text-to-speech →
  Google → Install voice data → Filipino.

## Recording clips (recommended for Hiligaynon)

The best experience for Hiligaynon speakers is a real voice reading the fixed
phrases. Clips are short, about 1-4 seconds each.

1. Pick the phrase ids to record. Every `PhrasePart` id in the code is one
   phrase (for example `home.sell`, `home.buy`, `sell.photo`, `sell.price`,
   `pick.title`, `needs.help`). `grep -rn "PhrasePart('" lib` lists them all
   with the screen they belong to. Read the matching text from
   `docs/HILIGAYNON_WORDING.md` (once its Hiligaynon column is written).
2. Record in a quiet room, phone close to the mouth, natural and slow speed.
   Save as MP3, mono, 64-96 kbps, named exactly `<id>.mp3`.
3. Put the files in `assets/voice/hil/` (or `fil/`, `en/`).
4. Add the ids to `assets/voice/manifest.json`:
   ```json
   { "clips": { "hil": ["home.sell", "home.buy"] } }
   ```
5. **One code step is still needed before clips play.** The app does not bundle
   an audio player yet (only `flutter_tts`). Add one (for example
   `audioplayers`), implement `VoiceClipPlayer` in
   `lib/services/read_aloud/read_aloud_service.dart` with it, and pass that player
   to `ReadAloudService(clipPlayer: ...)`. Until then the planner still picks the
   clip but `NoClipPlayer` plays nothing and logs it. Do this together with the
   first batch of clips.

Never list an id in the manifest before its file exists.

## Voice input (microphone)

- Quantity and price use a **big on-screen number pad** (`BigNumberPad`) as the
  main input, with a microphone next to it. Search boxes have a microphone too.
- Speech recognition is the phone's own (`speech_to_text`). It listens in
  `en_PH` for English and `fil_PH` for Filipino **and for Hiligaynon** (there
  is no Hiligaynon recognizer).
- `parseSpokenNumber` (`lib/services/voice_input/spoken_number.dart`) reads
  the first number in what was heard: digits ("150"), English ("one hundred
  fifty"), Filipino ("isang daan at limampu"), market Spanish numbers ("bente
  singko", "dos siyentos") and basic Hiligaynon ("lima ka sako", "duha ka
  gatos"). The Hiligaynon words need a native-speaker check.
- When nothing is understood, the number is left unchanged and the person is
  asked to try again or use the pad.
- Android needs the microphone permission (asked the first time the mic is
  tapped). The manifest also declares the TTS and speech-recognition services
  so Android 11+ can find them.
