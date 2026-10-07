import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../models/geo_point.dart';
import '../models/meetup_location.dart';
import '../screens/orders/meetup_location_screen.dart';
import '../services/location_service.dart';
import '../services/meetup_location_service.dart';
import '../theme/app_colors.dart';
import 'app_snackbar.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';

/// "Meet-Up Location" card inside Order Details.
///
/// * Buyer: "Ready for Meet-Up" → confirm a pin, and the live-sharing
///   switch ("Location Sharing: ON / Stop Sharing").
/// * Seller: whether the buyer is sharing, how far they are, when they last
///   updated, and "View Live Location".
///
/// The server decides what each side may see; this card only displays it.
class MeetupLocationSection extends StatefulWidget {
  final int orderId;
  final bool isSeller;

  /// Seller view: the buyer's name for the map pin, and the store pin.
  final String buyerName;
  final GeoPoint? storeLocation;

  const MeetupLocationSection({
    super.key,
    required this.orderId,
    required this.isSeller,
    this.buyerName = '',
    this.storeLocation,
  });

  @override
  State<MeetupLocationSection> createState() => _MeetupLocationSectionState();
}

class _MeetupLocationSectionState extends State<MeetupLocationSection>
    with WidgetsBindingObserver {
  /// How often the seller's card re-checks while Order Details is open.
  static const Duration _sellerRefresh = Duration(seconds: 30);

  MeetupLocationState? _state;
  bool _loading = true;
  bool _unavailable = false;
  bool _busy = false;
  String? _resumeError;
  LocationPermissionState? _resumeIssue;
  Timer? _timer;
  bool _mapOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    meetupLiveSharing.addListener(_onSharingChanged);
    _load(resume: true);
    if (widget.isSeller) {
      _timer = Timer.periodic(_sellerRefresh, (_) {
        if (!_mapOpen) _load();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    meetupLiveSharing.removeListener(_onSharingChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _load();
  }

  void _onSharingChanged() {
    if (!mounted || widget.isSeller) return;
    final latest = meetupLiveSharing.lastState;
    setState(() {
      if (latest != null && latest.orderId == widget.orderId) _state = latest;
    });
  }

  Future<void> _load({bool resume = false}) async {
    try {
      final state = await meetupLocationService.fetch(widget.orderId);
      if (!mounted) return;
      setState(() {
        _state = state;
        _unavailable = false;
        _loading = false;
      });
      if (!widget.isSeller) await _syncLocalSharing(state, resume: resume);
    } on MeetupLocationException {
      if (!mounted) return;
      setState(() {
        _unavailable = true;
        _loading = false;
      });
    }
  }

  /// Keeps this phone's GPS updates in line with what the server says.
  Future<void> _syncLocalSharing(MeetupLocationState state, {bool resume = false}) async {
    final runningHere = meetupLiveSharing.isSharing(widget.orderId);
    if ((!state.orderActive || !state.sharingEnabled) && runningHere) {
      meetupLiveSharing.stopAll();
    } else if (state.orderActive && state.sharingEnabled && !runningHere && resume) {
      // The buyer turned sharing on earlier (e.g. before the app restarted).
      // Resume silently — never with a fresh permission prompt.
      await _startLocal(allowPrompt: false);
    }
  }

  Future<bool> _startLocal({required bool allowPrompt}) async {
    try {
      await meetupLiveSharing.start(widget.orderId, allowPrompt: allowPrompt);
      if (mounted) setState(() => _resumeError = null);
      return true;
    } on LocationUnavailableException catch (e) {
      if (mounted) {
        setState(() {
          _resumeError = e.message;
          _resumeIssue = e.state;
        });
      }
      return false;
    }
  }

  // BUYER ACTIONS ------------------------------------------------------------

  Future<void> _openConfirm() async {
    if (_busy) return;
    final result = await Navigator.push<MeetupLocationState>(
      context,
      MaterialPageRoute(
        builder: (_) => MeetupLocationScreen(
          orderId: widget.orderId,
          initialPoint: _state?.meetupPoint?.point,
        ),
      ),
    );
    if (!mounted) return;
    if (result != null) {
      setState(() => _state = result);
      _toast(result.sharingEnabled
          ? 'Meet-up location sent. Your seller can now see where you are.'
          : 'Meet-up location sent to your seller.');
    }
    await _load();
  }

  Future<void> _startSharing() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // Permission first, so the server is never told "sharing" when this
      // phone cannot actually send a location.
      final permission = await locationService.ensurePermission();
      if (permission != LocationPermissionState.granted) {
        setState(() {
          _resumeIssue = permission;
          _resumeError = permission == LocationPermissionState.serviceDisabled
              ? 'Unable to get your current location. Please make sure GPS is enabled and try again.'
              : 'Location access is required to share your meet-up location with the seller.';
        });
        return;
      }
      final state = await meetupLocationService.setSharing(widget.orderId, true);
      if (!mounted) return;
      setState(() => _state = state);
      final started = await _startLocal(allowPrompt: false);
      if (!started) {
        final off = await meetupLocationService.setSharing(widget.orderId, false);
        if (mounted) setState(() => _state = off);
      }
    } on MeetupLocationException catch (e) {
      _toast(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopSharing() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final state = await meetupLiveSharing.stop(widget.orderId);
      if (mounted && state != null) setState(() => _state = state);
      _toast('Location sharing stopped. Your seller can no longer see your live location.');
    } on MeetupLocationException catch (e) {
      // Updates from this phone have already stopped; the server will hide
      // the stale pin on its own, but say so plainly.
      _toast('${e.message} Your location is no longer being sent.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSettings() async {
    try {
      if (_resumeIssue == LocationPermissionState.serviceDisabled) {
        await Geolocator.openLocationSettings();
      } else {
        await Geolocator.openAppSettings();
      }
    } catch (_) {}
  }

  // SELLER ACTIONS -----------------------------------------------------------

  Future<void> _openSellerMap() async {
    _mapOpen = true;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => BuyerLiveLocationScreen(
          orderId: widget.orderId,
          buyerName: widget.buyerName,
          initialState: _state,
          storeLocation: widget.storeLocation,
        ),
      ),
    );
    _mapOpen = false;
    if (mounted) await _load();
  }

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? AppColors.error : null,
    ));
  }

  // BUILD --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final state = _state;
    // An ended order shows nothing: there is no location left to share.
    if (state != null && !state.orderActive) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.place_outlined, size: 22, color: AppColors.primaryGreen),
              const SizedBox(width: AppSpace.sm),
              Expanded(child: Text('Meet-Up Location', style: context.text.titleMedium)),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen),
              ),
            )
          else if (_unavailable && state == null)
            _unavailableBody()
          else if (widget.isSeller)
            _sellerBody(state!)
          else
            _buyerBody(state!),
        ],
      ),
    );
  }

  Widget _unavailableBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _text(widget.isSeller
            ? 'Buyer location is temporarily unavailable.'
            : 'Could not load your meet-up location. Check your connection.'),
        const SizedBox(height: AppSpace.sm),
        TextButton.icon(
          onPressed: () {
            setState(() => _loading = true);
            _load();
          },
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
        ),
      ],
    );
  }

  Widget _buyerBody(MeetupLocationState state) {
    final sharingHere = meetupLiveSharing.isSharing(widget.orderId);
    final sharingOn = state.sharingEnabled && sharingHere;
    final problem = sharingHere ? meetupLiveSharing.problem : null;
    final lastSent = meetupLiveSharing.lastSentAt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!state.buyerReady) ...[
          _text('Tap below when you are ready. Your seller will see where to meet you.'),
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _busy ? null : _openConfirm,
              icon: const Icon(Icons.where_to_vote_outlined),
              label: const Text('Ready for Meet-Up'),
            ),
          ),
        ] else ...[
          _statusChip(Icons.check_circle, 'Ready for Meet-Up', AppColors.primaryGreen),
          const SizedBox(height: AppSpace.xs),
          _text('Your meet-up point was sent to the seller.'),
          const SizedBox(height: AppSpace.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _openConfirm,
              icon: const Icon(Icons.edit_location_alt_outlined),
              label: const Text('Change Meet-Up Location'),
            ),
          ),
        ],
        const Divider(height: AppSpace.xl),
        Text(
          'Live Location Sharing',
          style: TextStyle(
            color: AppColors.primaryText,
            fontSize: AppTextSize.body,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppSpace.xs),
        if (sharingOn) ...[
          _statusChip(Icons.circle, 'ON', AppColors.primaryGreen),
          const SizedBox(height: AppSpace.xs),
          _text('Your seller can see your current location while you are traveling '
              'to the meet-up. Keep BagsakAni open while you travel.'),
          if (lastSent != null) ...[
            const SizedBox(height: AppSpace.xs),
            _muted('Last sent: ${meetupTimeAgo(lastSent).toLowerCase()}'),
          ],
          if (problem != null) ...[
            const SizedBox(height: AppSpace.xs),
            _warning(problem),
          ],
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _stopSharing,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.error,
                side: BorderSide(color: AppColors.error),
              ),
              icon: const Icon(Icons.location_disabled_outlined),
              label: const Text('Stop Sharing'),
            ),
          ),
        ] else ...[
          _statusChip(Icons.circle_outlined, 'OFF', AppColors.secondaryText),
          const SizedBox(height: AppSpace.xs),
          _text(state.sharingEnabled
              ? 'Sharing is on but this phone is not sending your location.'
              : 'Your seller cannot see your live location.'),
          if (_resumeError != null) ...[
            const SizedBox(height: AppSpace.xs),
            _warning(_resumeError!),
            if (_resumeIssue == LocationPermissionState.deniedForever ||
                _resumeIssue == LocationPermissionState.serviceDisabled)
              TextButton.icon(
                onPressed: _openSettings,
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Open Settings'),
              ),
          ],
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _startSharing,
              icon: const Icon(Icons.share_location_outlined),
              label: Text(state.sharingEnabled ? 'Resume Sharing' : 'Share Live Location'),
            ),
          ),
          if (state.sharingEnabled) ...[
            const SizedBox(height: AppSpace.sm),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: _busy ? null : _stopSharing,
                child: const Text('Stop Sharing'),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _sellerBody(MeetupLocationState state) {
    final live = state.liveLocation;
    final fix = state.bestBuyerFix;
    final distance = state.distanceFromStoreKm;

    String message;
    if (live != null && !live.isStale) {
      message = 'Buyer is currently sharing their location.';
    } else if (live != null) {
      message = 'Buyer location is temporarily unavailable.';
    } else if (state.sharingEnabled) {
      message = 'Buyer turned on sharing. Waiting for their location…';
    } else if (state.buyerReady) {
      message = 'Buyer is ready and chose a meet-up point. Live location is off.';
    } else {
      message = 'The buyer has not shared their location yet.';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fix != null)
          _statusChip(
            live != null ? Icons.person_pin_circle : Icons.where_to_vote,
            live != null ? 'Buyer Location' : 'Meet-up point',
            live != null && !live.isStale ? AppColors.primaryGreen : AppColors.secondaryText,
          ),
        const SizedBox(height: AppSpace.xs),
        _text(message),
        if (fix != null && distance != null) ...[
          const SizedBox(height: AppSpace.xs),
          _muted('${meetupDistanceLabel(distance)} from your store'),
        ],
        if (live != null) ...[
          const SizedBox(height: AppSpace.xs),
          _muted('Last updated: ${meetupTimeAgo(live.time)}'),
        ],
        if (fix != null) ...[
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _openSellerMap,
              icon: const Icon(Icons.map_outlined),
              label: Text(live != null ? 'View Live Location' : 'View Meet-Up Point'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _statusChip(IconData icon, String label, Color color) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: AppSpace.xs),
        Text(
          label,
          style: TextStyle(color: color, fontSize: AppTextSize.body, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }

  Widget _text(String text) => Text(
        text,
        style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.35),
      );

  Widget _muted(String text) => Text(
        text,
        style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
      );

  Widget _warning(String text) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.warning),
          const SizedBox(width: AppSpace.xs),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.small, height: 1.35),
            ),
          ),
        ],
      );
}
