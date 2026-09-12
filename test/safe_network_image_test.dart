import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/utils/media_url.dart';
import 'package:bagsak_ani/widgets/safe_network_image.dart';

/// Guards the fix for "Invalid argument(s): No host specified in URI" on the
/// order screens. The widget test harness fakes out HTTP, so the real
/// protection has to be asserted here: nothing unloadable may ever reach
/// [Image.network] in the first place.
void main() {
  group('resolveMediaUrl rejects everything Image.network cannot load', () {
    for (final unusable in <String?>[null, '', '   ', 'null', 'false']) {
      test('${unusable == null ? 'null' : '"$unusable"'} resolves to empty',
          () {
        expect(resolveMediaUrl(unusable), isEmpty);
      });
    }

    test('a scheme with no host resolves to empty', () {
      expect(resolveMediaUrl('https://'), isEmpty);
    });

    test('an absolute URL is passed through untouched', () {
      const url = 'https://project.supabase.co/storage/v1/object/public/a.jpg';
      expect(resolveMediaUrl(url), url);
    });

    test('a relative backend media path is absolutised', () {
      expect(
        resolveMediaUrl('/media/products/kalabasa.jpg'),
        '${ApiService.baseUrl}/media/products/kalabasa.jpg',
      );
    });
  });

  group('SafeNetworkImage', () {
    Future<void> pump(WidgetTester tester, String? source) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SafeNetworkImage(source: source, width: 48, height: 48),
          ),
        ),
      );
    }

    testWidgets('renders a placeholder instead of a network image when the '
        'source is unusable', (tester) async {
      for (final unusable in <String?>[null, '', '   ', 'null', 'https://']) {
        await pump(tester, unusable);
        expect(tester.takeException(), isNull);
        expect(find.byType(Image), findsNothing);
        expect(find.byIcon(Icons.image_outlined), findsOneWidget);
      }
    });

    testWidgets('renders a network image when the source is usable',
        (tester) async {
      await pump(tester, 'https://example.test/corn.jpg');
      // The load itself fails offline; errorBuilder keeps that off the screen.
      expect(find.byType(Image), findsOneWidget);
    });
  });
}
