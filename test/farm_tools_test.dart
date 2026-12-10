// Farm tools (owner 2026-12-10): walk-in sale, stock history, money book.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/generated/app_localizations.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/models/product_variant.dart';
import 'package:bagsak_ani/repositories/farm_tools_repository.dart';
import 'package:bagsak_ani/screens/seller/farm_tools_screens.dart';

class FakeFarmTools extends FarmToolsRepository {
  final sold = <List<Map<String, dynamic>>>[];
  final adjusted = <Map<String, dynamic>>[];
  StockSheet sheet = StockSheet.fromJson({
    'product_id': 7,
    'product_name': 'Tomato',
    'unit': 'kg',
    'quantity': '10.00',
    'variants': [],
    'history': [
      {'id': 3, 'at': '2026-12-10T01:00:00Z', 'change': '-2.00', 'after': '10.00', 'reason': 'walk_in',
       'walk_in_number': 'W261210-AB12', 'unit': 'kg', 'by': 'farmer'},
      {'id': 2, 'at': '2026-12-09T01:00:00Z', 'change': '-3.00', 'after': '12.00', 'reason': 'spoiled',
       'note': 'bruised', 'unit': 'kg', 'by': 'farmer'},
      {'id': 1, 'at': '2026-12-08T01:00:00Z', 'change': '-1.00', 'after': '15.00', 'reason': 'order',
       'order_number': 'BA-1001', 'unit': 'kg', 'by': 'bagsakani'},
    ],
  });
  MoneyBook book = MoneyBook.fromJson({
    'month': '2026-12',
    'online_sales': '1000.00',
    'online_orders': 2,
    'walk_in_sales': '300.00',
    'walk_in_count': 1,
    'bagsakani_fees': '100.00',
    'delivery_seat': '300.00',
    'expenses': '200.00',
    'profit': '700.00',
    'expenses_by_category': [],
  });
  List<ExpenseRow> rows = [
    ExpenseRow.fromJson({'id': 1, 'category': 'seeds', 'amount': '150.00', 'spent_on': '2026-12-05', 'note': 'Diamante'}),
  ];

  @override
  Future<WalkInSale> sell(List<Map<String, dynamic>> lines, {String buyerName = ''}) async {
    sold.add(lines);
    return WalkInSale.fromJson({
      'id': 1,
      'number': 'W261210-AB12',
      'total': '132.00',
      'receipt_text': 'BagsakAni walk-in receipt\nTomato: 2 kg x P66 = P132\nTotal: P132',
      'lines': [],
    });
  }

  @override
  Future<List<WalkInSale>> walkIns({String? month}) async => const [];

  @override
  Future<StockSheet> stock(int productId, {int? variantId}) async => sheet;

  @override
  Future<StockChangeRow> adjust(int productId,
      {required String action, required double quantity, int? variantId, String note = ''}) async {
    adjusted.add({'action': action, 'quantity': quantity, 'note': note});
    return StockChangeRow.fromJson({'id': 9, 'change': '$quantity', 'after': '15', 'reason': 'added'});
  }

  @override
  Future<MoneyBook> moneyBook({String? month}) async => book;

  @override
  Future<List<ExpenseRow>> expenses({String? month}) async => rows;
}

Product tomato() => Product(
      id: 7,
      name: 'Tomato',
      seller: 'Tiwi Farm',
      sellerName: 'Tiwi Farm',
      price: 66,
      category: 'Vegetables',
      unit: 'kg',
      image: '',
      quantity: 10,
      availableQuantityRaw: 10,
    );

Product eggs() => Product(
      id: 8,
      name: 'Eggs',
      seller: 'Tiwi Farm',
      sellerName: 'Tiwi Farm',
      price: 8,
      category: 'Eggs',
      unit: 'pc',
      image: '',
      quantity: 0,
      variants: const [ProductVariant(id: 81, size: 'Large', stock: 30, price: 9)],
    );

Product soldOut() => Product(
      id: 9,
      name: 'Okra',
      seller: 'Tiwi Farm',
      sellerName: 'Tiwi Farm',
      price: 40,
      category: 'Vegetables',
      unit: 'kg',
      image: '',
      quantity: 0,
      availableQuantityRaw: 0,
    );

Widget app(Widget child, {double scale = 1}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, c) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: c!,
      ),
      home: child,
    );

