import '../../generated/app_localizations.dart';
import 'spoken_amounts.dart';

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

/// Decides, for each part, whether a recorded clip or the phone voice reads
/// it, and in which language.
///
/// * A recorded clip for the phrase in the app language always wins.
/// * English and Filipino otherwise use the phone voice in that language.
/// * Hiligaynon (and any language with no phone voice) falls back to the
///   Filipino words and the Filipino voice: Android and iOS ship no
///   Hiligaynon text-to-speech voice.
class ReadAloudPlanner {
  ReadAloudPlanner({required this.stringsFor, required this.clips});

  /// The UI strings of a language code ('en', 'fil', 'hil').
  final AppLocalizations Function(String languageCode) stringsFor;

  /// Recorded clip ids per language code, from assets/voice/manifest.json.
  final Map<String, Set<String>> clips;

  static const Map<String, String> ttsLocales = {'en': 'en-PH', 'fil': 'fil-PH'};

  /// The language whose words the phone voice speaks for [appLanguage].
  static String speechLanguageFor(String appLanguage) =>
      ttsLocales.containsKey(appLanguage) ? appLanguage : 'fil';

  List<Utterance> plan(List<SpeechPart> parts, String appLanguage) {
    final speechLanguage = speechLanguageFor(appLanguage);
    final locale = ttsLocales[speechLanguage]!;
    final recorded = clips[appLanguage] ?? const <String>{};
    final out = <Utterance>[];
    final pending = <String>[];

    void flush() {
      final text = pending.where((t) => t.trim().isNotEmpty).join(' ').trim();
      if (text.isNotEmpty) out.add(TtsUtterance(text, locale));
      pending.clear();
    }

    for (final part in parts) {
      switch (part) {
        case PhrasePart(:final id, :final text):
          if (recorded.contains(id)) {
            flush();
            out.add(ClipUtterance('assets/voice/$appLanguage/$id.mp3'));
          } else {
            pending.add(text(stringsFor(speechLanguage)));
          }
        case TextPart(:final text):
          pending.add(text);
        case PesoPart(:final amount):
          pending.add(spokenPesos(amount, speechLanguage));
        case NumberPart(:final value, :final unit):
          final words = spokenNumber(value, speechLanguage);
          pending.add(unit == null || unit.isEmpty ? words : '$words $unit');
      }
    }
    flush();
    return out;
  }
}
