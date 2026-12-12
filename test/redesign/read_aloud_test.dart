import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/services/read_aloud/read_aloud_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppLocalizations _strings(String code) => lookupAppLocalizations(Locale(code));

class _FakeClips implements VoiceClipPlayer {
  final played = <String>[];
  double? rate;

  @override
  Future<void> setRate(double r) async => rate = r;

  @override
  Future<bool> play(String assetPath) async {
    played.add(assetPath);
    return true;
  }

  @override
  Future<void> stop() async {}
}

void main() {
  final parts = <SpeechPart>[
    PhrasePart('sell.daprice', (s) => s.quickSellDaPriceSpoken),
    const PesoPart(150),
    const NumberPart(5, unit: 'sako'),
  ];

  const clips = {
    'en': {'sell.daprice'},
    'fil': {'sell.daprice'},
    'hil': <String>{},
  };

  test('English plays only recorded Leda US clips (never built-in TTS)', () {
    final plan = ReadAloudPlanner(stringsFor: _strings, clips: clips).plan(parts, 'en');
    expect(plan, [const ClipUtterance('assets/voice/en/sell.daprice.mp3')]);
  });

  test('Filipino plays only recorded Leda Filipino clips (never built-in TTS)', () {
    final plan = ReadAloudPlanner(stringsFor: _strings, clips: clips).plan(parts, 'fil');
    expect(plan, [const ClipUtterance('assets/voice/fil/sell.daprice.mp3')]);
  });

  test('Hiligaynon and other languages have no voice', () {
    expect(ReadAloudPlanner(stringsFor: _strings, clips: clips).plan(parts, 'hil'), isEmpty);
    expect(ReadAloudPlanner(stringsFor: _strings, clips: clips).plan(parts, 'ceb'), isEmpty);
  });

  test('no recorded clip produces no TTS fallback', () {
    expect(ReadAloudPlanner(stringsFor: _strings, clips: const {}).plan(parts, 'en'), isEmpty);
  });

  group('ReadAloudService', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('plays recorded clips slowly by default for en/fil', () async {
      final player = _FakeClips();
      final service = ReadAloudService(
        clipPlayer: player,
        appLanguage: () => 'en',
        stringsFor: _strings,
      )..clips = clips;
      expect(service.hasVoiceForCurrentLanguage, isTrue);
      await service.speak(parts);
      expect(player.rate, ReadAloudService.slowRate);
      expect(player.played, ['assets/voice/en/sell.daprice.mp3']);
      expect(service.speaking, isFalse);
    });

    test('Hiligaynon reports no voice and plays nothing', () async {
      final player = _FakeClips();
      final service = ReadAloudService(
        clipPlayer: player,
        appLanguage: () => 'hil',
        stringsFor: _strings,
      )..clips = clips;
      expect(service.hasVoiceForCurrentLanguage, isFalse);
      await service.speak(parts);
      expect(player.played, isEmpty);
    });

    test('turned off: plays nothing', () async {
      final player = _FakeClips();
      final service = ReadAloudService(
        clipPlayer: player,
        appLanguage: () => 'en',
        stringsFor: _strings,
      )..clips = clips;
      await service.setEnabled(false);
      await service.speak(parts);
      expect(player.played, isEmpty);
    });
  });
}
