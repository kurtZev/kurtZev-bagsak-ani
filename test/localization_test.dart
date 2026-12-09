import 'dart:convert';
import 'dart:io';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/screens/profile/language_screen.dart';
import 'package:bagsak_ani/services/ai_chat_service.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _arb(String lang) =>
    jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync()) as Map<String, dynamic>;

Set<String> _keys(Map<String, dynamic> arb) => arb.keys.where((k) => !k.startsWith('@')).toSet();

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => localeController.setLanguage(LocaleController.english));

  test('English is the default language', () async {
    final controller = LocaleController();
    await controller.load();
    expect(controller.language.code, 'en');
    expect(controller.strings.save, 'Save');
    expect(controller.strings.cancel, 'Cancel');
  });

  test('a chosen language applies at once and survives a restart', () async {
    final controller = LocaleController();
    await controller.load();
    await controller.setLanguage(LocaleController.hiligaynon);
    expect(controller.strings.cancel, 'Kanselahon');
    expect(controller.strings.language, 'Hambal');

    final afterRestart = LocaleController();
    await afterRestart.load();
    expect(afterRestart.language.code, 'hil');
    expect(afterRestart.strings.cancel, 'Kanselahon');
  });

  test('Filipino text and plural placeholders', () async {
    await localeController.setLanguage(LocaleController.filipino);
    expect(l10n.language, 'Wika');
    expect(l10n.buyNow, 'Bumili Ngayon');
    await localeController.setLanguage(LocaleController.english);
    expect(l10n.cart(1), 'Cart, 1 item');
    expect(l10n.cart(3), 'Cart, 3 items');
  });

  test('every ARB file has exactly the English keys', () {
    final en = _keys(_arb('en'));
    for (final lang in ['fil', 'hil']) {
      final other = _keys(_arb(lang));
      if (lang == 'hil') {
        // Hiligaynon is written only by a native speaker: a key may be
        // missing only while it is listed as pending in
        // docs/HILIGAYNON_WORDING.md (it then shows the English text).
        final pending = RegExp(r'^\| `([A-Za-z0-9]+)` \|', multiLine: true)
            .allMatches(File('docs/HILIGAYNON_WORDING.md').readAsStringSync())
            .map((m) => m.group(1)!)
            .toSet();
        expect(en.difference(other).difference(pending), isEmpty,
            reason: 'hil is missing keys that are not listed in docs/HILIGAYNON_WORDING.md');
      } else {
        expect(en.difference(other), isEmpty, reason: '$lang is missing keys');
      }
      expect(other.difference(en), isEmpty, reason: '$lang has extra keys');
    }
  });

  testWidgets('Language screen switches the whole app, Hiligaynon included', (tester) async {
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: localeController,
        builder: (context, _) => MaterialApp(
          locale: localeController.locale,
          supportedLocales: AppLocalization.supportedLocales,
          localizationsDelegates: AppLocalization.delegates,
          home: const LanguageScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('language-hil')));
    await tester.pumpAndSettle();
    expect(find.text('Hambal'), findsOneWidget);
    // Flutter's own widgets borrow Filipino text for Hiligaynon.
    expect(MaterialLocalizations.of(tester.element(find.byType(LanguageScreen))), isNotNull);

    await tester.tap(find.byKey(const ValueKey('language-fil')));
    await tester.pumpAndSettle();
    expect(find.text('Wika'), findsOneWidget);
  });

  test('AI requests tell the backend the app language', () async {
    final sent = <String?>[];
    final client = MockClient((request) async {
      sent.add(request.headers['Accept-Language']);
      return http.Response('{"code": "AI_TIMEOUT", "error": "x"}', 503,
          headers: {'content-type': 'application/json'});
    });
    for (final language in LocaleController.languages) {
      await localeController.setLanguage(language);
      try {
        await http.runWithClient(() => AiChatService.instance.send('Kumusta'), () => client);
      } catch (_) {}
    }
    expect(sent.toSet(), containsAll(<String>['en', 'fil', 'hil']));
  });
}
