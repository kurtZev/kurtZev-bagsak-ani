import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/screens/seller/assisted_store_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApi extends Fake implements ApiService {
  final calls = <String>[];
  Map<String, dynamic> _store(String status) => {
        'code': 'K7MQ2XPA', 'status': status, 'shop_name': 'Lito Gulayan', 'farmer_name': 'Lito Garcia',
        'town': 'Dingle, Iloilo',
        'products': [
          {'name': 'Kangkong', 'unit': 'bundle', 'price': '30.00', 'quantity': '20.00'},
        ],
      };

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    calls.add('GET $endpoint');
    return _store('STARTED');
  }

  @override
  Future<dynamic> post(String endpoint, {dynamic body, Duration timeout = const Duration(seconds: 15)}) async {
    calls.add('POST $endpoint');
    return _store('CONFIRMED');
  }
}

void main() {
  testWidgets('farmer opens the code, checks the store, and confirms it', (tester) async {
    final api = _FakeApi();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalization.supportedLocales,
      localizationsDelegates: AppLocalization.delegates,
      home: AssistedStoreScreen(api: api),
    ));
    await tester.enterText(find.byKey(const ValueKey('assisted-code')), 'k7mq2xpa');
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Lito Gulayan'), findsOneWidget);
    expect(find.textContaining('Kangkong'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('assisted-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('assisted-done')), findsOneWidget);
    expect(api.calls, ['GET /api/producers/assisted/K7MQ2XPA/', 'POST /api/producers/assisted/K7MQ2XPA/confirm/']);
  });
}
