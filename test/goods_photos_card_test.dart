import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/widgets/goods_photos_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalization.supportedLocales,
      localizationsDelegates: AppLocalization.delegates,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  test('parses both photos, a missing one, and the service-down flag', () {
    final list = DeliveryGoodsPhotos.listFromJson({
      'deliveries': [
        {
          'pickup': {'url': 'https://x/p.jpg', 'at': '2026-12-09T06:14:00Z'},
          'handover': null,
          'expires_at': '2026-12-09T06:30:00Z',
          'available': true,
        },
        {'pickup': null, 'handover': null, 'available': false},
      ],
    });
    expect(list.length, 2);
    expect(list[0].pickup!.url, 'https://x/p.jpg');
    expect(list[0].pickup!.at, DateTime.utc(2026, 12, 9, 6, 14));
    expect(list[0].handover, isNull);
    expect(list[1].available, isFalse);
    expect(DeliveryGoodsPhotos.listFromJson(null), isEmpty);
  });

  testWidgets('hidden when the order has no delivery', (tester) async {
    await tester.pumpWidget(_app(GoodsPhotosCard(orderId: 1, load: (_) async => const [])));
    await tester.pump();
    expect(find.text(l10n.goodsPhotosTitle), findsNothing);
  });

  testWidgets('shows the pickup time and waits for the hand-over photo', (tester) async {
    final at = DateTime.now();
    await tester.pumpWidget(_app(GoodsPhotosCard(
      orderId: 1,
      load: (_) async => [
        DeliveryGoodsPhotos(
          pickup: GoodsPhoto(url: 'https://x/p.jpg', at: at),
          expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        ),
      ],
    )));
    await tester.pump();
    expect(find.text(l10n.goodsPhotosTitle), findsOneWidget);
    expect(find.textContaining('Picked up '), findsOneWidget);
    expect(find.text(l10n.goodsHandoverPhotoWaiting), findsOneWidget);
  });

  testWidgets('says so when photos cannot load now', (tester) async {
    await tester.pumpWidget(_app(GoodsPhotosCard(
      orderId: 1,
      load: (_) async => const [DeliveryGoodsPhotos(available: false)],
    )));
    await tester.pump();
    expect(find.text(l10n.goodsPhotosNotNow), findsOneWidget);
  });

  testWidgets('no pickup photo: only the hand-over line, never "pickup photo: not yet"', (tester) async {
    await tester.pumpWidget(_app(GoodsPhotosCard(
      orderId: 1,
      load: (_) async => [DeliveryGoodsPhotos(expiresAt: DateTime.now().add(const Duration(minutes: 10)))],
    )));
    await tester.pump();
    expect(find.text(l10n.goodsPickupPhotoWaiting), findsNothing);
    expect(find.text(l10n.goodsHandoverPhotoWaiting), findsOneWidget);
    expect(find.text('The rider takes a photo when handing over your goods.'), findsOneWidget);
  });
}
