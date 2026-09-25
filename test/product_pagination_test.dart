import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/models/paginated.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/product_service.dart';

/// Serves a catalogue one page at a time, the way the Django endpoint does,
/// and records what was asked for.
class FakePagingApi implements ApiService {
  /// Every product id in the fake catalogue, in server order.
  final List<int> catalogue;
  final int pageSize;

  /// Query params of each GET, in order — lets a test assert that the client
  /// actually walked the pages instead of refetching page 1.
  final List<Map<String, dynamic>> requests = [];

  /// When set, a GET for this page number throws instead of answering.
  int? failOnPage;

  /// Answer with a bare JSON array instead of the page envelope, as the
  /// endpoints that opted out of pagination still do.
  bool unpaginated = false;

  FakePagingApi({required this.catalogue, this.pageSize = 20});

  static Map<String, dynamic> _row(int id) => {
        'id': id,
        'name': 'Product $id',
        'price': '10.00',
        'quantity': '5.00',
        'unit': 'kg',
        'is_available': true,
      };

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    final params = queryParams ?? const <String, dynamic>{};
    requests.add(Map<String, dynamic>.from(params));

    final page = int.tryParse('${params['page'] ?? 1}') ?? 1;
    if (failOnPage == page) {
      throw NetworkException('simulated failure on page $page');
    }

    if (unpaginated) {
      return catalogue.map(_row).toList();
    }

    final size = int.tryParse('${params['page_size'] ?? pageSize}') ?? pageSize;
    final start = (page - 1) * size;
    final slice =
        start >= catalogue.length ? <int>[] : catalogue.skip(start).take(size);
    final isLast = start + size >= catalogue.length;

