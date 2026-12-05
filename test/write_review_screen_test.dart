import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/models/address.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/review.dart';
import 'package:bagsak_ani/screens/reviews/write_review_screen.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_theme.dart';

Order _order() => Order(
      id: '4',
      items: const [],
      address: Address(
        id: '1',
        fullName: 'Review Buyer',
        phone: '+63 917 555 0123',
        province: 'Iloilo',
        city: 'Banate',
        barangay: 'Poblacion Norte',
        street: 'Purok 5',
        postalCode: '5010',
      ),
      paymentMethod: 'Cash on Delivery',
      subtotal: 100,
      shipping: 0,
      total: 100,
      status: OrderStatus.completed,
      sellerId: 2,
      sellerName: 'Rain or Shine Harvest',
    );

Map<String, dynamic> _savedReview(Map<String, dynamic> sent) => {
      'id': 12,
      'order_id': sent['order_id'],
      'order_number': '4',
      'buyer': {'id': 9, 'name': 'Review Buyer', 'profile_image': ''},
      'seller_id': sent['seller_id'],
      'seller_name': 'Rain or Shine Harvest',
      'rating': sent['rating'],
      'review_text': sent['review_text'] ?? '',
      'photos': const [],
      'is_editable': true,
      'created_at': '2026-10-05T10:30:00Z',
    };

/// Opens the review screen from a launcher page so Post review / Not now
/// have a real route to pop back to, and records what they pop with.
class _Launcher extends StatefulWidget {
  const _Launcher();

  @override
  State<_Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<_Launcher> {
  Object? result = 'not closed';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () async {
            final value = await Navigator.of(context).push<Review>(
              MaterialPageRoute(builder: (_) => WriteReviewScreen(order: _order())),
            );
            setState(() => result = value);
          },
          child: Text('open:$result'),
        ),
      ),
    );
  }
}

Future<void> _openScreen(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(home: _Launcher()));
  await tester.tap(find.textContaining('open:'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  group('Light and dark mode', mainLightDarkParity);

  testWidgets('shows the redesigned layout with the real shop name', (tester) async {
    await _openScreen(tester);

    expect(find.text('Write a review'), findsOneWidget);
    expect(find.text('How was your order?'), findsOneWidget);
    expect(find.text('Rain or Shine Harvest'), findsOneWidget);
    expect(find.byIcon(Icons.star_border_rounded), findsNWidgets(5));
    expect(find.text('Tap a star to rate'), findsOneWidget);
    expect(find.text('Your review (optional)'), findsOneWidget);
    expect(find.text('0 / $kMaxReviewTextLength'), findsOneWidget);
    expect(find.text('Add photos (optional)'), findsOneWidget);
    expect(find.text('Add photo'), findsOneWidget);
    expect(find.text('Tip: Add a photo to help others see your experience!'), findsOneWidget);
    expect(find.text('Post review'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
  });

  testWidgets('Post review without a rating asks for one and sends nothing', (tester) async {
    var requests = 0;
    await http.runWithClient(() async {
      await _openScreen(tester);
      await tester.ensureVisible(find.text('Post review'));
      await tester.tap(find.text('Post review'));
      await tester.pumpAndSettle();
    }, () => MockClient((_) async {
      requests++;
      return http.Response('{}', 500);
    }));

    expect(find.text('Please select a star rating before submitting.'), findsOneWidget);
    expect(requests, 0);
  });

  testWidgets('star, text and Post review go through the existing review API', (tester) async {
    http.Request? sent;

    await http.runWithClient(() async {
      await _openScreen(tester);

      await tester.tap(find.byIcon(Icons.star_border_rounded).at(4));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.star_rounded), findsNWidgets(5));
      expect(find.text(kRatingLabels[5]!), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Very fresh');
      await tester.pump();
      expect(find.text('10 / $kMaxReviewTextLength'), findsOneWidget);

      await tester.ensureVisible(find.text('Post review'));
      await tester.tap(find.text('Post review'));
      await tester.pumpAndSettle();
    }, () => MockClient((request) async {
      sent = request;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(jsonEncode({'review': _savedReview(body)}), 201);
    }));

    expect(sent, isNotNull);
    expect(sent!.method, 'POST');
    expect(sent!.url.path, '/api/reviews/');
    expect(jsonDecode(sent!.body), {
      'order_id': 4,
      'seller_id': 2,
      'rating': 5,
      'review_text': 'Very fresh',
    });
    // Popped back to the order with the saved review.
    expect(find.byType(WriteReviewScreen), findsNothing);
    expect(find.textContaining('Instance of'), findsOneWidget);
  });

  testWidgets('Not now closes the screen without posting', (tester) async {
    await _openScreen(tester);

    await tester.ensureVisible(find.text('Not now'));
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();

    expect(find.byType(WriteReviewScreen), findsNothing);
    expect(find.text('open:null'), findsOneWidget);
  });
}

/// Every box on the review screen as "type@position size", in paint order.
List<String> _layoutOf(WidgetTester tester) {
  final boxes = <String>[];
  void visit(RenderObject node) {
    if (node is RenderBox && node.hasSize) {
      final at = node.localToGlobal(Offset.zero);
      boxes.add('${node.runtimeType}@(${at.dx.toStringAsFixed(1)},${at.dy.toStringAsFixed(1)}) '
          '${node.size.width.toStringAsFixed(1)}x${node.size.height.toStringAsFixed(1)}');
    }
    node.visitChildren(visit);
  }

  visit(tester.renderObject(find.byType(WriteReviewScreen)));
  return boxes;
}

/// Renders the screen the way the app does (theme + comfort text) in one
/// palette, drives it into [state], and returns its layout.
Future<List<String>> _layoutIn(
  WidgetTester tester, {
  required AppPalette palette,
  required String state,
}) async {
  AppColors.usePalette(palette);
  final dark = palette.brightness == Brightness.dark;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    builder: (context, app) => AppTheme.comfortText(context, app ?? const SizedBox.shrink()),
    home: WriteReviewScreen(order: _order()),
  ));
  await tester.pumpAndSettle();

  if (state == 'rated') {
    await tester.tap(find.byIcon(Icons.star_border_rounded).at(3));
    await tester.enterText(find.byType(TextField), 'Very fresh');
    await tester.pumpAndSettle();
  } else if (state == 'missing rating') {
    await tester.ensureVisible(find.text('Post review'));
    await tester.tap(find.text('Post review'));
    await tester.pumpAndSettle();
  }
  return _layoutOf(tester);
}

void mainLightDarkParity() {
  for (final width in [320.0, 360.0, 412.0]) {
    for (final state in ['empty', 'rated', 'missing rating']) {
      testWidgets('light and dark share one layout at ${width.toInt()}dp ($state)', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        addTearDown(() => AppColors.usePalette(AppPalette.light));

        final light = await _layoutIn(tester, palette: AppPalette.light, state: state);
        final dark = await _layoutIn(tester, palette: AppPalette.dark, state: state);

        expect(dark, isNotEmpty);
        expect(dark, orderedEquals(light));
      });
    }
  }
}
