import 'geo_point.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// One location fix as returned by `/api/orders/{id}/meetup-location/`.
class MeetupFix {
  final GeoPoint point;

  /// GPS accuracy radius in metres, when the phone reported one.
  final double? accuracy;

  /// When the buyer confirmed the pin (meet-up point) or sent the fix (live).
  final DateTime? time;

  /// Live fixes only: true when the buyer's phone has not reported for a
  /// while, so the pin may no longer be where they are.
  final bool isStale;

  const MeetupFix({
    required this.point,
    this.accuracy,
    this.time,
    this.isStale = false,
  });

  static MeetupFix? tryParse(dynamic json, {String timeKey = 'updated_at'}) {
    if (json is! Map) return null;
    final point = GeoPoint.tryParse(json['latitude'], json['longitude']);
    if (point == null) return null;
    final time = json[timeKey] == null
        ? null
        : DateTime.tryParse(json[timeKey].toString())?.toLocal();
    return MeetupFix(
      point: point,
      accuracy: GeoPoint.parseCoordinate(json['accuracy']),
      time: time,
      isStale: json['is_stale'] == true,
    );
  }
}

/// The meet-up location of one order, as the current viewer may see it.
///
/// The server decides what is included: a seller only receives [liveLocation]
/// while the buyer is sharing it, and nothing once the order has ended.
class MeetupLocationState {
  final int orderId;
  final String orderStatus;
  final bool orderActive;

  /// 'buyer' or 'seller'.
  final String viewerRole;

  /// The buyer tapped "Ready for Meet-Up" and confirmed a pin.
  final bool buyerReady;
  final MeetupFix? meetupPoint;

  final bool sharingEnabled;
  final DateTime? sharingExpiresAt;
  final MeetupFix? liveLocation;

  /// Straight-line distance from the seller's store pin (seller view only).
  final double? distanceFromStoreKm;

  const MeetupLocationState({
    required this.orderId,
    this.orderStatus = '',
    this.orderActive = true,
    this.viewerRole = 'buyer',
    this.buyerReady = false,
    this.meetupPoint,
    this.sharingEnabled = false,
    this.sharingExpiresAt,
    this.liveLocation,
    this.distanceFromStoreKm,
  });

  bool get isSellerView => viewerRole == 'seller';

  /// Where the buyer is best known to be: live when shared, else the pin.
  MeetupFix? get bestBuyerFix => liveLocation ?? meetupPoint;

  factory MeetupLocationState.fromJson(Map<String, dynamic> json) {
    return MeetupLocationState(
      orderId: int.tryParse('${json['order_id']}') ?? 0,
      orderStatus: json['order_status']?.toString() ?? '',
      orderActive: json['order_active'] != false,
      viewerRole: json['viewer_role']?.toString() ?? 'buyer',
      buyerReady: json['buyer_ready'] == true,
      meetupPoint: MeetupFix.tryParse(json['meetup_point'], timeKey: 'confirmed_at'),
      sharingEnabled: json['location_sharing_enabled'] == true,
      sharingExpiresAt: json['sharing_expires_at'] == null
          ? null
          : DateTime.tryParse(json['sharing_expires_at'].toString())?.toLocal(),
      liveLocation: MeetupFix.tryParse(json['live_location']),
      distanceFromStoreKm: GeoPoint.parseCoordinate(json['distance_from_store_km']),
    );
  }
}

/// "Just now", "3 minutes ago", "1 hour ago" — short and plain for the
/// seller's "last updated" line.
String meetupTimeAgo(DateTime? time, {DateTime? now}) {
  if (time == null) return l10n.unknown;
  final diff = (now ?? DateTime.now()).difference(time);
  if (diff.inSeconds < 45) return l10n.justNow;
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes < 1 ? 1 : diff.inMinutes;
    return m == 1 ? l10n.n1MinuteAgo : l10n.minutesAgo(m);
  }
  final h = diff.inHours;
  return h == 1 ? l10n.n1HourAgo : l10n.hoursAgo(h);
}

/// "250 m away" / "1.4 km away".
String meetupDistanceLabel(double km) {
  if (km < 1) return l10n.mAway((km * 1000).round());
  return l10n.kmAway(km.toStringAsFixed(km < 10 ? 1 : 0));
}
