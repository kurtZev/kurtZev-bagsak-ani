import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../models/geo_point.dart';
import '../../services/location_service.dart';
import '../../services/map_service.dart';
import '../app_avatar.dart';
import '../../theme/app_colors.dart';
import '../motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// How a [MapMarkerData] is drawn.
enum MapMarkerStyle {
  /// A coloured icon pin with a label underneath (farm / order viewers).
  pin,

  /// A round store photo on a pointer, with a name pill above it (the buyers'
  /// Nearby Stores map).
  avatar,
}

/// One pin the map should draw, described without any map-package types so
/// screens never import `flutter_map` directly.
class MapMarkerData {
  /// Caller-owned identity (a shop id, for example), returned on tap.
  final String id;

  final GeoPoint point;
  final String label;

  /// Drawn in the marker's colour; defaults to the store icon.
  final IconData icon;
  final Color? color;

  /// Highlights the marker, e.g. the store whose preview card is open.
  final bool isSelected;

  /// Anything the host screen wants back when this marker is tapped.
  final Object? payload;

  final MapMarkerStyle style;

  /// Store / profile photo for [MapMarkerStyle.avatar]. When empty or broken
  /// the app's standard blank avatar is drawn — never a stand-in photo.
  final String? imageUrl;

  /// Short tag shown beside the label, e.g. "Nearby".
  final String badge;

  const MapMarkerData({
    required this.id,
    required this.point,
    this.label = '',
    this.icon = Icons.storefront,
    this.color,
    this.isSelected = false,
    this.payload,
    this.style = MapMarkerStyle.pin,
    this.imageUrl,
    this.badge = '',
  });
}

/// A GPS accuracy radius drawn as a soft circle around a point.
class MapAccuracyCircle {
  final GeoPoint center;

  /// Radius in metres, as reported by the phone's GPS.
  final double radiusMeters;
  final Color? color;

  const MapAccuracyCircle({
    required this.center,
    required this.radiusMeters,
    this.color,
  });
}

/// The one place in BagsakAni that talks to a map package.
///
/// Every location screen — the seller's farm pin, the buyer's drop-off picker,
/// and the read-only order/farm viewers — is built from this widget, so the map
/// provider (OpenStreetMap tiles via `flutter_map`) is configured once in
/// [MapProviderConfig] and can be swapped without touching any screen.
///
/// Selection uses a fixed centre pin: whatever sits under the crosshair is the
/// chosen point. Tapping the map moves the pin there too.
class LocationPickerMap extends StatefulWidget {
  /// Where the map opens. Falls back to the seller/marker location, then to
  /// the marketplace's home municipality — never to a hardcoded UI constant.
  final GeoPoint? initialLocation;

  /// The buyer's currently selected drop-off point.
  final GeoPoint? markerLocation;

  /// The seller's farm, shown with its own distinct marker.
  final GeoPoint? sellerLocation;

  /// Fires whenever the selected point changes (pan, tap, or GPS).
  final ValueChanged<GeoPoint>? onLocationSelected;

  /// Arbitrary pins to draw — the shops on the Nearby Stores map.
  final List<MapMarkerData> markers;

  /// Fires when the map itself is tapped, with the tapped coordinates. Used
  /// by the seller's "tap the map to place your store" flow.
  final ValueChanged<GeoPoint>? onMapTap;

  /// Fires when one of [markers] is tapped.
  final ValueChanged<MapMarkerData>? onMarkerTap;

  /// The viewer's own position, drawn as the standard blue "you are here"
  /// dot. Supplied by the host screen — this widget never polls for it.
  final GeoPoint? currentLocation;

  /// Draws the blue dot for [currentLocation].
  final bool showCurrentLocation;

  /// Shows the "Use My Location" button.
  final bool allowCurrentLocation;

  /// Whether the user may place or move the pin at all. False makes the map
  /// read-only (still pannable and zoomable) — used by the store/order/farm
  /// viewers.
  final bool allowLocationSelection;

  final bool showSellerMarker;
  final bool showDeliveryMarker;

  /// Shows the +/- zoom buttons.
  final bool showZoomControls;

  final String sellerLabel;
  final String deliveryLabel;

  final double initialZoom;

  /// Reported when a GPS fix cannot be obtained, so the host screen can show
  /// the message in its own style (snack bar, dialog, inline banner).
  final ValueChanged<String>? onLocationError;

