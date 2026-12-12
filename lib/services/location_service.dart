import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/geo_point.dart';
import 'api_service.dart';
import 'package:bagsak_ani/localization/l10n.dart';

class LocationCoordinates {
  final double latitude;
  final double longitude;
  final double? accuracy;
  final String source; // 'GPS', 'SAVED_ADDRESS', 'DEFAULT'

  const LocationCoordinates({
    required this.latitude,
    required this.longitude,
    this.accuracy,
    this.source = 'GPS',
  });
}

class LocationService {
  static final LocationService _instance = LocationService._internal();
  factory LocationService() => _instance;
  LocationService._internal();

  final ApiService _api = ApiService();

  // Default fallback coordinates: Poblacion, Barotac Nuevo, Iloilo
  static const double defaultLatitude = 10.8933;
  static const double defaultLongitude = 122.7058;
  static const String defaultBarangay = 'Poblacion';
  static const String defaultCity = 'Barotac Nuevo';
  static const String defaultProvince = 'Iloilo';

  LocationCoordinates? _lastKnownCoordinates;
  LocationCoordinates? get lastKnownCoordinates => _lastKnownCoordinates;

  /// Official coverage: 4th Congressional District of Iloilo (1 Component City, 7 Municipalities)
  static const List<String> district4Municipalities = [
    'Passi City',
    'Anilao',
    'Banate',
    'Barotac Nuevo',
    'Dingle',
    'Dueñas',
    'Dumangas',
    'San Enrique',
  ];

  static const Map<String, Map<String, double>> district4Centers = {
    'Passi City': {'latitude': 11.1052, 'longitude': 122.6417},
    'Anilao': {'latitude': 10.9789, 'longitude': 122.7512},
    'Banate': {'latitude': 11.0013, 'longitude': 122.8186},
    'Barotac Nuevo': {'latitude': 10.8940, 'longitude': 122.7034},
    'Dingle': {'latitude': 11.0020, 'longitude': 122.6710},
    'Dueñas': {'latitude': 11.0664, 'longitude': 122.6148},
    'Dumangas': {'latitude': 10.8286, 'longitude': 122.7121},
    'San Enrique': {'latitude': 11.0772, 'longitude': 122.6738},
  };

  /// Preset agricultural locations in 4th District of Iloilo
  static const List<Map<String, dynamic>> presetLocations = [
    {
      'name': 'Barotac Nuevo Public Market, Barotac Nuevo',
      'barangay': 'Poblacion',
      'municipality': 'Barotac Nuevo',
      'city': 'Barotac Nuevo',
      'province': 'Iloilo',
      'latitude': 10.8940,
      'longitude': 122.7034,
    },
    {
      'name': 'Passi City Agri-Trade Center, Passi City',
      'barangay': 'Poblacion Ilawod',
      'municipality': 'Passi City',
      'city': 'Passi City',
      'province': 'Iloilo',
      'latitude': 11.1052,
      'longitude': 122.6417,
    },
    {
      'name': 'Dumangas Coastal Agricultural Hub, Dumangas',
      'barangay': 'Ilaya 1st',
      'municipality': 'Dumangas',
      'city': 'Dumangas',
      'province': 'Iloilo',
      'latitude': 10.8286,
      'longitude': 122.7121,
    },
    {
      'name': 'Dingle Central Agri-Produce, Dingle',
      'barangay': 'Poblacion',
      'municipality': 'Dingle',
      'city': 'Dingle',
      'province': 'Iloilo',
      'latitude': 11.0020,
      'longitude': 122.6710,
    },
    {
      'name': 'Banate Fish and Farm Exchange, Banate',
      'barangay': 'Poblacion',
      'municipality': 'Banate',
      'city': 'Banate',
      'province': 'Iloilo',
      'latitude': 11.0013,
      'longitude': 122.8186,
    },
    {
      'name': 'Dueñas Farm Center, Dueñas',
      'barangay': 'Poblacion',
      'municipality': 'Dueñas',
      'city': 'Dueñas',
      'province': 'Iloilo',
      'latitude': 11.0664,
      'longitude': 122.6148,
    },
    {
      'name': 'Anilao Farmers Market, Anilao',
      'barangay': 'Poblacion',
      'municipality': 'Anilao',
      'city': 'Anilao',
      'province': 'Iloilo',
      'latitude': 10.9789,
      'longitude': 122.7512,
    },
    {
      'name': 'San Enrique Agricultural Market, San Enrique',
      'barangay': 'Poblacion',
      'municipality': 'San Enrique',
      'city': 'San Enrique',
      'province': 'Iloilo',
      'latitude': 11.0772,
      'longitude': 122.6738,
    },
  ];

