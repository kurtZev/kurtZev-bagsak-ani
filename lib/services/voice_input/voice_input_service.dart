import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../localization/locale_provider.dart';

/// Speech recognition, behind an interface so widget tests need no microphone.
abstract class SpeechRecognizer {
  /// False when the phone/browser has no recognizer or the microphone was refused.
  Future<bool> initialize();

  /// Listens once; [onResult] gets the words heard so far and whether the
  /// person has finished speaking. [onDone] fires when recognition stops.
  Future<void> listen({
    required String localeId,
    required void Function(String words, bool isFinal) onResult,
    VoidCallback? onDone,
  });
  Future<void> stop();
}

class DeviceSpeechRecognizer implements SpeechRecognizer {
  final SpeechToText _stt = SpeechToText();
  bool _ready = false;
  VoidCallback? _onDone;

  @override
  Future<bool> initialize() async {
    if (_ready) return true;
    try {
      final ok = await _stt.initialize(
        onError: (e) {
          debugPrint('[Voice] error: ${e.errorMsg}');
          _onDone?.call();
        },
        onStatus: (status) {
          debugPrint('[Voice] status: $status');
          if (status == 'done' || status == 'notListening') {
            _onDone?.call();
          }
        },
      );
      _ready = ok;
      return ok;
    } catch (e) {
      debugPrint('[Voice] $e');
      return false;
    }
  }

  Future<String?> _resolveLocale(String requested) async {
    try {
      final available = await _stt.locales();
      if (available.isEmpty) return requested;
      final candidates = requested.toLowerCase().startsWith('en')
          ? ['en-ph', 'en_ph', 'en-us', 'en_us', 'en']
          : ['fil-ph', 'fil_ph', 'tl-ph', 'tl_ph', 'fil', 'tl'];
      for (final c in candidates) {
        for (final loc in available) {
          if (loc.localeId.toLowerCase() == c) return loc.localeId;
        }
      }
      return null; // Let the browser/device default recognizer handle it.
    } catch (_) {
      return requested;
    }
  }

  @override
  Future<void> listen({
    required String localeId,
    required void Function(String words, bool isFinal) onResult,
    VoidCallback? onDone,
  }) async {
    _onDone = onDone;
    final resolved = await _resolveLocale(localeId);
    await _stt.listen(
      listenOptions: SpeechListenOptions(
        localeId: resolved,
        listenFor: const Duration(seconds: 12),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
        cancelOnError: false,
      ),
      onResult: (SpeechRecognitionResult r) => onResult(r.recognizedWords, r.finalResult),
    );
  }

  @override
  Future<void> stop() async {
    _onDone = null;
    await _stt.stop();
  }
}

/// The recognizer locale for the app language. There is no Hiligaynon
/// recognizer, so Hiligaynon listens with the Filipino one (spoken numbers
/// such as "duha" or "napulo" are still understood by parseSpokenNumber).
/// Web Speech API uses BCP-47 hyphen tags (`en-PH`, `fil-PH`); mobile uses `_`.
String recognizerLocaleFor(String appLanguage) {
  if (kIsWeb) return appLanguage == 'en' ? 'en-PH' : 'fil-PH';
  return appLanguage == 'en' ? 'en_PH' : 'fil_PH';
}

SpeechRecognizer? _recognizer;

/// The app-wide recognizer; tests replace it with [debugSetSpeechRecognizer].
SpeechRecognizer get speechRecognizer => _recognizer ??= DeviceSpeechRecognizer();

@visibleForTesting
void debugSetSpeechRecognizer(SpeechRecognizer? recognizer) => _recognizer = recognizer;

String get currentRecognizerLocale => recognizerLocaleFor(localeController.language.code);
