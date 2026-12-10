import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/guides/guides.dart';
import 'package:bagsak_ani/repositories/managed_repository.dart';
import 'package:bagsak_ani/screens/seller/managed_screen.dart';
import 'package:bagsak_ani/utils/image_picking.dart';
import 'package:bagsak_ani/widgets/managed_card.dart';

const _plans = [
  {'code': 'post', 'name': 'Post for me', 'fee': '299.00', 'monthly_changes': 30},
  {'code': 'run', 'name': 'Run my store', 'fee': '799.00', 'monthly_changes': null},
];

Map<String, dynamic> _status({bool enabled = true, Map<String, dynamic>? store, Map<String, dynamic>? charge, int waiting = 0}) => {
      'enabled': enabled,
      'plans': _plans,
      'consent_version': '2026-12-10',
      'store': store,
      'charge': charge,
      'payment_id': null,
      'pending_approvals': waiting,
    };

const _store = {'plan': 'post', 'plan_name': 'Post for me', 'consent_on': true, 'paused': false,
  'stop_at_month_end': false, 'manager': 'Ana Reyes', 'active': true};

class _Fake extends ManagedRepository {
  _Fake(this.s);
  Map<String, dynamic>? s;
  final calls = <String>[];
  List<Map<String, dynamic>> pending = [];
  String? sentNote;
  int sentPhotos = 0;

  @override
  Future<Map<String, dynamic>?> status() async => s;
  @override
  Future<Map<String, dynamic>> start(String plan) async {
    calls.add('start:$plan');
    s = _status(store: {..._store, 'plan': plan}, charge: {'month': '2026-12-01', 'plan': plan, 'amount': '299.00', 'status': 'owed'});
    return s!;
  }
  @override
  Future<Map<String, dynamic>> pause() async {
    calls.add('pause');
    s = _status(store: {..._store, 'consent_on': false, 'paused': true}, charge: s?['charge'] as Map<String, dynamic>?);
    return s!;
  }
  @override
  Future<List<Map<String, dynamic>>> approvals() async => pending;
  @override
  Future<List<Map<String, dynamic>>> activity() async => [
        {'id': 1, 'kind': 'product_changed', 'summary': 'Tomato: price 60.00 -> 66.00', 'by': 'Ana Reyes',
          'approved_by_you': false, 'at': '2026-12-10T08:00:00+08:00'},
      ];
  @override
  Future<List<Map<String, dynamic>>> access() async => [
        {'by': 'Ana Reyes', 'day': '2026-12-10', 'times': 3, 'first_at': '', 'last_at': '', 'last_opened': ''},
      ];
  @override
  Future<Map<String, dynamic>> decide(int id, bool ok) async {
    calls.add('${ok ? 'ok' : 'no'}:$id');
    pending = [];
    return {'id': id, 'status': ok ? 'approved' : 'declined', 'result': ''};
  }
  @override
  Future<void> send(String note, List<PickedImage> photos) async {
    sentNote = note;
    sentPhotos = photos.length;
  }
}

Widget _app(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
}

void main() {
  tearDown(() => managedServiceOn.value = false);

  testWidgets('switched off in BagsakAni: no card, no offer, no guide', (tester) async {
    await tester.pumpWidget(_app(ManagedCard(repository: _Fake(_status(enabled: false)))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('managed-card')), findsNothing);
    expect(GuideCatalog().all.any((g) => g.id == 'farmer_managed'), isFalse);
  });

  testWidgets('on: the card offers the plans and the guide appears', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(ManagedCard(repository: _Fake(_status()))));
    await tester.pumpAndSettle();
    expect(find.text('See the plans'), findsOneWidget);
    expect(GuideCatalog().all.any((g) => g.id == 'farmer_managed'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('he must tick the consent before Start, then is asked to pay the month', (tester) async {
    await _phone(tester);
    final repo = _Fake(_status());
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ManagedScreen(repository: repo),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('₱299'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('managed-start')));
    await tester.pump();
    expect(repo.calls, isEmpty, reason: 'no consent, no start');
    await tester.tap(find.byKey(const ValueKey('managed-plan-run')));
    await tester.tap(find.byKey(const ValueKey('managed-consent')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('managed-start')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['start:run']);
    expect(find.byKey(const ValueKey('managed-pay')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every change shows the staff name; big ones wait for his OK; pause is one tap', (tester) async {
    await _phone(tester);
    final repo = _Fake(_status(store: _store, charge: {'month': '2026-12-01', 'plan': 'post', 'amount': '299.00', 'status': 'paid'}))
      ..pending = [
        {'id': 5, 'kind': 'price_change', 'summary': 'Change the price of Tomato from P60.00 to P90.00 per kg',
          'by': 'Ana Reyes', 'status': 'pending', 'created_at': '2026-12-10T08:00:00+08:00'},
      ];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ManagedScreen(repository: repo, pickImage: () async => PickedImage(bytes: Uint8List(0), filename: 'a.jpg')),
    ));
    await tester.pumpAndSettle();
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.textContaining('Done by SmartPath (Ana Reyes) for you'), 300, scrollable: list);
    await tester.scrollUntilVisible(find.text('Ana Reyes: 3 times on 2026-12-10'), 300, scrollable: list);
    await tester.scrollUntilVisible(find.textContaining('P60.00 to P90.00'), -300, scrollable: list);
    await tester.tap(find.byKey(const ValueKey('managed-approve-5')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['ok:5']);
    expect(find.byKey(const ValueKey('managed-approval-5')), findsNothing);

    await tester.scrollUntilVisible(find.byKey(const ValueKey('managed-note')), -300, scrollable: list);
    await tester.enterText(find.byKey(const ValueKey('managed-note')), 'Okra 40 a kilo, 15 kg, picked today');
    await tester.ensureVisible(find.byKey(const ValueKey('managed-send')));
    await tester.tap(find.byKey(const ValueKey('managed-send')));
    await tester.pumpAndSettle();
    expect(repo.sentNote, 'Okra 40 a kilo, 15 kg, picked today');

    await tester.scrollUntilVisible(find.byKey(const ValueKey('managed-pause')), -300, scrollable: list);
    await tester.tap(find.byKey(const ValueKey('managed-pause')));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'pause');
    expect(find.text('Paused. SmartPath cannot open your store.'), findsOneWidget);
    expect(find.byKey(const ValueKey('managed-resume')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the card tells him what waits for his OK', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(ManagedCard(
        repository: _Fake(_status(store: _store, charge: {'month': '2026-12-01', 'plan': 'post', 'amount': '299.00', 'status': 'owed'}, waiting: 2)))));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for your OK: 2'), findsOneWidget);
    expect(find.textContaining('Pay ₱299'), findsOneWidget);
  });
}
