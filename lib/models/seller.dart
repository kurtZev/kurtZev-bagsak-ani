import 'geo_point.dart';
import 'review.dart';
import 'package:bagsak_ani/localization/l10n.dart';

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
  if (count == null) return l10n.followers2;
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

/// The seller's active paid plan as the backend reports it: `'premium'`,
/// `'pro'`, or null for anything else (trial, free, missing).
String? parsePaidPlan(dynamic raw) {
  final value = raw?.toString().trim().toLowerCase();
  return value == 'premium' || value == 'pro' ? value : null;
}

/// The public badge for a paid plan: "Premium Seller" or "Pro Seller". Null
/// for every other plan, so no badge is ever shown without a real plan.
String? paidPlanBadgeLabel(String? paidPlan) => switch (paidPlan) {
      'premium' => 'Premium Seller',
      'pro' => 'Pro Seller',
      _ => null,
    };

/// The owning account's id: `user_id`, or the nested `user` object the public
/// shop payload carries.
int? _parseOwnerId(Map<String, dynamic> json) {
  final user = json['user'];
  final raw = json['user_id'] ?? (user is Map ? user['id'] : user);
  if (raw is int) return raw;
  return int.tryParse(raw?.toString() ?? '');
}

class Seller {
  final int id;

  /// The account that owns this shop. Following the shop is following this
  /// account, and its followers / following lists are read by this id. Null
  /// when the payload did not carry the owner.
  final int? userId;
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

  /// Shops the owner's account follows, counted by the backend. Null when the
  /// payload did not carry it.
  final int? followingCount;

  /// The store banner, resolved to a loadable URL. Empty when the seller has
  /// none, or when buyers may not see it (the backend only sends it while the
  /// seller holds an active Pro or Premium plan).
  final String bannerImage;

  /// The seller passed the admin review of their application, as reported by
  /// the backend's `is_verified`. Null when the payload did not carry it.
  final bool? isVerified;

  /// `'premium'` or `'pro'` while the seller holds that active plan, else
  /// null. Drives the paid-plan badge; trial and free sellers get none.
  final String? paidPlan;

  /// The farm's delivery days as one line from the backend, e.g. "Delivers:
  /// Tue, Fri · order by 5 PM the day before". Empty when not set: hidden.
  final String deliverySchedule;

  /// Orders with this farm's goods completed in the app ("verified sales").
  /// Null when the server did not send it.
  final int? verifiedSales;

  Seller({
    required this.id,
    this.userId,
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
    this.followingCount,
    this.bannerImage = '',
    this.isVerified,
    this.paidPlan,
    this.deliverySchedule = '',
    this.verifiedSales,
  });

  /// The shop bio exactly as the seller saved it, with surrounding whitespace
  /// removed. Empty when they have not written one — the shop screen then
  /// renders nothing at all.
  String get bio => description.trim();

  bool get hasBio => bio.isNotEmpty;

  /// "0 followers", "1 follower", "1,204 followers", or "— followers".
  String get followersLabelText => followersLabel(followersCount);

  Seller copyWith({int? followersCount, bool? isFollowing, int? followingCount}) {
    return Seller(
      id: id,
      userId: userId,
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
      followingCount: followingCount ?? this.followingCount,
      bannerImage: bannerImage,
      isVerified: isVerified,
      paidPlan: paidPlan,
      deliverySchedule: deliverySchedule,
      verifiedSales: verifiedSales,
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
      userId: _parseOwnerId(json),
      shopName: json['shop_name']?.toString() ?? json['name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      // Buyers get only the pickup area (barangay, town); the full address
      // is for the seller, staff and buyers with an order (owner 2026-12-10).
      address: (json['address'] ?? json['pickup_area'])?.toString() ?? '',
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
      followingCount: parseFollowersCount(json['following_count']),
      bannerImage: resolveMediaUrl(json['banner_image']?.toString()),
      isVerified: json['is_verified'] is bool ? json['is_verified'] as bool : null,
      paidPlan: parsePaidPlan(json['paid_plan']),
      deliverySchedule: json['delivery_schedule']?.toString().trim() ?? '',
      verifiedSales: int.tryParse(json['verified_sales_count']?.toString() ?? ''),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      if (userId != null) 'user_id': userId,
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
      // Buyers get only the pickup area (barangay, town); the full address
      // is for the seller, staff and buyers with an order (owner 2026-12-10).
      address: (json['address'] ?? json['pickup_area'])?.toString() ?? '',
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
