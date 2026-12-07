import 'dart:convert';
import 'dart:math';

// `Category` here is this app's model, not foundation's diagnostics annotation.
import 'package:flutter/foundation.dart' hide Category;

import '../models/buyer_requirements.dart';
import '../models/freshness_check_result.dart';
import '../models/geo_point.dart';
import '../models/paginated.dart';
import '../models/product.dart';
import '../models/category.dart';
import '../models/seller.dart';
import '../utils/image_picking.dart';
import '../utils/scan_debug_log.dart';
import 'api_service.dart';
import 'home_feed_cache.dart';
import 'viewed_product_cache.dart';
import 'package:bagsak_ani/localization/l10n.dart';

class ProductService {
  static final ProductService _instance = ProductService._internal();
  factory ProductService() => _instance;
  ProductService._internal() : _api = ApiService();

  /// A service talking to a stand-in API, for tests. Follows the same shape
  /// as [SubscriptionService.withApi].
  ProductService.withApi(ApiService api) : _api = api;

  final ApiService _api;

  // Idempotency keys of freshness scans that were sent but never answered
  // (timeout, dropped connection). Retrying the same photo or product reuses
  // its key, so a scan the server already finished is returned again instead
  // of being charged twice. Any answer from the server clears the key.
  final Map<String, String> _unansweredScanKeys = {};

  /// Scan retry keys belong to the account that sent them.
  /// The saved home feed goes too: it may carry this account's follow state.
  void resetForSignOut() {
    _unansweredScanKeys.clear();
    HomeFeedCache.clear();
    ViewedProductCache.clear();
  }
  static final Random _keyRandom = Random.secure();

  String _scanKey(String identity) => _unansweredScanKeys.putIfAbsent(
        identity,
        () => List.generate(16, (_) => _keyRandom.nextInt(256).toRadixString(16).padLeft(2, '0')).join(),
      );

  /// Cheap identity for a picked photo (the server binds keys to the exact bytes).
  static String _photoIdentity(Uint8List bytes) {
    var sample = 0;
    for (var i = 0; i < bytes.length; i += 509) {
      sample = (sample * 31 + bytes[i]) & 0x3fffffff;
    }
    return 'photo:${bytes.length}:$sample';
  }

  /// Runs a scan request, keeping its key only while no answer arrived.
  Future<dynamic> _keyedScan(String identity, Future<dynamic> Function(String key) send) async {
    final key = _scanKey(identity);
    try {
      final response = await send(key);
      _unansweredScanKeys.remove(identity);
      return response;
    } on ApiException catch (e) {
      if (e.statusCode != null) _unansweredScanKeys.remove(identity);
      rethrow;
    }
  }

  /// GET /api/products/
  /// Retrieves one page of products with optional search, category, seller,
  /// price, and availability filters.
  ///
  /// The catalogue is paged server-side: [page] is 1-based and the result
  /// reports whether another page exists. Callers that render a scrolling
  /// list should append [PaginatedResult.items] and request
  /// [PaginatedResult.nextPage] when the user reaches the end, rather than
  /// assuming the first page is the whole marketplace.
  Future<PaginatedResult<Product>> getProducts({
    String? search,
    int? categoryId,
    int? sellerId,
    double? minPrice,
    double? maxPrice,
    bool? isAvailable,
    String? ordering,
    bool feed = false,
    double? lat,
    double? lon,
    String? municipality,
    bool nearMe = false,
    // What the buyer needs. Sent only with the ranked feed, which puts
    // products meeting every stated requirement first inside each distance
    // tier and reports Product.requirementMatch.
    BuyerRequirements? requirements,
    int page = 1,
    int? pageSize,
    // Saves page 1 for HomeFeedCache. Only the home screen's unfiltered
    // feed sets it.
    bool cacheForHome = false,
  }) async {
    final queryParams = <String, dynamic>{};
    if (page > 1) {
      queryParams['page'] = page;
    }
    if (pageSize != null && pageSize > 0) {
      queryParams['page_size'] = pageSize;
    }
    if (feed || nearMe) {
      queryParams['feed'] = 'true';
      if (nearMe) queryParams['near_me'] = 'true';
      if (lat != null) queryParams['lat'] = lat.toString();
      if (lon != null) queryParams['lon'] = lon.toString();
      if (requirements != null) queryParams.addAll(requirements.toQueryParams());
    }
    if (municipality != null &&
        municipality.isNotEmpty &&
        municipality != 'All' &&
        municipality != 'All 4th District') {
      queryParams['municipality'] = municipality;
    }
    if (search != null && search.trim().isNotEmpty) {
      queryParams['search'] = search.trim();
    }
    if (categoryId != null && categoryId > 0) {
      queryParams['category'] = categoryId;
    }
    if (sellerId != null && sellerId > 0) {
      queryParams['seller'] = sellerId;
    }
    if (minPrice != null && minPrice >= 0) {
      queryParams['min_price'] = minPrice;
    }
    if (maxPrice != null && maxPrice > 0) {
      queryParams['max_price'] = maxPrice;
    }
    if (isAvailable != null) {
      queryParams['is_available'] = isAvailable;
    }
    if (ordering != null && ordering.isNotEmpty) {
      queryParams['ordering'] = ordering;
    }

    final response = await _api.get('/api/products/', queryParams: queryParams);
    final result = PaginatedResult.fromResponse(response, Product.fromJson, page: page);
    if (cacheForHome && page == 1 && result.items.isNotEmpty) {
      HomeFeedCache.saveProducts(response);
    }
    return result;
  }

