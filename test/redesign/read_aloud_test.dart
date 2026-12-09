import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/services/read_aloud/read_aloud_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppLocalizations _strings(String code) => lookupAppLocalizations(Locale(code));

class _FakeTts implements TtsEngine {
  final spoken = <String>[];
  final languages = <String>[];
  double? rate;
  @override
  Future<bool> setLanguage(String locale) async {
    languages.add(locale);
    return true;
  }

  @override
  Future<void> setRate(double r) async => rate = r;
  @override
  Future<void> speak(String text) async => spoken.add(text);
  @override
  Future<void> stop() async {}
}

class _FakeClips implements VoiceClipPlayer {
  final played = <String>[];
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

  test('English uses the en-PH voice and English words', () {
    final plan = ReadAloudPlanner(stringsFor: _strings, clips: const {}).plan(parts, 'en');
    expect(plan, [
      const TtsUtterance('The DA market price today is one hundred fifty pesos five sako', 'en-PH'),
    ]);
  });

  test('Filipino uses the fil-PH voice and Filipino words', () {
    final plan = ReadAloudPlanner(stringsFor: _strings, clips: const {}).plan(parts, 'fil');
    expect(plan.single, isA<TtsUtterance>());
    final u = plan.single as TtsUtterance;
    expect(u.locale, 'fil-PH');
    expect(u.text, contains('isang daan at limampung piso'));
    expect(u.text, contains('lima sako'));
  });

  test('Hiligaynon falls back to Filipino words and voice', () {
    final plan = ReadAloudPlanner(stringsFor: _strings, clips: const {}).plan(parts, 'hil');
    final u = plan.single as TtsUtterance;
    expect(u.locale, 'fil-PH');
    expect(u.text, startsWith(_strings('fil').quickSellDaPriceSpoken));
  });

  test('a recorded clip wins over the phone voice', () {
    final plan = ReadAloudPlanner(stringsFor: _strings, clips: const {
      'hil': {'sell.daprice'},
    }).plan(parts, 'hil');
    expect(plan.first, const ClipUtterance('assets/voice/hil/sell.daprice.mp3'));
    expect((plan[1] as TtsUtterance).text, 'isang daan at limampung piso lima sako');
  });

  group('ReadAloudService', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('speaks slowly by default and plays clips', () async {
      final tts = _FakeTts();
      final clips = _FakeClips();
      final service = ReadAloudService(
        engine: tts,
        clipPlayer: clips,
        appLanguage: () => 'hil',
        stringsFor: _strings,
      )..clips = {
          'hil': {'sell.daprice'},
        };
      await service.speak(parts);
      expect(tts.rate, ReadAloudService.slowRate);
      expect(clips.played, ['assets/voice/hil/sell.daprice.mp3']);
      expect(tts.languages, ['fil-PH']);
      expect(tts.spoken, ['isang daan at limampung piso lima sako']);
      expect(service.speaking, isFalse);
    });

    test('turned off: says nothing', () async {
      final tts = _FakeTts();
      final service = ReadAloudService(engine: tts, appLanguage: () => 'en', stringsFor: _strings);
      await service.setEnabled(false);
      await service.speak(parts);
      expect(tts.spoken, isEmpty);
    });
  });
}
