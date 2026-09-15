import 'dart:typed_data';

import '../models/geo_point.dart';
import '../models/nearby_store.dart';
import '../models/seller.dart';
import 'api_service.dart';

/// The result of one Nearby Stores query.
class NearbyStoresResult {
  final List<NearbyStore> stores;

  /// The radius the backend actually applied; null means "All".
  final double? radiusKm;

  /// Whether the query carried buyer coordinates. False means the list is not
  /// distance-sorted — the buyer declined location or GPS was unavailable.
  final bool hasBuyerLocation;

  /// True when more shops matched than the server returned.
  final bool truncated;

  const NearbyStoresResult({
    this.stores = const [],
    this.radiusKm,
    this.hasBuyerLocation = false,
    this.truncated = false,
  });

  bool get isEmpty => stores.isEmpty;
}

/// Store discovery for buyers, and store management for sellers.
///
/// A BagSakAni "store" is the seller's own profile — there is no separate store
/// record — so this service talks to the existing seller endpoints rather than
/// introducing a parallel store API.
class StoreService {
  static final StoreService _instance = StoreService._internal();
  factory StoreService() => _instance;
  StoreService._internal();

  final ApiService _api = ApiService();

  /// GET /api/sellers/nearby/
  ///
  /// Shops near [origin], nearest first. Filtering happens server-side, so a
  /// buyer never downloads the whole seller table.
  ///
  /// [origin] may be null when the buyer declined location permission — the
  /// backend then returns shops without distances instead of failing.
  Future<NearbyStoresResult> fetchNearbyStores({
    GeoPoint? origin,
    double? radiusKm = StoreRadiusOption.defaultRadiusKm,
    String search = '',
    String category = '',
    int? limit,
  }) async {
    final queryParams = <String, dynamic>{
      // "all" is the backend's own wording for an unlimited radius.
      'radius': radiusKm == null ? 'all' : radiusKm.toString(),
    };
    if (category.trim().isNotEmpty) {
      queryParams['category'] = category.trim();
    }
    if (limit != null) {
      queryParams['limit'] = '$limit';
    }
    if (origin != null) {
      queryParams['latitude'] = origin.latitude.toStringAsFixed(6);
      queryParams['longitude'] = origin.longitude.toStringAsFixed(6);
    }
    if (search.trim().isNotEmpty) {
      queryParams['search'] = search.trim();
    }

    final response = await _api.get(
      '/api/sellers/nearby/',
      queryParams: queryParams,
    );

    if (response is Map<String, dynamic>) {
      return NearbyStoresResult(
        stores: _parseStores(response['results']),
        radiusKm: GeoPoint.parseCoordinate(response['radius_km']),
        hasBuyerLocation: response['has_buyer_location'] as bool? ?? false,
        truncated: response['truncated'] as bool? ?? false,
      );
    }

    // A bare list is still understood, in case the endpoint is ever paginated
    // differently.
    return NearbyStoresResult(
      stores: _parseStores(response),
      radiusKm: radiusKm,
      hasBuyerLocation: origin != null,
    );
  }

  /// Shops with unusable coordinates are dropped rather than drawn wrongly.
  List<NearbyStore> _parseStores(dynamic raw) {
    if (raw is! List) return const [];

    final stores = <NearbyStore>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final store = NearbyStore.tryFromJson(item);
      if (store != null) stores.add(store);
    }
    return stores;
  }

  /// GET /api/sellers/me/
  ///
  /// The authenticated seller's own store. Returns null when they have no
  /// seller profile at all.
  Future<Seller?> fetchMyStore() async {
    try {
      final response = await _api.get('/api/sellers/me/');
      if (response is Map<String, dynamic>) {
        return Seller.fromJson(response);
      }
    } on ApiException catch (e) {
      // 404 simply means "no shop yet" — not an error worth surfacing.
      if (e.statusCode == 404) return null;
      rethrow;
    }
    return null;
  }

  /// PATCH /api/sellers/me/
  ///
  /// Saves the seller's own store details and pin. The backend only ever
  /// resolves this to the requesting user's profile, so one seller can never
  /// write another seller's store.
  Future<Seller> saveMyStore({
    required String storeName,
    required String address,
    required ResolvedLocation location,
    String description = '',
    String barangay = '',
    String category = '',
    String contactNumber = '',
    String? openingTime,
    String? closingTime,
    Uint8List? imageBytes,
    String? imageFilename,
  }) async {
    final fields = <String, String>{
      'shop_name': storeName.trim(),
      'address': address.trim(),
      'barangay': barangay.trim(),
      'latitude': location.latitude.toStringAsFixed(6),
      'longitude': location.longitude.toStringAsFixed(6),
      'description': description.trim(),
      'produce_type': category.trim(),
      'phone': contactNumber.trim(),
    };
    // Blank strings would fail TimeField validation, so an unset time is
    // simply not sent.
    if (openingTime != null && openingTime.isNotEmpty) {
      fields['opening_time'] = openingTime;
    }
    if (closingTime != null && closingTime.isNotEmpty) {
      fields['closing_time'] = closingTime;
    }

    dynamic response;
    if (imageBytes != null && imageBytes.isNotEmpty) {
      // Reuses the app's existing multipart upload path — no separate storage.
      response = await _api.multipartRequest(
        method: 'PATCH',
        endpoint: '/api/sellers/me/',
        fields: fields,
        fileField: 'shop_image',
        fileBytes: imageBytes,
        fileName: imageFilename ?? 'store.jpg',
      );
    } else {
      response = await _api.patch('/api/sellers/me/', body: fields);
    }

    if (response is Map<String, dynamic>) {
      return Seller.fromJson(response);
    }

    throw ApiException(
      'The server did not confirm your store. Please try again.',
    );
  }

  /// PATCH /api/sellers/me/ with the shop pin only.
  ///
  /// Used by the Seller Map. Sends nothing but the coordinates and the shop's
  /// address / barangay, so it works on every plan (no Pro-only fields) and
  /// never touches the buyer's own location or any order's delivery pin.
  /// The endpoint always resolves to the signed-in seller's own profile.
  Future<Seller> saveMyShopLocation({
    required GeoPoint point,
    required String address,
    String? barangay,
  }) async {
    final body = <String, dynamic>{
      'latitude': point.latitude.toStringAsFixed(6),
      'longitude': point.longitude.toStringAsFixed(6),
      'address': address.trim(),
      if (barangay != null) 'barangay': barangay.trim(),
    };

    final response = await _api.patch('/api/sellers/me/', body: body);
    if (response is Map<String, dynamic>) {
      final saved = Seller.fromJson(response);
      // Trust only what the server stored, never the request we sent.
      if (saved.location == null) {
        throw ApiException(
          'The server did not save your shop location. Please try again.',
        );
      }
      return saved;
    }

    throw ApiException(
      'The server did not confirm your shop location. Please try again.',
    );
  }

  /// PATCH /api/sellers/me/ with the pin cleared.
  ///
  /// Soft-deactivates the store from the buyers' Nearby Stores map: the shop
  /// name, description, address and photo are all left untouched, only the
  /// coordinates are removed, so the seller can re-pin the same store later
  /// instead of registering it from scratch.
  Future<Seller> removeFromMap() async {
    final response = await _api.patch(
      '/api/sellers/me/',
      body: const {'latitude': null, 'longitude': null},
    );

    if (response is Map<String, dynamic>) {
      return Seller.fromJson(response);
    }

    throw ApiException(
      'The server did not confirm the change. Please try again.',
    );
  }
}

/// Shared store service used throughout the app.
final StoreService storeService = StoreService();