Future<void> phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360 * 3, 760 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('walk-in sale: pick, record, receipt; sold-out posts are not offered', (tester) async {
    await phone(tester);
    final repo = FakeFarmTools();
    final launched = <Uri>[];
    await tester.pumpWidget(app(WalkInSaleScreen(
      repository: repo,
      loadProducts: () async => [tomato(), eggs(), soldOut()],
      launch: (u) async {
        launched.add(u);
        return true;
      },
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('walkin-product-7')), findsOneWidget);
    expect(find.byKey(const Key('walkin-product-8')), findsOneWidget, reason: 'an option with stock counts');
    expect(find.byKey(const Key('walkin-product-9')), findsNothing, reason: 'sold out is not offered');
    expect(find.text('No BagsakAni fee on walk-in sales.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('walkin-product-7')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('walkin-qty')), '20');
    await tester.tap(find.byKey(const Key('walkin-add-line')));
    await tester.pumpAndSettle();
    expect(find.text('Only 10 kg left'), findsOneWidget, reason: 'never more than the stock');
    await tester.enterText(find.byKey(const Key('walkin-qty')), '2');
    await tester.tap(find.byKey(const Key('walkin-add-line')));
    await tester.pumpAndSettle();
    expect(find.text('Total ₱132'), findsOneWidget);

    await tester.tap(find.byKey(const Key('walkin-record')));
    await tester.pumpAndSettle();
    expect(repo.sold.single.single['product_id'], 7);
    expect(repo.sold.single.single['quantity'], '2.0');
    expect(find.textContaining('Total: P132'), findsOneWidget);
    await tester.tap(find.text('Send by text'));
    await tester.pumpAndSettle();
    expect(launched.single.scheme, 'sms');
    expect(tester.takeException(), isNull);
  });

  testWidgets('stock history: plain reasons, who, and the Add stock button', (tester) async {
    await phone(tester);
    final repo = FakeFarmTools();
    await tester.pumpWidget(app(StockHistoryScreen(productId: 7, repository: repo)));
    await tester.pumpAndSettle();
    expect(find.text('In stock now: 10 kg'), findsOneWidget);
    expect(find.text('Walk-in sale W261210-AB12'), findsOneWidget);
    expect(find.text('Spoiled or damaged'), findsOneWidget);
    expect(find.text('Online order BA-1001'), findsOneWidget);
    expect(find.text('"bruised"'), findsOneWidget);

    await tester.tap(find.byKey(const Key('stock-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stock-qty')), '5');
    await tester.tap(find.byKey(const Key('stock-save')));
    await tester.pumpAndSettle();
    expect(repo.adjusted.single, {'action': 'add', 'quantity': 5.0, 'note': ''});

    await tester.tap(find.byKey(const Key('stock-correct')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('stock-qty')), '11');
    await tester.tap(find.byKey(const Key('stock-save')));
    await tester.pumpAndSettle();
    expect(repo.adjusted.length, 1, reason: 'correcting the count needs a note');
    expect(find.text('Why? (for example: counted again)'), findsWidgets);
  });

  testWidgets('money book: the month in plain lines, profit or loss', (tester) async {
    await phone(tester);
    final repo = FakeFarmTools();
    await tester.pumpWidget(app(MoneyBookScreen(repository: repo, now: DateTime(2026, 12, 10))));
    await tester.pumpAndSettle();
    expect(find.text('Online sales (2 orders)'), findsOneWidget);
    expect(find.text('Walk-in sales (1)'), findsOneWidget);
    expect(find.text('- ₱100'), findsOneWidget);
    expect(find.text('Profit'), findsOneWidget);
    expect(find.text('₱700'), findsOneWidget);
    expect(find.text('Seeds and seedlings'), findsOneWidget);

    repo.book = MoneyBook.fromJson({'month': '2026-12', 'profit': '-250.00'});
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text('Loss'), findsOneWidget);
    expect(find.text('₱250'), findsOneWidget);
  });

  for (final scale in [1.0, 1.75]) {
    testWidgets('farm tools fit a 360px phone at ${scale}x text', (tester) async {
      await phone(tester);
      final repo = FakeFarmTools();
      for (final screen in <Widget>[
        WalkInSaleScreen(repository: repo, loadProducts: () async => [tomato(), eggs()]),
        StockHistoryScreen(productId: 7, repository: repo),
        MoneyBookScreen(repository: repo, now: DateTime(2026, 12, 10)),
      ]) {
        await tester.pumpWidget(app(screen, scale: scale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '${screen.runtimeType} at ${scale}x');
      }
    });
  }
}