  const LocationPickerMap({
    super.key,
    this.initialLocation,
    this.markerLocation,
    this.sellerLocation,
    this.onLocationSelected,
    this.markers = const [],
    this.onMapTap,
    this.onMarkerTap,
    this.currentLocation,
    this.showCurrentLocation = false,
    this.allowCurrentLocation = true,
    this.allowLocationSelection = true,
    this.showSellerMarker = false,
    this.showDeliveryMarker = true,
    this.showZoomControls = true,
    this.showCentrePin = true,
    this.sellerLabel = 'Farm / Seller',
    this.deliveryLabel = 'Delivery Location',
    this.initialZoom = MapProviderConfig.defaultZoom,
    this.onLocationError,
    this.routePoints = const [],
    this.routeIsApproximate = false,
    this.bottomInset = 0,
    this.accuracyCircles = const [],
  });

  /// GPS accuracy radii to shade under the pins. Empty draws nothing.
  final List<MapAccuracyCircle> accuracyCircles;

  /// A route to draw, e.g. from the buyer to a store. Empty draws nothing.
  final List<GeoPoint> routePoints;

  /// Draws [routePoints] dashed, for a straight line used when no road route
  /// could be fetched — so it is never mistaken for a real road.
  final bool routeIsApproximate;

  /// Space at the bottom of the map covered by the host's own overlays (a
  /// preview card, for instance). The attribution and built-in controls are
  /// lifted above it so they stay visible.
  final double bottomInset;

  /// Whether selection uses the fixed centre crosshair. The store picker turns
  /// it off so the pin only appears where the seller actually taps.
  final bool showCentrePin;

  @override
  State<LocationPickerMap> createState() => LocationPickerMapState();
}

class LocationPickerMapState extends State<LocationPickerMap> {

  /// Last-resort centre when nothing else is known: the marketplace's home
  /// municipality, taken from the existing LocationService constants rather
  /// than hardcoded in the UI.
  static final GeoPoint _fallbackCentre = const GeoPoint(
    LocationService.defaultLatitude,
    LocationService.defaultLongitude,
  );

  final MapController _mapController = MapController();

  GeoPoint? _selected;
  bool _isLocating = false;

