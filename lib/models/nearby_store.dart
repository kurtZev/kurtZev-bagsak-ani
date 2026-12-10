import 'geo_point.dart';
import 'seller.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// A seller's store/farm as it appears on the buyers' Nearby Stores map.
///
/// This is the same shop as [Seller] — BagsakAni has no separate store record.
/// The class exists because the map needs a leaner, distance-aware view of a
/// shop than the full seller profile, and because it must never carry anything
/// private (a buyer's delivery pin, a seller's verification documents).
class NearbyStore {
  final int id;
  final String storeName;
  final String sellerName;
  final String description;

  /// Produce type, reusing the seller profile's existing category field.
  final String category;

  final String address;
  final String barangay;
  final GeoPoint point;
  final String contactNumber;
  final String openingTime;
  final String closingTime;

  /// Open right now, judged by the backend against the seller's saved hours in
  /// the marketplace's own time zone. Null when the seller has not set hours,
  /// in which case no status is shown at all.
  final bool? isOpen;

  final String? imageUrl;
  final bool deliveryEnabled;

  /// Category names of the products this shop currently has available — the
  /// same catalogue categories the rest of the app uses.
  final List<String> productCategories;
  final int productCount;

  final String rating;
  final int reviewCount;

  /// Exact follower count for this shop, counted by the backend. Null when the
  /// payload did not carry it, so it can never be mistaken for zero.
  final int? followersCount;

  /// Whether the signed-in buyer follows this shop.
  final bool isFollowing;

  /// Straight-line distance from the buyer, supplied by the backend. Null when
  /// the buyer has no location (permission denied, GPS off), in which case the
  /// list is simply not distance-sorted.
  final double? distanceKm;

  /// The signed-in account's own shop (it is also a seller). Managed from
  /// Seller Mode; the buyer map only labels it.
  final bool isOwnStore;

  const NearbyStore({
    required this.id,
    required this.storeName,
    required this.point,
    this.sellerName = '',
    this.description = '',
    this.category = '',
    this.address = '',
    this.barangay = '',
    this.contactNumber = '',
    this.openingTime = '',
    this.closingTime = '',
    this.isOpen,
    this.imageUrl,
    this.deliveryEnabled = false,
    this.productCategories = const [],
    this.productCount = 0,
    this.rating = '',
    this.reviewCount = 0,
    this.followersCount,
    this.isFollowing = false,
    this.distanceKm,
    this.isOwnStore = false,
  });

  double get latitude => point.latitude;
  double get longitude => point.longitude;

  bool get hasRating => reviewCount > 0 && rating.isNotEmpty;

  /// The shop bio exactly as the seller saved it; empty when they wrote none.
  String get bio => description.trim();

  /// Formatted identically to every other follower figure in the app.
  String get followersLabelText => followersLabel(followersCount);

  /// "2.4 km away", or empty when the buyer's location is unknown.
  String get distanceLabel {
    final formatted = formatDistanceKm(distanceKm);
    return formatted.isEmpty ? '' : l10n.away(formatted);
  }

  /// Within walking/short-ride range of the buyer. False when the distance is
  /// unknown, so a store is never called "nearby" without a real measurement.
  bool get isNearby =>
      distanceKm != null && distanceKm! <= NearbyStore.nearbyRadiusKm;

  /// The radius the map's "Nearby" filter and badge use.
  static const double nearbyRadiusKm = StoreRadiusOption.defaultRadiusKm;

  /// "Open", "Closed", or empty when the seller has not set hours.
  String get openStatusLabel {
    if (isOpen == null) return '';
    return isOpen! ? l10n.open : l10n.closed;
  }

  /// The short place line under the store name: the barangay when the seller
  /// saved one (with the address for context), otherwise the address.
  String get locationLabel {
    final brgy = barangay.trim();
    final addr = address.trim();
    if (brgy.isEmpty) return addr;
    if (addr.isEmpty || addr.toLowerCase().contains(brgy.toLowerCase())) {
      return addr.isEmpty ? 'Brgy. $brgy' : addr;
    }
    return 'Brgy. $brgy, $addr';
  }

  /// Every category this store can be filtered by: its own store category
  /// plus the categories of the products it sells, without duplicates.
  List<String> get allCategories {
    final seen = <String>{};
    final result = <String>[];
    for (final name in [category, ...productCategories]) {
      final trimmed = name.trim();
      if (trimmed.isEmpty) continue;
      if (seen.add(trimmed.toLowerCase())) result.add(trimmed);
    }
    return result;
  }

  /// "Vegetables • Fish • Meat" — the main things this store sells.
  String get categorySummary => allCategories.take(3).join(' • ');

  bool matchesCategory(String name) {
    final wanted = name.trim().toLowerCase();
    return allCategories.any((c) => c.toLowerCase() == wanted);
  }

