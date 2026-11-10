import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/widgets/anita_avatar.dart';
import 'package:bagsak_ani/widgets/bagsakani_logo.dart';

/// Anita AI and the official logo: every pose and the logo ship as files,
/// are declared in pubspec.yaml, and render without errors.
void main() {
  test('every Anita pose and the logo exist as PNG files', () {
    final paths = [
      for (final e in AnitaExpression.values) e.assetPath,
      BagsakAniLogo.assetPath,
    ];
    for (final path in paths) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: '$path is missing');
      // PNG signature: keeps transparency (a JPEG renamed .png would not).
      expect(file.readAsBytesSync().take(4).toList(), [0x89, 0x50, 0x4E, 0x47], reason: '$path is not a PNG');
    }
  });

  test('pubspec declares the branding and Anita folders', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('- assets/images/branding/'));
    expect(pubspec, contains('- assets/images/anita_ai/'));
  });

  testWidgets('AnitaAvatar renders every pose, round and full', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Wrap(children: [
          for (final e in AnitaExpression.values) AnitaAvatar(expression: e, size: 48),
          const AnitaAvatar(circular: true, size: 40),
          const BagsakAniLogo(height: 80),
        ]),
      ),
    ));
    await tester.pump();
    expect(find.byType(AnitaAvatar), findsNWidgets(AnitaExpression.values.length + 1));
    expect(tester.takeException(), isNull);
  });
}