    return {
      'count': catalogue.length,
      'next': isLast ? null : 'https://api.example/api/products/?page=${page + 1}',
      'previous': page > 1 ? 'https://api.example/api/products/' : null,
      'results': slice.map(_row).toList(),
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('PaginatedResult.fromResponse', () {
    Product parse(Map<String, dynamic> json) => Product.fromJson(json);

    test('reads the DRF page envelope', () {
      final result = PaginatedResult.fromResponse({
        'count': 137,
        'next': 'https://api.example/api/products/?page=2',
        'previous': null,
        'results': [FakePagingApi._row(1), FakePagingApi._row(2)],
      }, parse);

      expect(result.items.length, 2);
      expect(result.totalCount, 137);
      expect(result.hasMore, isTrue);
      expect(result.nextPage, 2);
    });

    test('a null next means the last page', () {
      final result = PaginatedResult.fromResponse({
        'count': 2,
        'next': null,
        'previous': null,
        'results': [FakePagingApi._row(1)],
      }, parse, page: 7);

      expect(result.hasMore, isFalse);
      expect(result.nextPage, isNull);
      expect(result.page, 7);
    });

    test('a bare array is one complete page', () {
      // The category list and the featured row are deliberately unpaginated;
      // a screen written against PaginatedResult must still work with them.
      final result = PaginatedResult.fromResponse(
        [FakePagingApi._row(1), FakePagingApi._row(2), FakePagingApi._row(3)],
        parse,
      );

      expect(result.items.length, 3);
      expect(result.totalCount, 3);
      expect(result.hasMore, isFalse);
    });

    test('an unrecognised body is an empty final page, not a crash', () {
      final result = PaginatedResult.fromResponse({'detail': 'nope'}, parse);

      expect(result.items, isEmpty);
      expect(result.hasMore, isFalse);
    });
  });

  group('ProductService.getProducts paging', () {
    test('returns the first page and reports that more exist', () async {
      final api = FakePagingApi(catalogue: List.generate(45, (i) => i + 1));
      final service = ProductService.withApi(api);

      final page = await service.getProducts();

      expect(page.items.length, 20);
      expect(page.items.first.id, 1);
      expect(page.totalCount, 45);
      expect(page.hasMore, isTrue);
      expect(page.nextPage, 2);
      // Page 1 is the default and is not sent as a query param.
      expect(api.requests.single.containsKey('page'), isFalse);
    });

    test('requests the page it was asked for', () async {
      final api = FakePagingApi(catalogue: List.generate(45, (i) => i + 1));
      final service = ProductService.withApi(api);

      final page = await service.getProducts(page: 3);

      expect(api.requests.single['page'], 3);
      expect(page.page, 3);
      expect(page.items.first.id, 41);
      expect(page.hasMore, isFalse);
    });

    test('paging through the catalogue yields every product exactly once',
        () async {
      final api = FakePagingApi(catalogue: List.generate(45, (i) => i + 1));
      final service = ProductService.withApi(api);

      final seen = <int>[];
      var page = await service.getProducts();
      seen.addAll(page.items.map((p) => p.id));
      while (page.hasMore) {
        page = await service.getProducts(page: page.nextPage!);
        seen.addAll(page.items.map((p) => p.id));
      }

      expect(seen.length, 45);
      expect(seen.toSet().length, 45);
      expect(seen, List.generate(45, (i) => i + 1));
    });

    test('keeps the filters alongside the page number', () async {
      final api = FakePagingApi(catalogue: List.generate(45, (i) => i + 1));
      final service = ProductService.withApi(api);

      await service.getProducts(search: 'tomato', categoryId: 4, page: 2);

      final sent = api.requests.single;
      expect(sent['page'], 2);
      expect(sent['search'], 'tomato');
      expect(sent['category'], 4);
    });

    test('an unpaginated response is handled as a single complete page',
        () async {
      final api = FakePagingApi(catalogue: List.generate(7, (i) => i + 1))
        ..unpaginated = true;
      final service = ProductService.withApi(api);

      final page = await service.getProducts();

      expect(page.items.length, 7);
      expect(page.hasMore, isFalse);
    });
  });

  group('ProductService bounded lists follow every page', () {
    test('getMyProducts returns the seller inventory beyond the first page',
        () async {
      // A Premium seller may hold 100 listings; the dashboard shows them all.
      final api = FakePagingApi(catalogue: List.generate(100, (i) => i + 1));
      final service = ProductService.withApi(api);

      final products = await service.getMyProducts();

      expect(products.length, 100);
      expect(products.map((p) => p.id).toSet().length, 100);
      // One round-trip, not five: the walk asks for the largest page the
      // server allows, which matters on a cold Render instance.
      expect(api.requests.length, 1);
      expect(api.requests.single['page_size'], 100);
    });

    test('still walks on when one max-size page is not enough', () async {
      final api = FakePagingApi(catalogue: List.generate(250, (i) => i + 1));
      final service = ProductService.withApi(api);

      final products = await service.getMyProducts();

      expect(products.length, 250);
      expect(products.map((p) => p.id).toSet().length, 250);
      expect(api.requests.length, 3);
    });

    test('getFavorites follows pages too', () async {
      final api = FakePagingApi(catalogue: List.generate(35, (i) => i + 1));
      final service = ProductService.withApi(api);

      final favorites = await service.getFavorites();

      expect(favorites.length, 35);
    });

    test('getFavorites answers empty rather than throwing when the API fails',
        () async {
      final api = FakePagingApi(catalogue: List.generate(35, (i) => i + 1))
        ..failOnPage = 1;
      final service = ProductService.withApi(api);

      expect(await service.getFavorites(), isEmpty);
    });

    test('a mid-walk failure propagates instead of returning a partial list',
        () async {
      // getMyProducts backs the seller dashboard; silently returning 100 of
      // 250 listings would read as "the rest were deleted". The catalogue is
      // larger than one max-size page so the walk really reaches page 2.
      final api = FakePagingApi(catalogue: List.generate(250, (i) => i + 1))
        ..failOnPage = 2;
      final service = ProductService.withApi(api);

      expect(service.getMyProducts(), throwsA(isA<ApiException>()));
    });

    test('the page walk stops even if the server never reports a last page',
        () async {
      // `next` always set would otherwise spin forever.
      final api = _EndlessApi();
      final service = ProductService.withApi(api);

      final products = await service.getMyProducts();

      expect(api.calls, lessThanOrEqualTo(10));
      expect(products, isNotEmpty);
    });
  });
}

/// Always claims another page exists.
class _EndlessApi implements ApiService {
  int calls = 0;

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    calls++;
    return {
      'count': 1000000,
      'next': 'https://api.example/api/products/mine/?page=${calls + 1}',
      'previous': null,
      'results': [FakePagingApi._row(calls)],
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
