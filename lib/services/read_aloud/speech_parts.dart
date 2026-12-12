import '../../generated/app_localizations.dart';

/// Builds one phrase's words from the strings of a given language, so the
/// read-aloud service can pick the language to speak in (see
/// [ReadAloudPlanner]).
typedef PhraseBuilder = String Function(AppLocalizations strings);

/// One piece of what a screen reads aloud.
sealed class SpeechPart {
  const SpeechPart();
}

/// A fixed UI phrase. [id] names its recorded clip
/// (`assets/voice/<lang>/<id>.mp3`), e.g. "home.sell".
class PhrasePart extends SpeechPart {
  final String id;
  final PhraseBuilder text;
  const PhrasePart(this.id, this.text);
}

/// Text from data (a product or store name), spoken as written.
class TextPart extends SpeechPart {
  final String text;
  const TextPart(this.text);
}

/// A peso amount, spoken in words ("isang daan at limampung piso").
class PesoPart extends SpeechPart {
  final num amount;
  const PesoPart(this.amount);
}

/// A quantity, optionally followed by a unit word ("lima" + "sako").
class NumberPart extends SpeechPart {
  final num value;
  final String? unit;
  const NumberPart(this.value, {this.unit});
}

/// What the player does next: a recorded clip or a sentence for the phone voice.
sealed class Utterance {
  const Utterance();
}

class ClipUtterance extends Utterance {
  final String assetPath;
  const ClipUtterance(this.assetPath);

  @override
  bool operator ==(Object other) => other is ClipUtterance && other.assetPath == assetPath;
  @override
  int get hashCode => assetPath.hashCode;
  @override
  String toString() => 'Clip($assetPath)';
}

class TtsUtterance extends Utterance {
  final String text;

  /// BCP-47 tag for the phone voice, e.g. "fil-PH".
  final String locale;
  const TtsUtterance(this.text, this.locale);

  @override
  bool operator ==(Object other) => other is TtsUtterance && other.text == text && other.locale == locale;
  @override
  int get hashCode => Object.hash(text, locale);
  @override
  String toString() => 'Tts($locale: $text)';
}

/// Decides which recorded voice clips to play for each part.
///
/// * Never uses built-in device/browser TTS.
/// * Only English (`en`, Leda US) and Filipino (`fil`, Leda Filipino) have
///   recorded voices (`assets/voice/<lang>/<id>.mp3`).
/// * Hiligaynon (`hil`) and all other languages have no voice and return an
///   empty plan.
class ReadAloudPlanner {
  ReadAloudPlanner({required this.stringsFor, required this.clips});

  /// The UI strings of a language code ('en', 'fil', 'hil').
  final AppLocalizations Function(String languageCode) stringsFor;

  /// Recorded clip ids per language code, from assets/voice/manifest.json.
  final Map<String, Set<String>> clips;

  /// Languages that have recorded Leda voice packs.
  static const Set<String> voiceLanguages = {'en', 'fil'};

  static bool supportsLanguage(String appLanguage) =>
      voiceLanguages.contains(appLanguage);

  List<Utterance> plan(List<SpeechPart> parts, String appLanguage) {
    if (!supportsLanguage(appLanguage)) return const [];
    final recorded = clips[appLanguage] ?? const <String>{};
    if (recorded.isEmpty) return const [];
    final out = <Utterance>[];

    for (final part in parts) {
      if (part case PhrasePart(:final id)) {
        if (recorded.contains(id)) {
          out.add(ClipUtterance('assets/voice/$appLanguage/$id.mp3'));
        }
      }
    }
    return out;
  }
}