  /// "6:00 AM - 6:00 PM", or empty when the seller has not set hours.
  String get openingHoursLabel {
    if (openingTime.isEmpty || closingTime.isEmpty) return '';
    // Same opening and closing time is how the backend models all-day hours.
    if (openingTime == closingTime) return l10n.open24Hours;
    return '${_formatTime(openingTime)} - ${_formatTime(closingTime)}';
  }

  /// Turns Django's "06:00:00" into "6:00 AM"; returns the raw value if it is
  /// not in the shape we expect, rather than throwing.
  static String _formatTime(String value) {
    final parts = value.split(':');
    if (parts.length < 2) return value;
    final hour = int.tryParse(parts[0]);
    final minute = parts[1];
    if (hour == null) return value;

    final suffix = hour >= 12 ? l10n.timePm : l10n.timeAm;
    final display = hour % 12 == 0 ? 12 : hour % 12;
    return '$display:$minute $suffix';
  }

  /// Returns null when the payload has no usable coordinates, so a shop can
  /// never reach the map as a marker with an invalid or missing pin.
  static NearbyStore? tryFromJson(Map<String, dynamic> json) {
    final point = GeoPoint.tryParse(json['latitude'], json['longitude']);
    if (point == null) return null;

    final id = json['id'] is int
        ? json['id'] as int
        : int.tryParse(json['id']?.toString() ?? '') ?? 0;
    if (id <= 0) return null;

    final storeName = (json['store_name'] ?? json['shop_name'])?.toString() ?? '';

    return NearbyStore(
      id: id,
      storeName: storeName.isNotEmpty ? storeName : 'BagsakAni Store',
      sellerName: json['seller_name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      category: (json['category'] ?? json['produce_type'])?.toString() ?? '',
      // The pickup area (barangay, town); the full address is not public.
      address: (json['address'] ?? json['pickup_area'])?.toString() ?? '',
      barangay: json['barangay']?.toString() ?? '',
      point: point,
      contactNumber: (json['contact_number'] ?? json['phone'])?.toString() ?? '',
      openingTime: json['opening_time']?.toString() ?? '',
      closingTime: json['closing_time']?.toString() ?? '',
      isOpen: json['is_open'] is bool ? json['is_open'] as bool : null,
      imageUrl: json['shop_image']?.toString(),
      deliveryEnabled: json['delivery_enabled'] as bool? ?? false,
      productCategories: json['product_categories'] is List
          ? (json['product_categories'] as List)
              .map((c) => c?.toString() ?? '')
              .where((c) => c.trim().isNotEmpty)
              .toList()
          : const [],
      productCount: json['product_count'] is int
          ? json['product_count'] as int
          : int.tryParse(json['product_count']?.toString() ?? '') ?? 0,
      rating: json['average_rating'] != null
          ? double.tryParse(json['average_rating'].toString())
                  ?.toStringAsFixed(1) ??
              ''
          : '',
      reviewCount: json['review_count'] is int
          ? json['review_count'] as int
          : int.tryParse(json['review_count']?.toString() ?? '') ?? 0,
      followersCount: parseFollowersCount(json['followers_count']),
      isFollowing: json['is_following'] == true,
      distanceKm: GeoPoint.parseCoordinate(json['distance_km']),
      isOwnStore: json['is_own_store'] == true,
    );
  }

  /// The same store with a locally computed distance, used when the backend
  /// could not measure it because the buyer's location arrived later.
  NearbyStore withDistanceFrom(GeoPoint origin) => NearbyStore(
        id: id,
        storeName: storeName,
        sellerName: sellerName,
        description: description,
        category: category,
        address: address,
        barangay: barangay,
        point: point,
        contactNumber: contactNumber,
        openingTime: openingTime,
        closingTime: closingTime,
        isOpen: isOpen,
        imageUrl: imageUrl,
        deliveryEnabled: deliveryEnabled,
        productCategories: productCategories,
        productCount: productCount,
        rating: rating,
        reviewCount: reviewCount,
        followersCount: followersCount,
        isFollowing: isFollowing,
        distanceKm: origin.distanceKmTo(point),
        isOwnStore: isOwnStore,
      );
}

/// One choice in the Nearby Stores distance filter.
class StoreRadiusOption {
  final String label;

  /// Null means "All" — no radius limit.
  final double? radiusKm;

  const StoreRadiusOption(this.label, this.radiusKm);

  /// The radii offered to buyers. The default is deliberately a named constant
  /// so no single radius is baked into the rest of the app.
  static List<StoreRadiusOption> get options => [
    StoreRadiusOption('1 km', 1),
    StoreRadiusOption('5 km', 5),
    StoreRadiusOption('10 km', 10),
    StoreRadiusOption('25 km', 25),
    StoreRadiusOption(l10n.all, null),
  ];

  static const double defaultRadiusKm = 10;

  static StoreRadiusOption get defaultOption =>
      options.firstWhere((option) => option.radiusKm == defaultRadiusKm);
}
