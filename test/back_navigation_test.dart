import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/stores/nearby_stores_screen.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'responsive_overflow_test.dart'
    show hostApp, installFakeImageHttp, kLongProfile;

void main() {
  installFakeImageHttp();

  setUp(() {
    authProvider.debugSeedUserData(kLongProfile, mode: 'buyer');
  });

  testWidgets('system Back on the Map tab returns to Home instead of closing the app',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(412, 860);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(hostApp(const HomeScreen()));
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byKey(const ValueKey('buyer-nav-Map')));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(NearbyStoresScreen), findsOneWidget);

    // The Android Back button / gesture.
    final handled = await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));

    expect(handled, isTrue, reason: 'Back must be handled, not close the app');
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(NearbyStoresScreen), findsNothing);
  });
}
