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
import 'package:bagsak_ani/localization/l10n.dart';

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
          ? l10n.meetUpLocationSentYourSeller
          : l10n.meetUpLocationSentToYour);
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
              ? l10n.unableToGetYourCurrentLocation
              : l10n.locationAccessIsRequiredToShare;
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
      _toast(l10n.locationSharingStoppedYourSellerCan);
    } on MeetupLocationException catch (e) {
      // Updates from this phone have already stopped; the server will hide
      // the stale pin on its own, but say so plainly.
      _toast(l10n.yourLocationIsNoLongerBeing(e.message), error: true);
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
              Expanded(child: Text(l10n.meetUpLocation, style: context.text.titleMedium)),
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
            ? l10n.buyerLocationIsTemporarilyUnavailable
            : l10n.couldNotLoadYourMeetUp),
        const SizedBox(height: AppSpace.sm),
        TextButton.icon(
          onPressed: () {
            setState(() => _loading = true);
            _load();
          },
          icon: const Icon(Icons.refresh),
          label: Text(l10n.tryAgain2),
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
          _text(l10n.tapBelowWhenYouAreReady),
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _busy ? null : _openConfirm,
              icon: const Icon(Icons.where_to_vote_outlined),
              label: Text(l10n.readyForMeetUp),
            ),
          ),
        ] else ...[
          _statusChip(Icons.check_circle, l10n.readyForMeetUp, AppColors.primaryGreen),
          const SizedBox(height: AppSpace.xs),
          _text(l10n.yourMeetUpPointWasSent),
          const SizedBox(height: AppSpace.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _openConfirm,
              icon: const Icon(Icons.edit_location_alt_outlined),
              label: Text(l10n.changeMeetUpLocation),
            ),
          ),
        ],
        const Divider(height: AppSpace.xl),
        Text(
          l10n.liveLocationSharing,
          style: TextStyle(
            color: AppColors.primaryText,
            fontSize: AppTextSize.body,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppSpace.xs),
        if (sharingOn) ...[
          _statusChip(Icons.circle, l10n.onLabel, AppColors.primaryGreen),
          const SizedBox(height: AppSpace.xs),
          _text(l10n.yourSellerCanSeeYourCurrent),
          if (lastSent != null) ...[
            const SizedBox(height: AppSpace.xs),
            _muted(l10n.lastSent(meetupTimeAgo(lastSent).toLowerCase())),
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
              label: Text(l10n.stopSharing),
            ),
          ),
        ] else ...[
          _statusChip(Icons.circle_outlined, l10n.off, AppColors.secondaryText),
          const SizedBox(height: AppSpace.xs),
          _text(state.sharingEnabled
              ? l10n.sharingIsOnButThisPhone
              : l10n.yourSellerCannotSeeYourLive),
          if (_resumeError != null) ...[
            const SizedBox(height: AppSpace.xs),
            _warning(_resumeError!),
            if (_resumeIssue == LocationPermissionState.deniedForever ||
                _resumeIssue == LocationPermissionState.serviceDisabled)
              TextButton.icon(
                onPressed: _openSettings,
                icon: const Icon(Icons.settings_outlined),
                label: Text(l10n.openSettings),
              ),
          ],
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _startSharing,
              icon: const Icon(Icons.share_location_outlined),
              label: Text(state.sharingEnabled ? l10n.resumeSharing : l10n.shareLiveLocation),
            ),
          ),
          if (state.sharingEnabled) ...[
            const SizedBox(height: AppSpace.sm),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: _busy ? null : _stopSharing,
                child: Text(l10n.stopSharing),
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
      message = l10n.buyerIsCurrentlySharingTheirLocation;
    } else if (live != null) {
      message = l10n.buyerLocationIsTemporarilyUnavailable;
    } else if (state.sharingEnabled) {
      message = l10n.buyerTurnedOnSharingWaitingFor;
    } else if (state.buyerReady) {
      message = l10n.buyerIsReadyAndChoseA;
    } else {
      message = l10n.theBuyerHasNotSharedTheir;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fix != null)
          _statusChip(
            live != null ? Icons.person_pin_circle : Icons.where_to_vote,
            live != null ? l10n.buyerLocation : l10n.meetUpPoint,
            live != null && !live.isStale ? AppColors.primaryGreen : AppColors.secondaryText,
          ),
        const SizedBox(height: AppSpace.xs),
        _text(message),
        if (fix != null && distance != null) ...[
          const SizedBox(height: AppSpace.xs),
          _muted(l10n.fromYourStore(meetupDistanceLabel(distance))),
        ],
        if (live != null) ...[
          const SizedBox(height: AppSpace.xs),
          _muted(l10n.lastUpdated(meetupTimeAgo(live.time))),
        ],
        if (fix != null) ...[
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _openSellerMap,
              icon: const Icon(Icons.map_outlined),
              label: Text(live != null ? l10n.viewLiveLocation : l10n.viewMeetUpPoint),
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