  /// Returns the best immediately available coordinates without waiting for a
  /// live GPS fix or permission prompt: in-memory last known -> cached ->
  /// default Barotac Nuevo coordinates. Keeps initial feed loads fast.
  Future<LocationCoordinates> getInitialLocation() async {
    if (_lastKnownCoordinates != null) return _lastKnownCoordinates!;
    final cached = await _getCachedLocation();
    if (cached != null) {
      _lastKnownCoordinates = cached;
      return cached;
    }
    const fallback = LocationCoordinates(
      latitude: defaultLatitude,
      longitude: defaultLongitude,
      source: 'DEFAULT',
    );
    _lastKnownCoordinates = fallback;
    return fallback;
  }

  /// Obtains the best available coordinates using the 3-step fallback:
  /// 1. Real-time GPS location via Geolocator
  /// 2. Cached/Saved location coordinates
  /// 3. Default regional coordinates (Barotac Nuevo, Iloilo)
  Future<LocationCoordinates> getCurrentLocation({bool syncToBackend = true}) async {
    try {
      const permissionTimeout = Duration(seconds: 4);
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled()
          .timeout(permissionTimeout);
      if (serviceEnabled) {
        LocationPermission permission = await Geolocator.checkPermission()
            .timeout(permissionTimeout);
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission()
              .timeout(permissionTimeout);
        }

        if (permission == LocationPermission.always ||
            permission == LocationPermission.whileInUse) {
          Position pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 5),
            ),
          );

          final coords = LocationCoordinates(
            latitude: pos.latitude,
            longitude: pos.longitude,
            accuracy: pos.accuracy,
            source: 'GPS',
          );
          _lastKnownCoordinates = coords;
          _saveCachedLocation(coords);

          if (syncToBackend) {
            syncBuyerLocation(coords.latitude, coords.longitude, coords.accuracy);
          }
          return coords;
        }
      }
    } catch (e) {
      debugPrint('[LocationService] GPS acquisition skipped or timed out: $e');
    }

    // Fallback 1: Cached location
    final cached = await _getCachedLocation();
    if (cached != null) {
      _lastKnownCoordinates = cached;
      return cached;
    }

    // Fallback 2: Default regional location (Barotac Nuevo)
    const fallback = LocationCoordinates(
      latitude: defaultLatitude,
      longitude: defaultLongitude,
      source: 'DEFAULT',
    );
    _lastKnownCoordinates = fallback;
    return fallback;
  }

  /// Syncs buyer coordinates to the BagsakAni backend.
  /// PRIVACY GUARANTEE: Never exposed to sellers; strictly internal for recommendation.
  Future<bool> syncBuyerLocation(double latitude, double longitude, [double? accuracy, String? municipality]) async {
    try {
      final body = <String, dynamic>{
        'latitude': latitude,
        'longitude': longitude,
      };
      if (accuracy != null) {
        body['accuracy'] = accuracy;
      }
      if (municipality != null) {
        body['municipality'] = municipality;
      }
      final res = await _api.post('/api/users/location/', body: body);
      return res is Map && res['status'] == 'ok';
    } catch (e) {
      debugPrint('[LocationService] Failed to sync location to backend: $e');
      return false;
    }
  }

  /// Sets user selected 4th District municipality (Level 4 fallback)
  Future<bool> setMunicipality(String municipality) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('selected_municipality', municipality);
      final center = district4Centers[municipality];
      if (center != null) {
        await syncBuyerLocation(
          center['latitude']!,
          center['longitude']!,
          null,
          municipality,
        );
      }
      return true;
    } catch (e) {
      debugPrint('[LocationService] Failed to set municipality: $e');
      return false;
    }
  }

  /// Retrieves user selected 4th District municipality
  Future<String?> getSelectedMunicipality() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('selected_municipality');
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveCachedLocation(LocationCoordinates coords) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('last_lat', coords.latitude);
      await prefs.setDouble('last_lon', coords.longitude);
      await prefs.setString('last_source', coords.source);
    } catch (_) {}
  }

  Future<LocationCoordinates?> _getCachedLocation() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lat = prefs.getDouble('last_lat');
      final lon = prefs.getDouble('last_lon');
      final src = prefs.getString('last_source') ?? 'SAVED_ADDRESS';
      if (lat != null && lon != null) {
        return LocationCoordinates(latitude: lat, longitude: lon, source: src);
      }
    } catch (_) {}
    return null;
  }
}