  /// Bumped to force a fresh tile layer when the buyer taps Retry.
  int _tileEpoch = 0;
  bool _tilesFailed = false;
  bool _mapReady = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.markerLocation;
  }

  @override
  void didUpdateWidget(covariant LocationPickerMap oldWidget) {
    super.didUpdateWidget(oldWidget);

    // A parent that swaps in a different marker (e.g. after reverse geocoding
    // resolved a searched address) re-centres the map.
    final incoming = widget.markerLocation;
    if (incoming != null && incoming != oldWidget.markerLocation) {
      _selected = incoming;
      if (_mapReady) {
        _mapController.move(_toLatLng(incoming), _mapController.camera.zoom);
      }
      return;
    }

    // Nearby Stores re-centres on the buyer once their GPS fix arrives.
    final focus = widget.initialLocation;
    if (focus != null && focus != oldWidget.initialLocation && _mapReady) {
      _mapController.move(_toLatLng(focus), _mapController.camera.zoom);
    }
  }

  /// Moves the camera, e.g. when a store is chosen from the list.
  void moveTo(GeoPoint point, {double? zoom}) {
    if (!_mapReady) return;
    _mapController.move(
      _toLatLng(point),
      zoom ?? _mapController.camera.zoom,
    );
  }

  /// Zoom controls for hosts that draw their own floating buttons.
  void zoomIn() => _zoomBy(1);
  void zoomOut() => _zoomBy(-1);

  /// Frames every point, e.g. all stores when the buyer's location is unknown.
  void fitPoints(
    List<GeoPoint> points, {
    EdgeInsets padding = const EdgeInsets.all(48),
    double maxZoom = MapProviderConfig.defaultZoom,
  }) {
    if (!_mapReady || points.isEmpty) return;
    if (points.length == 1) {
      moveTo(points.first, zoom: maxZoom);
      return;
    }
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: points.map(_toLatLng).toList(),
        padding: padding,
        maxZoom: maxZoom,
      ),
    );
  }

  GeoPoint get _centre =>
      widget.initialLocation ??
      widget.markerLocation ??
      widget.sellerLocation ??
      _fallbackCentre;

  static LatLng _toLatLng(GeoPoint point) =>
      LatLng(point.latitude, point.longitude);

  /// The currently selected point, for hosts that read it on Confirm.
  GeoPoint? get selectedLocation => _selected;

  void _select(GeoPoint point, {bool notify = true}) {
    if (!widget.allowLocationSelection) return;
    setState(() => _selected = point);
    if (notify) widget.onLocationSelected?.call(point);
  }

  void _onMapMoved(MapCamera camera, bool hasGesture) {
    if (!widget.allowLocationSelection || !widget.showCentrePin || !hasGesture) {
      return;
    }

    // Centre-pin selection: whatever is under the crosshair is the choice.
    final centre = GeoPoint.tryCreate(
      camera.center.latitude,
      camera.center.longitude,
    );
    if (centre != null) _select(centre);
  }

  void _zoomBy(double delta) {
    if (!_mapReady) return;
    final camera = _mapController.camera;
    final zoom = (camera.zoom + delta).clamp(
      MapProviderConfig.minZoom,
      MapProviderConfig.maxZoom,
    );
    _mapController.move(camera.center, zoom);
  }

  /// Moves the map to the device's location. Permission is requested here and
  /// only here — BagsakAni never asks for it in the background, and a refusal
  /// leaves manual selection fully usable.
  Future<void> useCurrentLocation() async {
    if (_isLocating) return;
    setState(() => _isLocating = true);

    try {
      final point = await locationService.getCurrentPoint();
      if (!mounted) return;

      _select(point);
      if (_mapReady) {
        _mapController.move(_toLatLng(point), MapProviderConfig.defaultZoom);
      }
    } on LocationUnavailableException catch (e) {
      if (mounted) widget.onLocationError?.call(e.message);
    } catch (_) {
      if (mounted) {
        widget.onLocationError?.call(
          'Could not get your current location. '
          'Please select your location manually on the map.',
        );
      }
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _retryTiles() {
    setState(() {
      _tilesFailed = false;
      _tileEpoch++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _toLatLng(_centre),
            initialZoom: widget.initialZoom,
            minZoom: MapProviderConfig.minZoom,
            maxZoom: MapProviderConfig.maxZoom,
            onMapReady: () {
              if (mounted) setState(() => _mapReady = true);
            },
            onPositionChanged: _onMapMoved,
            onTap: (widget.allowLocationSelection || widget.onMapTap != null)
                ? (_, latLng) {
                    // A tap outside the valid coordinate range is ignored
                    // rather than propagated as a bad location.
                    final point = GeoPoint.tryCreate(
                      latLng.latitude,
                      latLng.longitude,
                    );
                    if (point == null) return;
                    _select(point);
                    widget.onMapTap?.call(point);
                    if (widget.allowLocationSelection && widget.showCentrePin) {
                      _mapController.move(latLng, _mapController.camera.zoom);
                    }
                  }
                : null,
          ),
          children: [
            TileLayer(
              key: ValueKey('bagsakani-tiles-$_tileEpoch'),
              urlTemplate: MapProviderConfig.tileUrlTemplate,
              userAgentPackageName: MapProviderConfig.userAgentPackageName,
              maxNativeZoom: MapProviderConfig.maxZoom.toInt(),
              // A dropped tile must never take the screen down with it.
              errorTileCallback: (tile, error, stackTrace) {
                if (!_tilesFailed && mounted) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) setState(() => _tilesFailed = true);
                  });
                }
              },
            ),
            if (widget.routePoints.length >= 2)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: widget.routePoints.map(_toLatLng).toList(),
                    strokeWidth: 5,
                    color: AppColors.primaryGreen.withValues(alpha: 0.85),
                    borderStrokeWidth: 2,
                    borderColor: AppColors.surface,
                    pattern: widget.routeIsApproximate
                        ? const StrokePattern.dotted(spacingFactor: 2)
                        : const StrokePattern.solid(),
                  ),
                ],
              ),
            if (widget.accuracyCircles.isNotEmpty)
              CircleLayer(
                circles: [
                  for (final c in widget.accuracyCircles)
                    if (c.radiusMeters > 0)
                      CircleMarker(
                        point: _toLatLng(c.center),
                        radius: c.radiusMeters,
                        useRadiusInMeter: true,
                        color: (c.color ?? AppColors.primaryGreen).withValues(alpha: 0.14),
                        borderColor: (c.color ?? AppColors.primaryGreen).withValues(alpha: 0.5),
                        borderStrokeWidth: 1.5,
                      ),
                ],
              ),
            MarkerLayer(markers: _buildMarkers()),
          ],
        ),

        // Centre crosshair pin — the drop-off follows it while panning.
        if (widget.allowLocationSelection &&
            widget.showCentrePin &&
            widget.showDeliveryMarker)
          IgnorePointer(
            child: Center(
              child: Padding(
                // Lift the pin so its tip sits on the map centre.
                padding: const EdgeInsets.only(bottom: AppSpace.xxl),
                child: _pinIcon(
                  color: AppColors.error,
                  icon: Icons.location_on,
                  size: 42,
                ),
              ),
            ),
          ),

        if (_tilesFailed) _buildTileErrorBanner(),

        _buildAttribution(),

        if (widget.showZoomControls || widget.allowCurrentLocation)
          _buildControls(),
      ],
    );
  }

  List<Marker> _buildMarkers() {
    final markers = <Marker>[];

    // Host-supplied pins (the shops on the Nearby Stores map). The selected
    // one is drawn last so it is never hidden behind a neighbour.
    final ordered = [
      ...widget.markers.where((m) => !m.isSelected),
      ...widget.markers.where((m) => m.isSelected),
    ];
    for (final data in ordered) {
      if (data.style == MapMarkerStyle.avatar) {
        markers.add(
          Marker(
            // Keyed by store so a pin keeps its state (and doesn't replay its
            // entrance) when the selected one is moved to the top.
            key: ValueKey('store-marker-${data.id}'),
            point: _toLatLng(data.point),
            width: 180,
            height: data.isSelected ? 104 : 94,
            alignment: Alignment.topCenter,
            child: GestureDetector(
              onTap: widget.onMarkerTap == null
                  ? null
                  : () => widget.onMarkerTap!.call(data),
              behavior: HitTestBehavior.deferToChild,
              child: _StoreAvatarMarker(data: data),
            ),
          ),
        );
        continue;
      }

      markers.add(
        Marker(
          point: _toLatLng(data.point),
          width: 150,
          height: 74,
          alignment: Alignment.topCenter,
          child: GestureDetector(
            onTap: widget.onMarkerTap == null
                ? null
                : () => widget.onMarkerTap!.call(data),
            behavior: HitTestBehavior.opaque,
            child: _labelledMarker(
              label: data.label,
              color: data.color ?? AppColors.primaryGreen,
              icon: data.icon,
              emphasised: data.isSelected,
            ),
          ),
        ),
      );
    }

    if (widget.showCurrentLocation && widget.currentLocation != null) {
      markers.add(
        Marker(
          point: _toLatLng(widget.currentLocation!),
          width: 26,
          height: 26,
          child: const IgnorePointer(child: _CurrentLocationDot()),
        ),
      );
    }

    if (widget.showSellerMarker && widget.sellerLocation != null) {
      markers.add(
        Marker(
          point: _toLatLng(widget.sellerLocation!),
          width: 150,
          height: 74,
          alignment: Alignment.topCenter,
          child: _labelledMarker(
            label: widget.sellerLabel,
            color: AppColors.primaryGreen,
            icon: Icons.storefront,
          ),
        ),
      );
    }

    // While panning, the live pin is the centre crosshair; the fixed marker is
    // only drawn for read-only maps so the two never appear twice.
    final showFixedDeliveryMarker = widget.showDeliveryMarker &&
        _selected != null &&
        !widget.allowLocationSelection;

    if (showFixedDeliveryMarker) {
      markers.add(
        Marker(
          point: _toLatLng(_selected!),
          width: 170,
          height: 74,
          alignment: Alignment.topCenter,
          child: _labelledMarker(
            label: widget.deliveryLabel,
            color: AppColors.error,
            icon: Icons.location_on,
          ),
        ),
      );
    }

    return markers;
  }

  Widget _labelledMarker({
    required String label,
    required Color color,
    required IconData icon,
    bool emphasised = false,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pinIcon(color: color, icon: icon, size: emphasised ? 44 : 38),
        if (label.isNotEmpty) ...[
          const SizedBox(height: AppSpace.xxs),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
            decoration: BoxDecoration(
              color: emphasised ? color : AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: emphasised ? color : AppColors.border),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppTextSize.caption,
                fontWeight: FontWeight.w700,
                color: emphasised ? AppColors.onPrimary : AppColors.primaryText,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _pinIcon({
    required Color color,
    required IconData icon,
    required double size,
  }) {
    return Icon(
      icon,
      size: size,
      color: color,
      shadows: [
        Shadow(color: AppColors.shadow.withValues(alpha: 0.33), blurRadius: 4, offset: Offset(0, 2)),
      ],
    );
  }

  Widget _buildControls() {
    return Positioned(
      right: 12,
      bottom: 26 + widget.bottomInset,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showZoomControls) ...[
            _mapButton(
              icon: Icons.add,
              tooltip: 'Zoom in',
              onPressed: () => _zoomBy(1),
            ),
            const SizedBox(height: AppSpace.sm),
            _mapButton(
              icon: Icons.remove,
              tooltip: 'Zoom out',
              onPressed: () => _zoomBy(-1),
            ),
          ],
          if (widget.allowCurrentLocation) ...[
            const SizedBox(height: AppSpace.sm),
            _mapButton(
              icon: Icons.my_location,
              tooltip: 'Use my current location',
              onPressed: _isLocating ? null : useCurrentLocation,
              busy: _isLocating,
            ),
          ],
        ],
      ),
    );
  }

  Widget _mapButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool busy = false,
  }) {
    return Material(
      color: AppColors.surface,
      elevation: 1.5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onPressed,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 48,
            height: 48,
            child: busy
                ? Padding(
                    padding: EdgeInsets.all(AppSpace.md),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppColors.primaryGreen,
                    ),
                  )
                : Icon(icon, size: 21, color: AppColors.primaryGreen),
          ),
        ),
      ),
    );
  }

  Widget _buildTileErrorBanner() {
    return Positioned(
      left: 12,
      right: 12,
      top: 12,
      child: Container(
        padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.sm, AppSpace.sm),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Icon(Icons.wifi_off_rounded, size: 18, color: AppColors.secondaryText),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                'The map could not load completely. Check your connection.',
                style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
              ),
            ),
            TextButton(
              onPressed: _retryTiles,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                minimumSize: const Size(48, 48),
              ),
              child: const Text(
                'Retry',
                style: TextStyle(fontSize: AppTextSize.caption, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// OpenStreetMap's tile usage policy requires visible attribution.
  Widget _buildAttribution() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: widget.bottomInset,
      child: Container(
        color: AppColors.onPrimary.withValues(alpha: 0.78),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
        child: Text(
          MapProviderConfig.attribution,
          textAlign: TextAlign.right,
          style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
        ),
      ),
    );
  }
}

