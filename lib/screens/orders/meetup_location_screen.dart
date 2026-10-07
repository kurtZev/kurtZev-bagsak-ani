import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../models/geo_point.dart';
import '../../models/meetup_location.dart';
import '../../services/location_service.dart';
import '../../services/meetup_location_service.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/map/location_picker_map.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';

/// Buyer: "Ready for Meet-Up". Finds the buyer on the map, lets them nudge
/// the pin to the exact meeting spot, and confirms it to the seller.
///
/// Pops with the confirmed [MeetupLocationState], or null when cancelled.
class MeetupLocationScreen extends StatefulWidget {
  final int orderId;

  /// The pin confirmed earlier, when the buyer is changing it.
  final GeoPoint? initialPoint;

  const MeetupLocationScreen({super.key, required this.orderId, this.initialPoint});

  @override
  State<MeetupLocationScreen> createState() => _MeetupLocationScreenState();
}

class _MeetupLocationScreenState extends State<MeetupLocationScreen> {
  /// Above this the fix is shown as poor and the buyer is told to adjust.
  static const double _poorAccuracyMeters = 100;

  final GlobalKey<LocationPickerMapState> _mapKey = GlobalKey<LocationPickerMapState>();

  GeoPoint? _pin;
  GeoPoint? _gps;
  double? _gpsAccuracy;
  bool _locating = false;
  bool _saving = false;
  bool _shareLive = true;

  /// Why GPS cannot be used right now, or null when it can.
  LocationPermissionState? _locationIssue;
  String? _locationMessage;

  @override
  void initState() {
    super.initState();
    _pin = widget.initialPoint;
    _useCurrentLocation();
  }

