import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';

import '../models/geo_point.dart';
import '../models/meetup_location.dart';
import 'api_service.dart';
import 'location_service.dart';

/// A meet-up location request the server refused or could not answer, with a
/// message that is safe to show.
class MeetupLocationException implements Exception {
  final String message;
  final int? statusCode;

  /// The state the server returned alongside the refusal, when it sent one
  /// (e.g. the order has just been completed).
  final MeetupLocationState? current;

  const MeetupLocationException(this.message, {this.statusCode, this.current});

  /// The order ended, sharing was switched off, or the order is not ours —
  /// either way the app must stop sending.
  bool get mustStopSharing =>
      statusCode == 404 || statusCode == 409 || statusCode == 403;

  @override
  String toString() => message;
}

/// Flutter side of `/api/orders/{id}/meetup-location/…`.
///
/// Everything goes through Django: the server decides who may read or write
/// an order's location — the app never filters it.
class MeetupLocationService {
  MeetupLocationService({ApiService? api}) : _api = api ?? ApiService();

  final ApiService _api;

  static String _base(int orderId) => '/api/orders/$orderId/meetup-location/';

  /// GET — the buyer's own data, or what the order's seller may see.
  Future<MeetupLocationState> fetch(int orderId) =>
      _call(() => _api.get(_base(orderId)), unwrap: false);

  /// POST confirm/ — "Ready for Meet-Up" with the pin the buyer chose.
  Future<MeetupLocationState> confirm(
    int orderId,
    GeoPoint point, {
    double? accuracy,
    bool shareLiveLocation = false,
  }) =>
      _call(() => _api.post('${_base(orderId)}confirm/', body: {
            ..._coords(point, accuracy),
            'share_live_location': shareLiveLocation,
          }));

  /// POST sharing/ — start or stop live sharing.
  Future<MeetupLocationState> setSharing(int orderId, bool enabled) => _call(
      () => _api.post('${_base(orderId)}sharing/', body: {'enabled': enabled}));

  /// POST live/ — the latest GPS fix while sharing.
  Future<MeetupLocationState> sendLive(int orderId, GeoPoint point, {double? accuracy}) =>
      _call(() => _api.post('${_base(orderId)}live/', body: _coords(point, accuracy)));

  static Map<String, dynamic> _coords(GeoPoint point, double? accuracy) => {
        'latitude': point.latitude.toStringAsFixed(6),
        'longitude': point.longitude.toStringAsFixed(6),
        if (accuracy != null && accuracy.isFinite && accuracy >= 0)
          'accuracy': double.parse(accuracy.clamp(0, 50000).toStringAsFixed(1)),
      };

  Future<MeetupLocationState> _call(
    Future<dynamic> Function() request, {
    bool unwrap = true,
  }) async {
    try {
      final response = await request();
      final body = unwrap && response is Map<String, dynamic>
          ? response['meetup_location']
          : response;
      if (body is Map<String, dynamic>) return MeetupLocationState.fromJson(body);
      throw const MeetupLocationException(
          'Buyer location is temporarily unavailable.');
    } on ApiException catch (e) {
      final data = e.data;
      MeetupLocationState? current;
      String message;
      if (data is Map && data['meetup_location'] is Map<String, dynamic>) {
        current = MeetupLocationState.fromJson(
            data['meetup_location'] as Map<String, dynamic>);
      }
      if (data is Map && data['error'] != null) {
        message = data['error'].toString();
      } else if (e.statusCode == 404) {
        message = 'Meet-up location is not available for this order.';
      } else if (e.statusCode == 429) {
        message = 'Too many location updates. Please wait a moment.';
      } else if (e.statusCode == 400) {
        message = 'That location could not be used. Please try again.';
      } else if ((e.statusCode ?? 0) >= 500) {
        message = 'The server is not responding right now. Please try again shortly.';
      } else {
        message = e.message;
      }
      throw MeetupLocationException(message, statusCode: e.statusCode, current: current);
    } on MeetupLocationException {
      rethrow;
    } catch (_) {
      throw const MeetupLocationException(
          'No internet connection. Please check your connection and try again.');
    }
  }
}

final MeetupLocationService meetupLocationService = MeetupLocationService();

/// Sends the buyer's GPS position to Django while they travel to a meet-up.
///
/// Battery and data are protected by sending only when it matters:
///   * a new fix is sent once the buyer has moved [minDistanceMeters] and at
///     least [minInterval] has passed since the last one;
///   * when standing still, one refresh every [heartbeatInterval] keeps the
///     seller's "last updated" honest.
///
/// Tracking is foreground-only: the position stream is paused while the app
/// is in the background and resumed when it returns. A session ends when the
/// buyer stops sharing, logs out, or the server answers that the order has
/// ended / sharing is off / the 3-hour limit passed.
class MeetupLiveSharing extends ChangeNotifier with WidgetsBindingObserver {
  MeetupLiveSharing._();
  static final MeetupLiveSharing instance = MeetupLiveSharing._();

  static const Duration minInterval = Duration(seconds: 15);
  static const Duration heartbeatInterval = Duration(minutes: 2);
  static const int minDistanceMeters = 25;

  /// Fixes worse than this are not sent: they would put the pin in the
  /// wrong barangay. The buyer is told GPS is weak instead.
  static const double maxUsableAccuracyMeters = 1000;

  int? _orderId;
  StreamSubscription<Position>? _positions;
  Timer? _heartbeat;
  Position? _lastPosition;
  Position? _lastSentPosition;
  DateTime? _lastSentAt;
  bool _sending = false;
  bool _observing = false;
  bool _pausedInBackground = false;