/// A store on the buyers' map: a name pill above a round store photo that
/// points at the exact pinned coordinate.
class _StoreAvatarMarker extends StatelessWidget {
  final MapMarkerData data;

  const _StoreAvatarMarker({required this.data});


  @override
  Widget build(BuildContext context) {
    final selected = data.isSelected;
    // Selected store: green pill and glow. Others: white pill, white ring.
    final accent = data.color ?? AppColors.primaryGreen;
    final ring = selected ? accent : AppColors.surface;
    final avatarRadius = selected ? 22.0 : 18.0;

    // Markers are drawn in map space, so they keep a fixed size rather than
    // growing with the device font scale and colliding with each other.
    // Pins pop in when they first appear and pulse once when selected; the
    // pin's tip stays anchored on the store's location.
    return MediaQuery.withNoTextScaling(
      child: PopOnChange(
        value: selected,
        peak: 1.08,
        popIn: true,
        alignment: Alignment.bottomCenter,
        child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (data.label.isNotEmpty)
            Container(
              constraints: const BoxConstraints(maxWidth: 176),
              padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.xs, AppSpace.sm, AppSpace.xs),
              decoration: BoxDecoration(
                color: selected ? accent : AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: selected ? accent : AppColors.border),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.shadow.withValues(alpha: 0.15),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      data.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppTextSize.caption,
                        fontWeight: FontWeight.w700,
                        color: selected ? AppColors.onPrimary : AppColors.primaryText,
                      ),
                    ),
                  ),
                  if (data.badge.isNotEmpty) ...[
                    const SizedBox(width: AppSpace.xs),
                    Text(
                      data.badge,
                      style: TextStyle(
                        fontSize: AppTextSize.caption,
                        fontWeight: FontWeight.w600,
                        color: selected
                            ? AppColors.onPrimary.withValues(alpha: 0.85)
                            : accent,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: AppSpace.xs),
          Container(
            padding: const EdgeInsets.all(AppSpace.xxs),
            decoration: BoxDecoration(
              color: ring,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: selected ? 0.45 : 0.25),
                  blurRadius: selected ? 12 : 6,
                  spreadRadius: selected ? 2 : 0,
                ),
              ],
            ),
            child: UserAvatar(imageUrl: data.imageUrl, radius: avatarRadius),
          ),
          CustomPaint(
            size: const Size(12, 7),
            painter: _PointerPainter(color: ring),
          ),
        ],
      ),
      ),
    );
  }
}

class _PointerPainter extends CustomPainter {
  final Color color;

  const _PointerPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PointerPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// The standard blue "you are here" dot.
class _CurrentLocationDot extends StatelessWidget {
  const _CurrentLocationDot();

  @override
  Widget build(BuildContext context) {

    return Center(
      child: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: AppColors.brightAccent,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.surface, width: 3),
          boxShadow: [
            BoxShadow(color: AppColors.brightAccent.withValues(alpha: 0.33), blurRadius: 6, spreadRadius: 2),
          ],
        ),
      ),
    );
  }
}
