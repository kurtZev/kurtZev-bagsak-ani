import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../generated/app_localizations.dart';
import '../../localization/locale_provider.dart';
import 'speech_parts.dart';

export 'speech_parts.dart';

/// The phone's text-to-speech voice. An interface so tests run without one.
abstract class TtsEngine {
  /// Picks the voice; false when the phone has no voice for [locale].
  Future<bool> setLanguage(String locale);
  Future<void> setRate(double rate);

  /// Completes when the sentence has been spoken (or stopped).
  Future<void> speak(String text);
  Future<void> stop();
}

class FlutterTtsEngine implements TtsEngine {
  FlutterTtsEngine() {
    _tts.awaitSpeakCompletion(true);
  }

  final FlutterTts _tts = FlutterTts();

  @override
  Future<bool> setLanguage(String locale) async {
    // Phones name the Filipino voice differently ("fil-PH", "fil", "tl-PH").
    final candidates = switch (locale) {
      'fil-PH' => ['fil-PH', 'fil', 'tl-PH', 'tl'],
      'en-PH' => ['en-PH', 'en-US', 'en'],
      _ => [locale],
    };
    for (final c in candidates) {
      try {
        final ok = await _tts.isLanguageAvailable(c);
        if (ok == true || ok == 1) {
          await _tts.setLanguage(c);
          return true;
        }
      } catch (_) {
        // Some engines throw for unknown tags; try the next one.
      }
    }
    return false;
  }

  @override
  Future<void> setRate(double rate) => _tts.setSpeechRate(rate);

  @override
  Future<void> speak(String text) => _tts.speak(text);

  @override
  Future<void> stop() => _tts.stop();
}

/// Plays a recorded clip. No audio package is bundled yet, so the default
/// player plays nothing and the phone voice reads instead. When the first
/// Hiligaynon clips are recorded, add an audio package and implement this
/// (see docs/READ_ALOUD.md).
abstract class VoiceClipPlayer {
  /// True when the clip was played to the end.
  Future<bool> play(String assetPath);
  Future<void> stop();
}

class NoClipPlayer implements VoiceClipPlayer {
  const NoClipPlayer();
  @override
  Future<bool> play(String assetPath) async => false;
  @override
  Future<void> stop() async {}
}

/// "Basaha sa akon" / "Read to me": reads a screen's key words aloud for
/// people who read with difficulty.
///
/// Every main screen has a speaker button ([ReadAloudButton]) that hands
/// this service a list of [SpeechPart]s. Recorded clips are used first, then
/// the phone voice (see [ReadAloudPlanner] for the language rules).
class ReadAloudService extends ChangeNotifier {
  ReadAloudService({
    TtsEngine? engine,
    VoiceClipPlayer clipPlayer = const NoClipPlayer(),
    String Function()? appLanguage,
    AppLocalizations Function(String code)? stringsFor,
  })  : _engineOverride = engine,
        _clipPlayer = clipPlayer,
        _appLanguage = appLanguage ?? (() => localeController.language.code),
        _stringsFor = stringsFor ?? ((code) => lookupAppLocalizations(Locale(code)));

  final TtsEngine? _engineOverride;
  TtsEngine? _engine;
  final VoiceClipPlayer _clipPlayer;
  final String Function() _appLanguage;
  final AppLocalizations Function(String code) _stringsFor;

  static const String _keyEnabled = 'read_aloud_enabled';
  static const String _keySlow = 'read_aloud_slow';

  /// flutter_tts rates: 0.5 is the phone's normal pace on Android.
  static const double slowRate = 0.38;
  static const double normalRate = 0.5;

  bool _enabled = true;
  bool _slow = true; // older users: slower by default
  bool _speaking = false;
  int _run = 0;
  Map<String, Set<String>> _clips = const {};

  bool get enabled => _enabled;
  bool get slow => _slow;
  bool get speaking => _speaking;

  TtsEngine get _tts => _engine ??= _engineOverride ?? FlutterTtsEngine();

  /// Reads settings and the recorded-clip manifest. Safe to call more than once.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_keyEnabled) ?? true;
      _slow = prefs.getBool(_keySlow) ?? true;
    } catch (_) {}
    _clips = await loadClipManifest();
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    if (!value) await stop();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyEnabled, value);
  }

  Future<void> setSlow(bool value) async {
    _slow = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keySlow, value);
  }

  @visibleForTesting
  set clips(Map<String, Set<String>> value) => _clips = value;

  List<Utterance> plan(List<SpeechPart> parts) =>
      ReadAloudPlanner(stringsFor: _stringsFor, clips: _clips).plan(parts, _appLanguage());

  /// Reads [parts] aloud, stopping whatever was being read.
  Future<void> speak(List<SpeechPart> parts) async {
    if (!_enabled) return;
    await stop();
    final run = ++_run;
    _speaking = true;
    notifyListeners();
    try {
      await _tts.setRate(_slow ? slowRate : normalRate);
      String? currentLocale;
      for (final u in plan(parts)) {
        if (run != _run) return;
        switch (u) {
          case ClipUtterance(:final assetPath):
            final played = await _clipPlayer.play(assetPath);
            if (!played) debugPrint('[ReadAloud] clip not played: $assetPath');
          case TtsUtterance(:final text, :final locale):
            if (locale != currentLocale) {
              await _tts.setLanguage(locale);
              currentLocale = locale;
            }
            if (run != _run) return;
            await _tts.speak(text);
        }
      }
    } catch (e) {
      debugPrint('[ReadAloud] $e');
    } finally {
      if (run == _run) {
        _speaking = false;
        notifyListeners();
      }
    }
  }

  Future<void> stop() async {
    _run++;
    if (_speaking) {
      _speaking = false;
      notifyListeners();
    }
    try {
      await _clipPlayer.stop();
      if (_engine != null) await _engine!.stop();
    } catch (_) {}
  }
}

/// Reads assets/voice/manifest.json: {"clips": {"hil": ["home.sell", ...]}}.
/// A missing or broken manifest means no clips, never an error.
Future<Map<String, Set<String>>> loadClipManifest() async {
  try {
    final raw = await rootBundle.loadString('assets/voice/manifest.json');
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final clips = (json['clips'] as Map<String, dynamic>? ?? const {});
    return {
      for (final e in clips.entries) e.key: {for (final id in (e.value as List)) id.toString()},
    };
  } catch (_) {
    return const {};
  }
}

final ReadAloudService readAloud = ReadAloudService();