  /// GET /api/products/{id}/
  Future<Product> getProductDetail(int id) async {
    final dynamic response;
    try {
      response = await _api.get('/api/products/$id/');
    } on NetworkException {
      // Web (PWA) only: a listing this device opened before, while offline.
      final saved = await ViewedProductCache.load(id);
      if (saved != null) return saved;
      rethrow;
    }
    final json = response as Map<String, dynamic>;
    ViewedProductCache.save(id, json);
    return Product.fromJson(json);
  }

  /// GET /api/categories/
  Future<List<Category>> getCategories({bool cacheForHome = false}) async {
    final response = await _api.get('/api/categories/');
    if (cacheForHome) HomeFeedCache.saveCategories(response);
    if (response is List) {
      return response.map((item) => Category.fromJson(item as Map<String, dynamic>)).toList();
    } else if (response is Map && response['results'] is List) {
      return (response['results'] as List)
          .map((item) => Category.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// GET /api/categories/{id}/
  Future<Category> getCategoryDetail(int id) async {
    final response = await _api.get('/api/categories/$id/');
    return Category.fromJson(response as Map<String, dynamic>);
  }

  /// POST /api/categories/
  /// Creates a new product category. Allowed for an approved seller (while
  /// adding/editing a product) or an admin.
  Future<Category> createCategory(String name) async {
    final response = await _api.post('/api/categories/', body: {'name': name.trim()});
    return Category.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/sellers/{id}/
  Future<Seller> getSellerDetail(int id) async {
    final response = await _api.get('/api/sellers/$id/');
    return Seller.fromJson(response as Map<String, dynamic>);
  }

  /// POST /api/sellers/{id}/follow/
  ///
  /// Follows the shop and returns the shop's authoritative figures. Following
  /// twice is a no-op on the server, so a double tap cannot inflate the count.
  Future<SellerFollowState> followSeller(int sellerId) async {
    final response = await _api.post('/api/sellers/$sellerId/follow/');
    return SellerFollowState.fromJson(response as Map<String, dynamic>);
  }

  /// DELETE /api/sellers/{id}/follow/
  ///
  /// Unfollows the shop and returns the shop's authoritative figures.
  Future<SellerFollowState> unfollowSeller(int sellerId) async {
    final response = await _api.delete('/api/sellers/$sellerId/follow/');
    return SellerFollowState.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/sellers/{id}/location/
  ///
  /// The shop's farm pin, as shown by the product / shop "View on Map"
  /// buttons. Returns null when the seller has not pinned one yet.
  Future<SellerLocation?> getSellerLocation(int sellerId) async {
    final response = await _api.get('/api/sellers/$sellerId/location/');
    if (response is Map<String, dynamic>) {
      return SellerLocation.fromJson(response);
    }
    return null;
  }

  /// PUT /api/sellers/{id}/location/
  ///
  /// Saves the farm pin. The backend only allows the owning seller (or an
  /// administrator) through, and re-validates the coordinate ranges.
  Future<SellerLocation> updateSellerLocation({
    required int sellerId,
    required ResolvedLocation location,
    String? address,
  }) async {
    final response = await _api.put(
      '/api/sellers/$sellerId/location/',
      body: {
        'address': (address ?? location.address).trim(),
        'latitude': location.latitude.toStringAsFixed(6),
        'longitude': location.longitude.toStringAsFixed(6),
      },
    );

    if (response is Map<String, dynamic>) {
      final payload = response['location'] is Map<String, dynamic>
          ? response['location'] as Map<String, dynamic>
          : response;
      return SellerLocation.fromJson(payload);
    }

    throw ApiException(
      l10n.theServerDidNotConfirmYour3,
    );
  }

  /// GET /api/sellers/{id}/products/
  Future<List<Product>> getSellerProducts(int sellerId) async {
    final response = await _api.get('/api/sellers/$sellerId/products/');
    if (response is Map && response['products'] is List) {
      return (response['products'] as List)
          .map((item) => Product.fromJson(item as Map<String, dynamic>))
          .toList();
    } else if (response is List) {
      return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  /// POST /api/products/
  /// Creates a new product for the authenticated seller.
  /// [images] are the seller's picked photos, in display order — the first
  /// one becomes the cover photo. Each is read via `XFile.readAsBytes()`,
  /// which works on both Flutter Web and mobile.
  ///
  /// When the seller picked no photo, [images] is empty and no image parts
  /// are attached at all — the product is created without one. No
  /// placeholder, asset or generated URL is ever substituted.
  Future<Product> createProduct(
    Map<String, dynamic> data, {
    List<PickedImage> images = const [],
  }) async {
    if (images.isNotEmpty) {
      final stringFields = <String, String>{};
      data.forEach((k, v) {
        if (v != null) stringFields[k] = v.toString();
      });

      final response = await _api.multipartRequestMulti(
        method: 'POST',
        endpoint: '/api/products/',
        fields: stringFields,
        files: [
          for (final img in images)
            MultipartFileData(field: 'new_images', bytes: img.bytes, fileName: img.filename),
        ],
      );
      return Product.fromJson(response as Map<String, dynamic>);
    } else {
      final response = await _api.post('/api/products/', body: data);
      return Product.fromJson(response as Map<String, dynamic>);
    }
  }

  /// PUT / PATCH /api/products/{id}/
  ///
  /// Gallery changes, applied together in one request:
  ///  * [newImages]       -> uploaded and appended to the gallery.
  ///  * [removeImageIds]  -> those existing photos are deleted.
  ///  * [imageOrder]      -> re-orders the remaining photos (existing image ids).
  ///  * [primaryImageId]  -> promotes that existing photo to the cover photo.
  /// Omitting all four leaves the gallery exactly as it was.
  Future<Product> updateProduct(
    int id,
    Map<String, dynamic> data, {
    List<PickedImage> newImages = const [],
    List<int>? removeImageIds,
    List<int>? imageOrder,
    int? primaryImageId,
  }) async {
    if (newImages.isNotEmpty) {
      final stringFields = <String, String>{};
      data.forEach((k, v) {
        if (v != null) stringFields[k] = v.toString();
      });
      if (removeImageIds != null && removeImageIds.isNotEmpty) {
        stringFields['remove_image_ids'] = jsonEncode(removeImageIds);
      }
      if (imageOrder != null && imageOrder.isNotEmpty) {
        stringFields['image_order'] = jsonEncode(imageOrder);
      }
      if (primaryImageId != null) {
        stringFields['primary_image_id'] = primaryImageId.toString();
      }

      final response = await _api.multipartRequestMulti(
        method: 'PATCH',
        endpoint: '/api/products/$id/',
        fields: stringFields,
        files: [
          for (final img in newImages)
            MultipartFileData(field: 'new_images', bytes: img.bytes, fileName: img.filename),
        ],
      );
      return Product.fromJson(response as Map<String, dynamic>);
    } else {
      final body = Map<String, dynamic>.from(data);
      if (removeImageIds != null && removeImageIds.isNotEmpty) {
        body['remove_image_ids'] = removeImageIds;
      }
      if (imageOrder != null && imageOrder.isNotEmpty) {
        body['image_order'] = imageOrder;
      }
      if (primaryImageId != null) {
        body['primary_image_id'] = primaryImageId;
      }
      final response = await _api.patch('/api/products/$id/', body: body);
      return Product.fromJson(response as Map<String, dynamic>);
    }
  }

  /// Follows a paginated endpoint to the end and returns every row.
  ///
  /// Only for lists that are bounded by something other than the size of the
  /// marketplace — a seller's own listings are capped by their plan (100 on
  /// Premium), a buyer's favourites by what they tapped. The public catalogue
  /// is not bounded that way and must never be walked like this; it is paged
  /// on screen instead.
  ///
  /// Asks for the server's largest allowed page, so the common case costs one
  /// request rather than five sequential round-trips against a Render
  /// instance that may still be waking up. Must match `max_page_size` in
  /// config/pagination.py; asking for more is clamped there, not an error.
  static const int _maxServerPageSize = 100;

  /// [safeguardPages] stops a malformed `next` chain from looping forever.
  Future<List<Product>> _collectAllPages(
    String endpoint, {
    Map<String, dynamic>? queryParams,
    int safeguardPages = 10,
  }) async {
    final all = <Product>[];
    for (var page = 1; page <= safeguardPages; page++) {
      final response = await _api.get(
        endpoint,
        queryParams: {
          ...?queryParams,
          'page_size': _maxServerPageSize,
          if (page > 1) 'page': page,
        },
      );
      final result =
          PaginatedResult.fromResponse(response, Product.fromJson, page: page);
      all.addAll(result.items);
      if (!result.hasMore) break;
    }
    return all;
  }

  /// GET /api/products/mine/
  /// Retrieves every product belonging to the logged-in seller.
  ///
  /// The seller dashboard lists the seller's whole inventory, including the
  /// listings held back by their plan limit, so this follows the pages to the
  /// end. The set is capped by the plan (100 on Premium), not by the size of
  /// the marketplace.
  Future<List<Product>> getMyProducts() async {
    return _collectAllPages('/api/products/mine/');
  }

  /// DELETE /api/products/{id}/
  Future<bool> deleteProduct(int id) async {
    await _api.delete('/api/products/$id/');
    return true;
  }

  /// Records a product view for interest scoring
  Future<void> recordProductView(int id) async {
    try {
      await getProductDetail(id);
    } catch (_) {}
  }

  /// Records a search query for interest scoring
  Future<void> recordSearch(String query, [int? categoryId]) async {
    try {
      final body = <String, dynamic>{
        'query': query,
      };
      if (categoryId != null) {
        body['category_id'] = categoryId;
      }
      await _api.post('/api/products/search-log/', body: body);
    } catch (_) {}
  }

  /// Toggles favorite for a product
  Future<bool?> toggleFavorite(int id) async {
    try {
      final res = await _api.post('/api/products/$id/favorite/');
      if (res is Map && res.containsKey('is_favorite')) {
        return res['is_favorite'] as bool;
      }
    } catch (_) {}
    return null;
  }

  /// Retrieves the buyer's favorited products, across every page.
  Future<List<Product>> getFavorites() async {
    try {
      return await _collectAllPages('/api/products/favorites/');
    } catch (e) {
      debugPrint('[ProductService] Could not load favorites: $e');
      return [];
    }
  }

  // ── AI Visual Freshness Assessment ───────────────────────────────────────

  /// A sleeping Render instance can take ~45s to wake, and the backend allows
  /// the AI up to 90s (including fallback models), so a scan may need both.
  static const Duration kFreshnessScanTimeout = Duration(seconds: 150);

  /// POST /api/products/{id}/freshness-check/
  ///
  /// Asks the backend to assess the product's *saved* cover photo. No body is
  /// sent: the server reads the photo itself and alone decides the status,
  /// score and 24-hour verification window. Gemini is never called from the
  /// app. A retry after an unanswered attempt is never charged twice.
  /// Throws [ApiException] (with a seller-friendly message) on failure.
  Future<FreshnessCheckResult> checkFreshness(int productId) async {
    final response = await _keyedScan(
      'product:$productId',
      (key) => _api.post(
        '/api/products/$productId/freshness-check/',
        body: {'scan_request_id': key},
        // Photo download + AI call can take a while on a slow connection.
        timeout: kFreshnessScanTimeout,
      ),
    );
    if (response is Map<String, dynamic>) {
      return FreshnessCheckResult.fromJson(response);
    }
    throw ApiException(l10n.theFreshnessAssessmentReturnedAnUnexpected);
  }

  /// POST /api/products/freshness-scan/
  ///
  /// Scans a photo the seller has selected but not published yet (Add
  /// Product). The exact picked bytes are uploaded — works the same for camera,
  /// gallery, Flutter Web and mobile. Gemini is only ever called by the
  /// backend, which also enforces approved Premium. Nothing is saved: a FRESH
  /// result carries a [FreshnessCheckResult.scanToken] to send when publishing.
  Future<FreshnessCheckResult> scanFreshness(PickedImage image) async {
    const endpoint = '/api/products/freshness-scan/';
    final watch = Stopwatch()..start();
    scanLog('Request started: POST ${ApiService.baseUrl}$endpoint '
        '(field "image", ${imageTypeOf(image.bytes)}, ${image.bytes.length} bytes)');
    final dynamic response;
    try {
      response = await _keyedScan(
        _photoIdentity(image.bytes),
        (key) => _api.multipartRequestMulti(
          method: 'POST',
          endpoint: endpoint,
          fields: {'scan_request_id': key},
          files: [MultipartFileData(field: 'image', bytes: image.bytes, fileName: image.filename)],
          timeout: kFreshnessScanTimeout,
        ),
      );
    } on ApiException catch (e) {
      scanLog('Request failed after ${watch.elapsed.inSeconds}s: ${e.runtimeType} HTTP ${e.statusCode ?? '-'} code=${e.errorCode ?? '-'} message="${e.message}"');
      rethrow;
    }
    if (response is Map<String, dynamic>) {
      final result = FreshnessCheckResult.fromJson(response);
      scanLog('Response after ${watch.elapsed.inSeconds}s: HTTP 200 status=${result.freshnessStatus} result=${result.freshnessResult} product="${result.detectedProduct}" score=${result.freshnessScore} confidence=${result.displayConfidence}');
      return result;
    }
    scanLog('Unexpected response body type: ${response.runtimeType}');
    throw ApiException(l10n.theFreshnessScanReturnedAnUnexpected);
  }

  // ── Bagsak Presyo (Overflowing Supply Alert) ─────────────────────────────

  /// POST /api/products/{id}/activate-bagsak-presyo/
  /// Activates a Bagsak Presyo offer for the product and notifies nearby buyers.
  ///
  /// [bagsakPrice] — discounted offer price (required, must be < originalPrice)
  /// [originalPrice] — defaults to product.price on the backend
  /// [bagsakQuantity] — optional surplus quantity
  /// [bagsakReason] — optional reason text
  /// [bagsakExpiresAt] — optional expiry datetime (UTC ISO-8601)
  /// [reNotify] — if true, re-broadcasts notifications even if already sent
  Future<Product> activateBagsakPresyo(
    int productId, {
    required double bagsakPrice,
    double? originalPrice,
    double? bagsakQuantity,
    String bagsakReason = '',
    DateTime? bagsakExpiresAt,
    bool reNotify = false,
  }) async {
    final body = <String, dynamic>{
      'bagsak_price': bagsakPrice.toStringAsFixed(2),
      'bagsak_reason': bagsakReason,
      'bagsak_is_active': true,
      're_notify': reNotify,
    };
    if (originalPrice != null) body['original_price'] = originalPrice.toStringAsFixed(2);
    if (bagsakQuantity != null) body['bagsak_quantity'] = bagsakQuantity.toStringAsFixed(2);
    if (bagsakExpiresAt != null) body['bagsak_expires_at'] = bagsakExpiresAt.toUtc().toIso8601String();

    final response = await _api.post('/api/products/$productId/activate-bagsak-presyo/', body: body);
    return Product.fromJson(response as Map<String, dynamic>);
  }

  /// POST /api/products/{id}/end-bagsak-presyo/
  /// Ends the active Bagsak Presyo offer. Product reverts to original price.
  Future<Product> endBagsakPresyo(int productId) async {
    final response = await _api.post('/api/products/$productId/end-bagsak-presyo/');
    return Product.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/products/bagsak-presyo/
  /// Returns all currently active Bagsak Presyo offers sorted by distance (nearest first).
  /// GET /api/products/featured/ — products Pro/Premium sellers are featuring
  /// right now (the server drops them the moment a plan lapses).
  Future<List<Product>> getFeaturedProducts({double? lat, double? lon, bool cacheForHome = false}) async {
    try {
      final response = await _api.get('/api/products/featured/', queryParams: {
        if (lat != null) 'lat': lat.toString(),
        if (lon != null) 'lon': lon.toString(),
      });
      if (response is List) {
        if (cacheForHome) HomeFeedCache.saveFeatured(response);
        return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
      }
    } catch (_) {}
    return [];
  }

  Future<List<Product>> getBagsakPresyoProducts() async {
    try {
      final response = await _api.get('/api/products/bagsak-presyo/');
      if (response is List) {
        return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
      } else if (response is Map && response['results'] is List) {
        return (response['results'] as List)
            .map((item) => Product.fromJson(item as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}
    return [];
  }
}

final ProductService productService = ProductService();
