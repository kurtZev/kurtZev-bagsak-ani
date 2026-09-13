import 'geo_point.dart';
import 'review.dart';

/// Longest shop bio a seller may save. Mirrors
/// `sellers.models.MAX_SHOP_DESCRIPTION_LENGTH`, which enforces it.
const int maxShopBioLength = 200;

/// The one place the app turns a follower count into text, so every screen
/// showing followers reads identically.
///
/// The number itself is never altered — no rounding, no "1.2k". A null count
/// means the app does not know it yet (still loading, or the request failed),
/// and renders an em dash rather than inventing a figure.
String followersLabel(int? count) {
  if (count == null) return '— followers';
  return '${formatFollowerCount(count)} ${count == 1 ? 'follower' : 'followers'}';
}

/// Reads `followers_count` from a backend payload. Anything the server did not
/// send stays null, so a missing field can never be mistaken for zero.
int? parseFollowersCount(dynamic raw) {
  if (raw is int) return raw;
  if (raw == null) return null;
  return int.tryParse(raw.toString());
}

/// The exact integer, with thousands separators for readability only.
String formatFollowerCount(int count) {
  final digits = count.abs().toString();
  final buffer = StringBuffer(count < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

class Seller {
  final int id;
  final String shopName;
  final String description;
  final String phone;
  final String address;

  /// The store's barangay, saved with the store location. Empty when unset.
  final String barangay;

  final String? shopImage;

  /// The shop's produce type, reused as its store category.
  final String produceType;

  /// Farm / business coordinates pinned on the map. Null for shops that
  /// registered before the map feature, or that have not pinned one yet.
  final GeoPoint? location;

  /// Store opening hours as the backend stores them ("06:00:00"). Empty when
  /// the seller has not set them.
  final String openingTime;
  final String closingTime;

  /// Open right now per the backend; null when hours are unset or unknown.
  final bool? isOpen;

  /// Buyer rating aggregated by the backend from the seller's reviews.
  final SellerRatingSummary ratingSummary;

  /// Exact number of buyers following this shop, counted by the backend.
  /// Null when the payload did not carry it — the UI then shows an em dash
  /// instead of guessing.
  final int? followersCount;

  /// Whether the signed-in viewer follows this shop. Always false for a
  /// signed-out buyer.
  final bool isFollowing;

  Seller({
    required this.id,
    required this.shopName,
    this.description = '',
    this.phone = '',
    this.address = '',
    this.barangay = '',
    this.shopImage,
    this.produceType = '',
    this.location,
    this.openingTime = '',
    this.closingTime = '',
    this.isOpen,
    this.ratingSummary = const SellerRatingSummary(),
    this.followersCount,
    this.isFollowing = false,
  });

  /// The shop bio exactly as the seller saved it, with surrounding whitespace
  /// removed. Empty when they have not written one — the shop screen then
  /// renders nothing at all.
  String get bio => description.trim();

  bool get hasBio => bio.isNotEmpty;

  /// "0 followers", "1 follower", "1,204 followers", or "— followers".
  String get followersLabelText => followersLabel(followersCount);

  Seller copyWith({int? followersCount, bool? isFollowing}) {
    return Seller(
      id: id,
      shopName: shopName,
      description: description,
      phone: phone,
      address: address,
      barangay: barangay,
      shopImage: shopImage,
      produceType: produceType,
      location: location,
      openingTime: openingTime,
      closingTime: closingTime,
      isOpen: isOpen,
      ratingSummary: ratingSummary,
      followersCount: followersCount ?? this.followersCount,
      isFollowing: isFollowing ?? this.isFollowing,
    );
  }

  /// True once the shop can be shown on a map.
  bool get hasMapLocation => location != null;

  /// "4.8", or an em dash when the shop has no reviews yet.
  String get rating => ratingSummary.averageLabel;

  int get reviewCount => ratingSummary.reviewCount;

  factory Seller.fromJson(Map<String, dynamic> json) {
    return Seller(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id'].toString()) ?? 0,
      shopName: json['shop_name']?.toString() ?? json['name']?.toString() ?? 'Seller Shop',
      description: json['description']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      barangay: json['barangay']?.toString() ?? '',
      shopImage: json['shop_image']?.toString() ?? json['image']?.toString(),
      produceType: (json['produce_type'] ?? json['category'])?.toString() ?? '',
      location: GeoPoint.tryParse(json['latitude'], json['longitude']),
      openingTime: json['opening_time']?.toString() ?? '',
      closingTime: json['closing_time']?.toString() ?? '',
      isOpen: json['is_open'] is bool ? json['is_open'] as bool : null,
      ratingSummary: SellerRatingSummary.fromJson(json),
      followersCount: parseFollowersCount(json['followers_count']),
      isFollowing: json['is_following'] == true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'shop_name': shopName,
      'description': description,
      'phone': phone,
      'address': address,
      'shop_image': shopImage,
      if (location != null) 'latitude': location!.latitude.toStringAsFixed(6),
      if (location != null) 'longitude': location!.longitude.toStringAsFixed(6),
    };
  }
}

/// The farm / business location of one shop, as returned by
/// `/api/sellers/{id}/location/`.
///
/// Deliberately narrow: only what a buyer needs to find the farm on the map.
class SellerLocation {
  final int sellerId;
  final String shopName;
  final String address;
  final GeoPoint? point;

  const SellerLocation({
    required this.sellerId,
    this.shopName = '',
    this.address = '',
    this.point,
  });

  bool get hasMapLocation => point != null;

  /// The address when there is one, otherwise the raw coordinates.
  String get displayLabel {
    if (address.trim().isNotEmpty) return address.trim();
    return point?.formattedCoordinates ?? '';
  }

  factory SellerLocation.fromJson(Map<String, dynamic> json) {
    return SellerLocation(
      sellerId: json['id'] is int
          ? json['id'] as int
          : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      shopName: json['shop_name']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      point: GeoPoint.tryParse(json['latitude'], json['longitude']),
    );
  }
}

/// The shop's follower figures as the backend reports them after a follow or
/// unfollow, returned by `/api/sellers/{id}/follow/`.
///
/// This is the authoritative result the optimistic UI reconciles against — the
/// app never keeps its own running total.
class SellerFollowState {
  final int sellerId;
  final int followersCount;
  final bool isFollowing;

  const SellerFollowState({
    required this.sellerId,
    required this.followersCount,
    required this.isFollowing,
  });

  factory SellerFollowState.fromJson(Map<String, dynamic> json) {
    return SellerFollowState(
      sellerId: json['seller_id'] is int
          ? json['seller_id'] as int
          : int.tryParse(json['seller_id']?.toString() ?? '') ?? 0,
      followersCount: parseFollowersCount(json['followers_count']) ?? 0,
      isFollowing: json['is_following'] == true,
    );
  }
}
