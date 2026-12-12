import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../../generated/app_localizations.dart';
import '../../localization/locale_provider.dart';
import 'speech_parts.dart';

export 'speech_parts.dart';

/// Plays pre-recorded voice clips (`assets/voice/<lang>/<id>.mp3`).
/// Built-in device/browser TTS is intentionally never used.
abstract class VoiceClipPlayer {
  Future<void> setRate(double rate) async {}

  /// True when the clip was played to the end.
  Future<bool> play(String assetPath);
  Future<void> stop();
}

class AssetVoiceClipPlayer implements VoiceClipPlayer {
  AudioPlayer? _player;
  Completer<bool>? _active;
  double _rate = 1.0;

  AudioPlayer _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final p = AudioPlayer();
    p.onPlayerComplete.listen((_) {
      if (_active != null && !_active!.isCompleted) {
        _active!.complete(true);
      }
    });
    _player = p;
    return p;
  }

  @override
  Future<void> setRate(double rate) async {
    _rate = rate;
    final p = _player;
    if (p != null) {
      try {
        await p.setPlaybackRate(rate);
      } catch (_) {}
    }
  }

  @override
  Future<bool> play(String assetPath) async {
    final p = _ensurePlayer();
    final sourcePath = assetPath.startsWith('assets/')
        ? assetPath.substring('assets/'.length)
        : assetPath;
    final done = Completer<bool>();
    _active = done;
    try {
      await p.stop();
      await p.setPlaybackRate(_rate);
      await p.play(AssetSource(sourcePath));
      return await done.future.timeout(const Duration(seconds: 30), onTimeout: () => true);
    } catch (e) {
      debugPrint('[ReadAloud] asset play error ($assetPath): $e');
      if (!done.isCompleted) done.complete(false);
      return false;
    } finally {
      if (identical(_active, done)) _active = null;
    }
  }

  @override
  Future<void> stop() async {
    if (_active != null && !_active!.isCompleted) {
      _active!.complete(false);
    }
    _active = null;
    final p = _player;
    if (p != null) {
      try {
        await p.stop();
      } catch (_) {}
    }
  }
}

class NoClipPlayer implements VoiceClipPlayer {
  const NoClipPlayer();
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<bool> play(String assetPath) async => false;
  @override
  Future<void> stop() async {}
}

/// "Basahin sa akin" / "Read to me": plays pre-recorded Leda voice clips for
/// English (`en`, Leda US) and Filipino (`fil`, Leda Filipino).
///
/// Built-in device/browser TTS is never used. Hiligaynon (`hil`) and other
/// languages have no voice.
class ReadAloudService extends ChangeNotifier {
  ReadAloudService({
    VoiceClipPlayer? clipPlayer,
    String Function()? appLanguage,
    AppLocalizations Function(String code)? stringsFor,
  })  : _clipPlayer = clipPlayer ?? AssetVoiceClipPlayer(),
        _appLanguage = appLanguage ?? (() => localeController.language.code),
        _stringsFor = stringsFor ?? ((code) => lookupAppLocalizations(Locale(code)));

  final VoiceClipPlayer _clipPlayer;
  final String Function() _appLanguage;
  final AppLocalizations Function(String code) _stringsFor;

  static const String _keyEnabled = 'read_aloud_enabled';
  static const String _keySlow = 'read_aloud_slow';

  /// Playback rates for pre-recorded Leda MP3 clips.
  static const double slowRate = 0.88;
  static const double normalRate = 1.0;

  bool _enabled = true;
  bool _slow = true; // older users: slower by default
  bool _speaking = false;
  int _run = 0;
  Map<String, Set<String>> _clips = const {};

  bool get enabled => _enabled;
  bool get slow => _slow;
  bool get speaking => _speaking;

  /// True only for languages with recorded Leda voice packs (`en`, `fil`).
  /// Hiligaynon (`hil`) and all other languages return false (no voice).
  bool get hasVoiceForCurrentLanguage =>
      ReadAloudPlanner.supportsLanguage(_appLanguage());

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

  /// Plays recorded Leda clips for [parts], stopping whatever was playing.
  /// Does nothing for Hiligaynon or any language without recorded clips.
  Future<void> speak(List<SpeechPart> parts) async {
    if (!_enabled || !hasVoiceForCurrentLanguage) return;
    await stop();
    if (_clips.isEmpty) {
      _clips = await loadClipManifest();
    }
    final utterances = plan(parts);
    if (utterances.isEmpty) return;

    final run = ++_run;
    _speaking = true;
    notifyListeners();
    try {
      await _clipPlayer.setRate(_slow ? slowRate : normalRate);
      for (final u in utterances) {
        if (run != _run) return;
        if (u case ClipUtterance(:final assetPath)) {
          final played = await _clipPlayer.play(assetPath);
          if (!played && run == _run) {
            debugPrint('[ReadAloud] clip not played: $assetPath');
          }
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
    } catch (_) {}
  }
}

/// Reads assets/voice/manifest.json: {"clips": {"en": ["home.sell", ...], "fil": [...]}}.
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
