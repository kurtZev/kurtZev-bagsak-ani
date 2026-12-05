import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/home/categories_screen.dart';

/// Five categories, only "Vegetables" (id 1) has products.
final List<Map<String, dynamic>> _categories = [
  for (final (id, name) in [
    (1, 'Vegetables'),
    (2, 'Fruits'),
    (3, 'Fish'),
    (4, 'Meat'),
    (5, 'Grains'),
  ])
    {'id': id, 'name': name, 'description': '', 'image': null, 'is_active': true},
];

final List<Map<String, dynamic>> _vegetableProducts = [
  for (final name in ['Talong', 'Okra'])
    {
      'id': name.hashCode,
      'name': name,
      'price': '40.00',
      'quantity': '10.00',
      'unit': 'kg',
      'image': null,
      'is_available': true,
      'category': {'id': 1, 'name': 'Vegetables', 'image': null},
      'seller': {'id': 1, 'shop_name': 'Nuevo Farm', 'address': 'Barotac Nuevo'},
    },
];

/// Serves the categories/products API the way the Django backend does.
class _FakeApi extends HttpOverrides {
  int categoryRequests = 0;

  Object respond(Uri url) {
    if (url.path == '/api/categories/') {
      categoryRequests++;
      return _categories;
    }
    if (url.path == '/api/products/') {
      final category = url.queryParameters['category'];
      if (category == null || category == '1') return _vegetableProducts;
      return <Object>[];
    }
    return <String, Object>{};
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient(this);
}

class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this.api);

  final _FakeApi api;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(utf8.encode(jsonEncode(api.respond(url))));

  @override
  void close({bool force = false}) {}
}

class _FakeHttpClientRequest extends Fake implements HttpClientRequest {
  _FakeHttpClientRequest(this.body);

  final List<int> body;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  int contentLength = -1;

  @override
  bool persistentConnection = true;

  @override
  Future addStream(Stream<List<int>> stream) => stream.drain<void>();

  @override
  Future<HttpClientResponse> close() async => _FakeHttpClientResponse(body);
}

class _FakeHttpHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void forEach(void Function(String name, List<String> values) action) {
    action('content-type', ['application/json']);
  }
}

class _FakeHttpClientResponse extends Fake implements HttpClientResponse {
  _FakeHttpClientResponse(this.body);

  final List<int> body;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => body.length;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  bool get persistentConnection => true;

  @override
  String get reasonPhrase => 'OK';

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(body).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

Future<void> _pumpCategories(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(412, 900);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: CategoriesScreen()),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Finder _chip(String label) => find.widgetWithText(GestureDetector, label);

void main() {
  late _FakeApi api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _FakeApi();
    HttpOverrides.global = api;
  });

  tearDown(() => HttpOverrides.global = null);

  testWidgets('shows every category, including ones with no products', (tester) async {
    await _pumpCategories(tester);

    for (final label in ['All', 'Vegetables', 'Fruits', 'Fish', 'Meat', 'Grains']) {
      expect(_chip(label), findsOneWidget, reason: label);
    }
    expect(find.text('Talong'), findsOneWidget);
  });

  testWidgets('category with products lists them; empty category keeps chips and shows empty state',
      (tester) async {
    await _pumpCategories(tester);

    await tester.tap(_chip('Vegetables'));
    await _settle(tester);
    expect(find.text('Talong'), findsOneWidget);
    expect(find.text('Okra'), findsOneWidget);

    await tester.tap(_chip('Fish'));
    await _settle(tester);
    expect(find.text('Talong'), findsNothing);
    expect(find.text('No products available in Fish'), findsOneWidget);
    for (final label in ['Vegetables', 'Fruits', 'Fish', 'Meat', 'Grains']) {
      expect(_chip(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('reopening the page still shows every category', (tester) async {
    await _pumpCategories(tester);
    await tester.pumpWidget(const SizedBox());
    await _pumpCategories(tester);

    expect(api.categoryRequests, 2);
    for (final label in ['Vegetables', 'Fruits', 'Fish', 'Meat', 'Grains']) {
      expect(_chip(label), findsOneWidget, reason: label);
    }
  });
}
