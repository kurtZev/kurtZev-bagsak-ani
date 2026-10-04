import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../models/geo_point.dart';
import 'map_service.dart';

/// A route drawn inside the app when external navigation is unavailable.
class InAppRoute {
  final List<GeoPoint> points;

  /// Road distance in km, or the straight-line distance for an approximate
  /// route.
  final double distanceKm;

  /// Estimated travel time; null for an approximate route.
  final Duration? duration;

  /// True when no road route could be fetched and [points] is simply a
  /// straight line between the two locations.
  final bool isApproximate;

  const InAppRoute({
    required this.points,
    required this.distanceKm,
    this.duration,
    this.isApproximate = false,
  });

  /// "12 min" / "1 h 5 min", or empty when unknown.
  String get durationLabel {
    final d = duration;
    if (d == null) return '';
    final minutes = (d.inSeconds / 60).ceil();
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return rest == 0 ? '$hours h' : '$hours h $rest min';
  }
}

/// Directions from the buyer to a store's saved coordinates.
///
/// The destination is always the seller's pinned location and the origin is
/// always the buyer's real GPS fix (or left to the navigation app when the
/// buyer has not shared it) — nothing is ever made up.
class DirectionsService {
  static final DirectionsService _instance = DirectionsService._internal();
  factory DirectionsService() => _instance;
  DirectionsService._internal();

  static const Duration _timeout = Duration(seconds: 12);

  /// The universal directions link for [destination]. Without an [origin] the
  /// navigation app starts from the device's own location.
  Uri externalDirectionsUri({
    GeoPoint? origin,
    required GeoPoint destination,
  }) {
    String format(GeoPoint p) =>
        '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';

    return Uri.https(
      MapProviderConfig.externalDirectionsHost,
      MapProviderConfig.externalDirectionsPath,
      {
        'api': '1',
        if (origin != null) 'origin': format(origin),
        'destination': format(destination),
        'travelmode': 'driving',
      },
    );
  }

  /// Opens turn-by-turn navigation in an external app. Returns false when no
  /// app or browser could take the request, so the caller can fall back to the
  /// in-app route.
  Future<bool> openExternalNavigation({
    GeoPoint? origin,
    required GeoPoint destination,
  }) async {
    final uri = externalDirectionsUri(origin: origin, destination: destination);
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[DirectionsService] Could not open navigation: $e');
      return false;
    }
  }

  /// A road route for drawing inside the map. Falls back to a straight,
  /// clearly-approximate line when the routing service cannot be reached.
  Future<InAppRoute> fetchRoute({
    required GeoPoint origin,
    required GeoPoint destination,
  }) async {
    final path = '/route/v1/driving/'
        '${origin.longitude.toStringAsFixed(6)},${origin.latitude.toStringAsFixed(6)};'
        '${destination.longitude.toStringAsFixed(6)},${destination.latitude.toStringAsFixed(6)}';
    final uri = Uri.https(MapProviderConfig.routingHost, path, {
      'overview': 'full',
      'geometries': 'geojson',
    });

    try {
      final response = await http.get(uri, headers: const {
        'User-Agent': 'BagsakAni/1.0 (Iloilo agricultural marketplace)',
        'Accept': 'application/json',
      }).timeout(_timeout);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final route = parseOsrmRoute(jsonDecode(utf8.decode(response.bodyBytes)));
        if (route != null) return route;
      }
    } catch (e) {
      debugPrint('[DirectionsService] Route lookup failed: $e');
    }

    return straightLine(origin, destination);
  }

  /// The honest fallback: a straight line and its great-circle distance.
  static InAppRoute straightLine(GeoPoint origin, GeoPoint destination) {
    return InAppRoute(
      points: [origin, destination],
      distanceKm: origin.distanceKmTo(destination),
      isApproximate: true,
    );
  }

  /// Reads an OSRM `route` response; null when it holds no usable route.
  @visibleForTesting
  static InAppRoute? parseOsrmRoute(dynamic data) {
    if (data is! Map || data['code'] != 'Ok') return null;
    final routes = data['routes'];
    if (routes is! List || routes.isEmpty || routes.first is! Map) return null;

    final route = routes.first as Map;
    final geometry = route['geometry'];
    final coordinates = geometry is Map ? geometry['coordinates'] : null;
    if (coordinates is! List) return null;

    final points = <GeoPoint>[];
    for (final pair in coordinates) {
      // GeoJSON order is [longitude, latitude].
      if (pair is! List || pair.length < 2) continue;
      final point = GeoPoint.tryParse(pair[1], pair[0]);
      if (point != null) points.add(point);
    }
    if (points.length < 2) return null;

    final meters = GeoPoint.parseCoordinate(route['distance']);
    final seconds = GeoPoint.parseCoordinate(route['duration']);

    return InAppRoute(
      points: points,
      distanceKm: (meters ?? 0) / 1000,
      duration: seconds == null ? null : Duration(seconds: seconds.round()),
    );
  }
}

/// Shared directions service used throughout the app.
final DirectionsService directionsService = DirectionsService();