  String? _problem;
  MeetupLocationState? _lastState;

  int? get activeOrderId => _orderId;
  bool isSharing(int orderId) => _orderId == orderId;
  DateTime? get lastSentAt => _lastSentAt;
  MeetupLocationState? get lastState => _lastState;

  /// A temporary problem to show the buyer (weak GPS, offline). Cleared as
  /// soon as a fix goes through.
  String? get problem => _problem;

  /// Starts sending fixes for [orderId]. The server must already have
  /// sharing switched on. Throws [LocationUnavailableException] when the
  /// phone cannot give a location; never asks for permission when
  /// [allowPrompt] is false (used when resuming a session).
  Future<void> start(int orderId, {bool allowPrompt = true}) async {
    final state = await locationService.ensurePermission(allowPrompt: allowPrompt);
    if (state != LocationPermissionState.granted) {
      throw LocationUnavailableException(_permissionMessage(state), state);
    }
    if (_orderId != null && _orderId != orderId) _stopLocal();
    if (_orderId == orderId && _positions != null) return;

    _orderId = orderId;
    _problem = null;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    _subscribe();
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) => _onHeartbeat());
    notifyListeners();

    // Send a first fix straight away so the seller sees the buyer at once.
    try {
      final first = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      _onPosition(first, force: true);
    } catch (_) {
      // The stream will deliver one; the buyer sees a problem only if it
      // keeps failing.
    }
  }

  /// Stops sending and tells the server to hide the live location.
  Future<MeetupLocationState?> stop(int orderId) async {
    if (_orderId == orderId) _stopLocal();
    final state = await meetupLocationService.setSharing(orderId, false);
    _lastState = state;
    notifyListeners();
    return state;
  }

  /// Ends any session on this device without a server call (logout).
  void stopAll() => _stopLocal();

  void _stopLocal() {
    _positions?.cancel();
    _positions = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    _orderId = null;
    _lastPosition = null;
    _lastSentPosition = null;
    _lastSentAt = null;
    _problem = null;
    _pausedInBackground = false;
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
    notifyListeners();
  }

  void _subscribe() {
    _positions?.cancel();
    _positions = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: minDistanceMeters,
      ),
    ).listen(
      _onPosition,
      onError: (Object e) {
        _problem = e is LocationServiceDisabledException
            ? 'GPS is turned off. Turn it on so your seller can see where you are.'
            : 'Unable to get your current location. Please make sure GPS is enabled.';
        notifyListeners();
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_orderId == null) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      // Foreground-only: no tracking while BagsakAni is not on screen.
      _positions?.cancel();
      _positions = null;
      _pausedInBackground = true;
    } else if (state == AppLifecycleState.resumed && _pausedInBackground) {
      _pausedInBackground = false;
      _subscribe();
    }
  }

  void _onHeartbeat() {
    final last = _lastPosition;
    final sentAt = _lastSentAt;
    if (last == null || _pausedInBackground) return;
    if (sentAt == null || DateTime.now().difference(sentAt) >= heartbeatInterval) {
      _send(last);
    }
  }

  void _onPosition(Position position, {bool force = false}) {
    _lastPosition = position;
    if (position.accuracy > maxUsableAccuracyMeters) {
      _problem = 'Your GPS signal is weak. Move to an open area for a better location.';
      notifyListeners();
      return;
    }
    final sentAt = _lastSentAt;
    final sent = _lastSentPosition;
    if (!force && sentAt != null && sent != null) {
      final elapsed = DateTime.now().difference(sentAt);
      final moved = Geolocator.distanceBetween(
          sent.latitude, sent.longitude, position.latitude, position.longitude);
      final dueForMove = elapsed >= minInterval && moved >= minDistanceMeters;
      final dueForHeartbeat = elapsed >= heartbeatInterval;
      if (!dueForMove && !dueForHeartbeat) return;
    }
    _send(position);
  }

  Future<void> _send(Position position) async {
    final orderId = _orderId;
    final point = GeoPoint.tryCreate(position.latitude, position.longitude);
    if (orderId == null || point == null || _sending) return;
    _sending = true;
    try {
      final state = await meetupLocationService.sendLive(
        orderId,
        point,
        accuracy: position.accuracy,
      );
      if (_orderId != orderId) return;
      _lastState = state;
      _lastSentAt = DateTime.now();
      _lastSentPosition = position;
      _problem = null;
      notifyListeners();
    } on MeetupLocationException catch (e) {
      if (_orderId != orderId) return;
      if (e.mustStopSharing) {
        _lastState = e.current ?? _lastState;
        _stopLocal();
      } else {
        // Offline / server busy: keep the session; the next fix retries.
        _problem = e.message;
        notifyListeners();
      }
    } finally {
      _sending = false;
    }
  }

  static String _permissionMessage(LocationPermissionState state) {
    switch (state) {
      case LocationPermissionState.serviceDisabled:
        return 'Unable to get your current location. '
            'Please make sure GPS is enabled and try again.';
      case LocationPermissionState.unavailable:
        return 'Your current location is unavailable right now. Please try again.';
      case LocationPermissionState.denied:
      case LocationPermissionState.deniedForever:
      case LocationPermissionState.granted:
        return 'Location access is required to share your meet-up location with the seller.';
    }
  }

  @visibleForTesting
  void debugReset() => _stopLocal();
}

final MeetupLiveSharing meetupLiveSharing = MeetupLiveSharing.instance;