  Future<void> _useCurrentLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      // Asks at most once; a permanent refusal is never re-prompted.
      final state = await locationService.ensurePermission();
      if (!mounted) return;
      if (state != LocationPermissionState.granted) {
        setState(() {
          _locationIssue = state;
          _locationMessage = state == LocationPermissionState.serviceDisabled
              ? 'Unable to get your current location. '
                  'Please make sure GPS is enabled and try again.'
              : 'Location access is required to share your meet-up location with the seller.';
        });
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.best,
          timeLimit: Duration(seconds: 20),
        ),
      );
      final point = GeoPoint.tryCreate(position.latitude, position.longitude);
      if (!mounted) return;
      if (point == null) throw const FormatException();
      setState(() {
        _gps = point;
        _gpsAccuracy = position.accuracy;
        _pin = point;
        _locationIssue = null;
        _locationMessage = null;
      });
      _mapKey.currentState?.moveTo(point, zoom: 17);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _locationIssue = LocationPermissionState.unavailable;
        _locationMessage = 'Unable to get your current location. '
            'Please make sure GPS is enabled and try again.';
      });
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _openSettings() async {
    try {
      if (_locationIssue == LocationPermissionState.serviceDisabled) {
        await Geolocator.openLocationSettings();
      } else {
        await Geolocator.openAppSettings();
      }
    } catch (_) {
      // Not available on every platform; the buyer can still use the map.
    }
  }

  /// The GPS accuracy only describes the pin while it still sits on the fix.
  double? get _pinAccuracy {
    final pin = _pin, gps = _gps, accuracy = _gpsAccuracy;
    if (pin == null || gps == null || accuracy == null) return null;
    final movedMeters = pin.distanceKmTo(gps) * 1000;
    return movedMeters <= 5 ? accuracy : null;
  }

  Future<void> _confirm() async {
    final pin = _pin;
    if (pin == null) {
      _show('Move the map to your meeting spot, or tap "Use My Current Location".');
      return;
    }
    if (_saving) return;
    setState(() => _saving = true);
    try {
      var state = await meetupLocationService.confirm(
        widget.orderId,
        pin,
        accuracy: _pinAccuracy,
        shareLiveLocation: _shareLive,
      );
      if (_shareLive) {
        try {
          await meetupLiveSharing.start(widget.orderId, allowPrompt: false);
        } on LocationUnavailableException catch (e) {
          // The pin is saved; only live updates are not possible. Turn the
          // server side off again so the seller is not shown "sharing".
          state = await meetupLocationService.setSharing(widget.orderId, false);
          _show('Meet-up location saved. ${e.message}');
        }
      }
      if (!mounted) return;
      Navigator.pop(context, state);
    } on MeetupLocationException catch (e) {
      _show(e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideAppSnackBar()
      ..showAppSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
  }

  @override
  Widget build(BuildContext context) {
    final gps = _gps;
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              children: [
                _header(context),
                Expanded(
                  child: ClipRRect(
                    child: LocationPickerMap(
                      key: _mapKey,
                      initialLocation: _pin,
                      markerLocation: _pin,
                      initialZoom: 17,
                      onLocationSelected: (p) => setState(() => _pin = p),
                      allowCurrentLocation: false,
                      allowLocationSelection: true,
                      showCentrePin: true,
                      showDeliveryMarker: true,
                      currentLocation: gps,
                      showCurrentLocation: gps != null,
                      accuracyCircles: [
                        if (gps != null && _gpsAccuracy != null)
                          MapAccuracyCircle(center: gps, radiusMeters: _gpsAccuracy!),
                      ],
                      deliveryLabel: 'Meet-up point',
                    ),
                  ),
                ),
                _bottomPanel(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 62,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.maybePop(context),
            tooltip: 'Back',
            icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
          ),
          Expanded(
            child: Text(
              'Meet-Up Location',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bottomPanel(BuildContext context) {
    final accuracy = _gpsAccuracy;
    final poor = accuracy != null && accuracy > _poorAccuracyMeters;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_locationMessage != null) ...[
            _notice(
              icon: Icons.location_off_outlined,
              color: AppColors.error,
              text: _locationMessage!,
              action: (_locationIssue == LocationPermissionState.deniedForever ||
                      _locationIssue == LocationPermissionState.serviceDisabled)
                  ? TextButton(onPressed: _openSettings, child: const Text('Open Settings'))
                  : null,
            ),
            const SizedBox(height: AppSpace.sm),
          ] else if (accuracy != null) ...[
            _notice(
              icon: poor ? Icons.gps_not_fixed : Icons.gps_fixed,
              color: poor ? AppColors.warning : AppColors.primaryGreen,
              text: poor
                  ? 'GPS accuracy is low (about ${accuracy.round()} m). '
                      'Drag the map so the pin sits on your meeting spot.'
                  : 'GPS accuracy: about ${accuracy.round()} m',
            ),
            const SizedBox(height: AppSpace.sm),
          ],
          Text(
            'Move the map so the pin sits exactly where you will meet the seller.',
            style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body, height: 1.35),
          ),
          const SizedBox(height: AppSpace.sm),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _shareLive,
            onChanged: _saving ? null : (v) => setState(() => _shareLive = v),
            title: Text(
              'Share my live location while I travel',
              style: TextStyle(
                color: AppColors.primaryText,
                fontSize: AppTextSize.body,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Text(
              'Your seller sees where you are until you stop sharing or the order ends.',
              style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.small),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _locating ? null : _useCurrentLocation,
              icon: _locating
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen),
                    )
                  : const Icon(Icons.my_location),
              label: const Text('Use My Current Location'),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _saving || _pin == null ? null : _confirm,
              icon: _saving
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                    )
                  : const Icon(Icons.check_circle_outline),
              label: const Text('Confirm Location'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _notice({
    required IconData icon,
    required Color color,
    required String text,
    Widget? action,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.35),
          ),
        ),
        ?action,
      ],
    );
  }
}

/// Seller: the buyer's live location (and agreed meet-up point) on a map that
/// refreshes itself every [pollInterval] while it is on screen.
class BuyerLiveLocationScreen extends StatefulWidget {
  final int orderId;
  final String buyerName;
  final MeetupLocationState? initialState;

