import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../localization/locale_provider.dart';

/// Speech recognition, behind an interface so widget tests need no microphone.
abstract class SpeechRecognizer {
  /// False when the phone has no recognizer or the microphone was refused.
  Future<bool> initialize();

  /// Listens once; [onResult] gets the words heard so far and whether the
  /// person has finished speaking.
  Future<void> listen({required String localeId, required void Function(String words, bool isFinal) onResult});
  Future<void> stop();
}

class DeviceSpeechRecognizer implements SpeechRecognizer {
  final SpeechToText _stt = SpeechToText();
  bool? _ready;

  @override
  Future<bool> initialize() async {
    if (_ready != null) return _ready!;
    try {
      _ready = await _stt.initialize(onError: (e) => debugPrint('[Voice] ${e.errorMsg}'));
    } catch (e) {
      debugPrint('[Voice] $e');
      _ready = false;
    }
    return _ready!;
  }

  @override
  Future<void> listen({
    required String localeId,
    required void Function(String words, bool isFinal) onResult,
  }) {
    return _stt.listen(
      listenOptions: SpeechListenOptions(
        localeId: localeId,
        listenFor: const Duration(seconds: 12),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
        cancelOnError: true,
      ),
      onResult: (SpeechRecognitionResult r) => onResult(r.recognizedWords, r.finalResult),
    );
  }

  @override
  Future<void> stop() => _stt.stop();
}

/// The recognizer locale for the app language. There is no Hiligaynon
/// recognizer, so Hiligaynon listens with the Filipino one (spoken numbers
/// such as "duha" or "napulo" are still understood by parseSpokenNumber).
String recognizerLocaleFor(String appLanguage) => appLanguage == 'en' ? 'en_PH' : 'fil_PH';

SpeechRecognizer? _recognizer;

/// The app-wide recognizer; tests replace it with [debugSetSpeechRecognizer].
SpeechRecognizer get speechRecognizer => _recognizer ??= DeviceSpeechRecognizer();

@visibleForTesting
void debugSetSpeechRecognizer(SpeechRecognizer? recognizer) => _recognizer = recognizer;

String get currentRecognizerLocale => recognizerLocaleFor(localeController.language.code);