final LocationService locationService = LocationService();

/// What the device is currently willing to give us, resolved once per request
/// so the app never nags the buyer with repeated permission dialogs.
enum LocationPermissionState {
  /// Foreground (or always) permission granted and location services are on.
  granted,

  /// The buyer said no this time. They can still pick a location manually.
  denied,

  /// Permanently denied — only the OS settings screen can undo this, so we
  /// must never ask again.
  deniedForever,

  /// Permission is fine but the device's location services are switched off.
  serviceDisabled,

  /// The platform cannot report a location at all (e.g. no GPS hardware).
  unavailable,
}

/// A device-location failure carrying a message that is safe to show a buyer.
class LocationUnavailableException implements Exception {
  final String message;
  final LocationPermissionState state;

  const LocationUnavailableException(this.message, this.state);

  @override
  String toString() => message;
}

extension LocationPermissionMessages on LocationPermissionState {
  /// The friendly explanation shown when GPS cannot be used. Every one of
  /// these points the buyer at manual map selection instead of dead-ending.
  String get message {
    switch (this) {
      case LocationPermissionState.granted:
        return '';
      case LocationPermissionState.denied:
        return l10n.locationPermissionWasNotGrantedYou;
      case LocationPermissionState.deniedForever:
        return l10n.locationPermissionIsTurnedOffFor;
      case LocationPermissionState.serviceDisabled:
        return l10n.locationServicesAreTurnedOffYou;
      case LocationPermissionState.unavailable:
        return l10n.yourCurrentLocationIsUnavailableRight;
    }
  }
}

extension LocationServiceMapSupport on LocationService {
  /// Resolves the current permission state, asking the buyer at most once.
  ///
  /// PRIVACY: this is only ever called from an explicit user action (the
  /// "Use My Current Location" button) — BagsakAni never tracks a buyer or a
  /// seller in the background.
  ///
  /// With [allowPrompt] false the current permission is only *checked*: a
  /// buyer who has not granted it yet is reported as denied without showing
  /// the system dialog again.
  Future<LocationPermissionState> ensurePermission({bool allowPrompt = true}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return LocationPermissionState.serviceDisabled;
      }

      var permission = await Geolocator.checkPermission();

      if (permission == LocationPermission.deniedForever) {
        // Asking again is a no-op on every platform; don't pester the buyer.
        return LocationPermissionState.deniedForever;
      }

      if (permission == LocationPermission.denied && allowPrompt) {
        permission = await Geolocator.requestPermission();
      }

      switch (permission) {
        case LocationPermission.always:
        case LocationPermission.whileInUse:
          return LocationPermissionState.granted;
        case LocationPermission.deniedForever:
          return LocationPermissionState.deniedForever;
        case LocationPermission.denied:
          return LocationPermissionState.denied;
        case LocationPermission.unableToDetermine:
          return LocationPermissionState.unavailable;
      }
    } catch (e) {
      debugPrint('[LocationService] Permission check failed: $e');
      return LocationPermissionState.unavailable;
    }
  }

  /// One-shot GPS fix for the map picker.
  ///
  /// Throws [LocationUnavailableException] with a buyer-friendly message when
  /// permission is refused, services are off, or the fix times out. Nothing is
  /// synced to the backend from here — this coordinate is only used to move
  /// the map; it becomes an order location only once the buyer confirms.
  Future<GeoPoint> getCurrentPoint({
    Duration timeLimit = const Duration(seconds: 12),
    bool allowPrompt = true,
  }) async {
    final state = await ensurePermission(allowPrompt: allowPrompt);
    if (state != LocationPermissionState.granted) {
      throw LocationUnavailableException(state.message, state);
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeLimit,
        ),
      );

      final point = GeoPoint.tryCreate(position.latitude, position.longitude);
      if (point == null) {
        throw const LocationUnavailableException(
          'Your device reported an invalid location. '
          'Please select your location manually on the map.',
          LocationPermissionState.unavailable,
        );
      }
      return point;
    } on LocationUnavailableException {
      rethrow;
    } catch (e) {
      debugPrint('[LocationService] GPS fix failed: $e');
      throw const LocationUnavailableException(
        'Could not get your current location. '
        'Please try again or select your location manually on the map.',
        LocationPermissionState.unavailable,
      );
    }
  }
}