  /// The seller's own store pin, when set — drawn for reference.
  final GeoPoint? storeLocation;

  static const Duration pollInterval = Duration(seconds: 15);

  const BuyerLiveLocationScreen({
    super.key,
    required this.orderId,
    this.buyerName = '',
    this.initialState,
    this.storeLocation,
  });

  @override
  State<BuyerLiveLocationScreen> createState() => _BuyerLiveLocationScreenState();
}

class _BuyerLiveLocationScreenState extends State<BuyerLiveLocationScreen>
    with WidgetsBindingObserver {
  final GlobalKey<LocationPickerMapState> _mapKey = GlobalKey<LocationPickerMapState>();

  late MeetupLocationState? _state = widget.initialState;
  bool _unavailable = false;
  bool _loading = false;
  DateTime? _lastLiveTime;

  GeoPoint? _sellerGps;
  bool _locatingSeller = false;

  /// Re-renders "x minutes ago" between polls.
  late final Stream<int> _ticker =
      Stream<int>.periodic(const Duration(seconds: 30), (i) => i);
  bool _active = true;

  /// Bumped whenever a poll loop starts, so a loop left over from before the
  /// app was backgrounded exits instead of running alongside the new one.
  int _pollGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastLiveTime = _state?.liveLocation?.time;
    _poll();
  }

  @override
  void dispose() {
    _active = false;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // No polling while the app is in the background.
    final wasActive = _active;
    _active = state == AppLifecycleState.resumed;
    if (_active && !wasActive && mounted) _poll();
  }

  Future<void> _poll() async {
    final generation = ++_pollGeneration;
    bool current() => mounted && _active && generation == _pollGeneration;
    while (current()) {
      await _refresh();
      if (!current()) break;
      // Stop polling once there is nothing live left to follow.
      final s = _state;
      if (s != null && !s.orderActive) break;
      await Future<void>.delayed(BuyerLiveLocationScreen.pollInterval);
    }
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final state = await meetupLocationService.fetch(widget.orderId);
      if (!mounted) return;
      final live = state.liveLocation;
      final isNewer = live?.time != null && live!.time != _lastLiveTime;
      setState(() {
        _state = state;
        _unavailable = false;
      });
      if (isNewer) {
        _lastLiveTime = live.time;
        _mapKey.currentState?.moveTo(live.point);
      }
    } on MeetupLocationException {
      if (mounted) setState(() => _unavailable = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showMyLocation() async {
    if (_locatingSeller) return;
    setState(() => _locatingSeller = true);
    try {
      final point = await locationService.getCurrentPoint();
      if (!mounted) return;
      setState(() => _sellerGps = point);
      final buyer = _state?.bestBuyerFix?.point;
      _mapKey.currentState?.fitPoints([point, ?buyer]);
    } on LocationUnavailableException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _locatingSeller = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final live = state?.liveLocation;
    final meetup = state?.meetupPoint;
    final focus = live?.point ?? meetup?.point ?? widget.storeLocation;
    final buyerLabel = widget.buyerName.trim().isNotEmpty ? widget.buyerName.trim() : 'Buyer';

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              children: [
                Container(
                  height: 62,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border(bottom: BorderSide(color: AppColors.border)),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        tooltip: 'Back',
                        icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
                      ),
                      Expanded(
                        child: Text(
                          'Buyer Location',
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                      IconButton(
                        onPressed: _loading ? null : _refresh,
                        tooltip: 'Refresh',
                        icon: Icon(Icons.refresh, color: AppColors.primaryGreen),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ClipRRect(
                    child: LocationPickerMap(
                      key: _mapKey,
                      initialLocation: focus,
                      initialZoom: 16,
                      allowLocationSelection: false,
                      allowCurrentLocation: false,
                      showDeliveryMarker: false,
                      showCentrePin: false,
                      sellerLocation: widget.storeLocation,
                      showSellerMarker: widget.storeLocation != null,
                      sellerLabel: 'Your store',
                      currentLocation: _sellerGps,
                      showCurrentLocation: _sellerGps != null,
                      accuracyCircles: [
                        if (live != null && (live.accuracy ?? 0) > 0)
                          MapAccuracyCircle(center: live.point, radiusMeters: live.accuracy!),
                      ],
                      markers: [
                        if (meetup != null)
                          MapMarkerData(
                            id: 'meetup-point',
                            point: meetup.point,
                            label: 'Meet-up point',
                            icon: Icons.location_on,
                            color: AppColors.error,
                          ),
                        if (live != null)
                          MapMarkerData(
                            id: 'buyer-live',
                            point: live.point,
                            label: buyerLabel,
                            icon: Icons.person_pin_circle,
                            color: AppColors.primaryGreen,
                            isSelected: true,
                          ),
                      ],
                    ),
                  ),
                ),
                StreamBuilder<int>(
                  stream: _ticker,
                  builder: (context, _) => _panel(context, state),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context, MeetupLocationState? state) {
    final live = state?.liveLocation;
    final buyerFix = state?.bestBuyerFix;

    String headline;
    Color tone = AppColors.primaryGreen;
    if (_unavailable) {
      headline = 'Buyer location is temporarily unavailable.';
      tone = AppColors.warning;
    } else if (state == null) {
      headline = 'Loading buyer location…';
    } else if (!state.orderActive) {
      headline = 'This order has ended. Location sharing has stopped.';
      tone = AppColors.secondaryText;
    } else if (live != null && live.isStale) {
      headline = 'Buyer location is temporarily unavailable. Showing their last known location.';
      tone = AppColors.warning;
    } else if (live != null) {
      headline = 'Buyer is currently sharing their location.';
    } else if (state.sharingEnabled) {
      headline = 'Waiting for the buyer\'s phone to send a location…';
      tone = AppColors.warning;
    } else if (state.buyerReady) {
      headline = 'Live location is off. Showing the meet-up point the buyer chose.';
      tone = AppColors.secondaryText;
    } else {
      headline = 'The buyer has not shared a location yet.';
      tone = AppColors.secondaryText;
    }

    double? distanceKm;
    String distanceSource = '';
    if (buyerFix != null && _sellerGps != null) {
      distanceKm = _sellerGps!.distanceKmTo(buyerFix.point);
      distanceSource = 'from you';
    } else if (state?.distanceFromStoreKm != null) {
      distanceKm = state!.distanceFromStoreKm;
      distanceSource = 'from your store';
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.circle, size: 12, color: tone),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  headline,
                  style: TextStyle(
                    color: AppColors.primaryText,
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          if (distanceKm != null) ...[
            const SizedBox(height: AppSpace.sm),
            _line(Icons.straighten, '${meetupDistanceLabel(distanceKm)} ($distanceSource, straight line)'),
          ],
          if (live != null) ...[
            const SizedBox(height: AppSpace.xs),
            _line(Icons.schedule, 'Last updated: ${meetupTimeAgo(live.time)}'),
            if (live.accuracy != null) ...[
              const SizedBox(height: AppSpace.xs),
              _line(Icons.gps_fixed, 'Accuracy: about ${live.accuracy!.round()} m'),
            ],
          ] else if (state?.meetupPoint != null) ...[
            const SizedBox(height: AppSpace.xs),
            _line(Icons.where_to_vote_outlined,
                'Meet-up point confirmed ${meetupTimeAgo(state!.meetupPoint!.time).toLowerCase()}'),
          ],
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _locatingSeller ? null : _showMyLocation,
              icon: const Icon(Icons.my_location),
              label: const Text('Show My Location'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppColors.secondaryText),
        const SizedBox(width: AppSpace.sm),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
          ),
        ),
      ],
    );
  }
}
