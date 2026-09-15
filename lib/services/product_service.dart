import 'dart:convert';

import '../models/freshness_check_result.dart';
import '../models/geo_point.dart';
import '../models/product.dart';
import '../models/category.dart';
import '../models/seller.dart';
import '../utils/image_picking.dart';
import 'api_service.dart';

class ProductService {
  static final ProductService _instance = ProductService._internal();
  factory ProductService() => _instance;
  ProductService._internal();

  final ApiService _api = ApiService();

  /// GET /api/products/
  /// Retrieves products with optional search, category, seller, price, and availability filters.
  Future<List<Product>> getProducts({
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
  }) async {
    final queryParams = <String, dynamic>{};
    if (feed || nearMe) {
      queryParams['feed'] = 'true';
      if (nearMe) queryParams['near_me'] = 'true';
      if (lat != null) queryParams['lat'] = lat.toString();
      if (lon != null) queryParams['lon'] = lon.toString();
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

    if (response is List) {
      return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
    } else if (response is Map && response['results'] is List) {
      return (response['results'] as List)
          .map((item) => Product.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// GET /api/products/{id}/
  Future<Product> getProductDetail(int id) async {
    final response = await _api.get('/api/products/$id/');
    return Product.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/categories/
  Future<List<Category>> getCategories() async {
    final response = await _api.get('/api/categories/');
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
      'The server did not confirm your farm location. Please try again.',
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

  /// GET /api/products/mine/
  /// Retrieves products belonging to the logged-in seller.
  Future<List<Product>> getMyProducts() async {
    final response = await _api.get('/api/products/mine/');
    if (response is List) {
      return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
    } else if (response is Map && response['results'] is List) {
      return (response['results'] as List)
          .map((item) => Product.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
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

  /// Retrieves list of favorited products
  Future<List<Product>> getFavorites() async {
    try {
      final response = await _api.get('/api/products/favorites/');
      if (response is List) {
        return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
      }
    } catch (_) {}
    return [];
  }

  // ── AI Visual Freshness Assessment ───────────────────────────────────────

  /// POST /api/products/{id}/freshness-check/
  ///
  /// Asks the backend to assess the product's *saved* cover photo. No body is
  /// sent: the server reads the photo itself and alone decides the status,
  /// score and 24-hour verification window. Gemini is never called from the
  /// app. Throws [ApiException] (with a seller-friendly message) on failure.
  Future<FreshnessCheckResult> checkFreshness(int productId) async {
    final response = await _api.post(
      '/api/products/$productId/freshness-check/',
      // Photo download + AI call can take a while on a slow connection.
      timeout: const Duration(seconds: 75),
    );
    if (response is Map<String, dynamic>) {
      return FreshnessCheckResult.fromJson(response);
    }
    throw ApiException('The freshness assessment returned an unexpected response. Please try again.');
  }

  /// POST /api/products/freshness-scan/
  ///
  /// Scans a photo the seller has selected but not published yet (Add
  /// Product). The exact picked bytes are uploaded — works the same for camera,
  /// gallery, Flutter Web and mobile. Gemini is only ever called by the
  /// backend, which also enforces approved Premium. Nothing is saved: a FRESH
  /// result carries a [FreshnessCheckResult.scanToken] to send when publishing.
  Future<FreshnessCheckResult> scanFreshness(PickedImage image) async {
    final response = await _api.multipartRequestMulti(
      method: 'POST',
      endpoint: '/api/products/freshness-scan/',
      files: [MultipartFileData(field: 'image', bytes: image.bytes, fileName: image.filename)],
      timeout: const Duration(seconds: 75),
    );
    if (response is Map<String, dynamic>) {
      return FreshnessCheckResult.fromJson(response);
    }
    throw ApiException('The freshness scan returned an unexpected response. Please try again.');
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
    String bagsakReason = 'Overflowing Supply',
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
  Future<List<Product>> getFeaturedProducts({double? lat, double? lon}) async {
    try {
      final response = await _api.get('/api/products/featured/', queryParams: {
        if (lat != null) 'lat': lat.toString(),
        if (lon != null) 'lon': lon.toString(),
      });
      if (response is List) {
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
