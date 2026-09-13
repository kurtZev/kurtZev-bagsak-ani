import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/geo_point.dart';
import '../../services/map_service.dart';
import '../../widgets/map/location_picker_map.dart';
import '../../widgets/responsive_layout.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

/// What the picker hands back once the user confirms.
class LocationPickerResult {
  final ResolvedLocation location;

  /// Free-text delivery instructions, only collected when the caller asked
  /// for them (buyer checkout does; the seller's farm pin does not).
  final String instructions;

  const LocationPickerResult({required this.location, this.instructions = ''});

  double get latitude => location.latitude;
  double get longitude => location.longitude;
  String get address => location.address;
}

/// Full-screen interactive map used everywhere a location is *chosen*:
/// the buyer's exact drop-off point at checkout, and the seller's farm pin.
///
/// The map itself is [LocationPickerMap]; this screen adds the BagSakAni
/// chrome around it — address search, the reverse-geocoded address preview,
/// optional delivery instructions, and Confirm.
class LocationPickerScreen extends StatefulWidget {
  /// Title shown in the header, e.g. "Select Delivery Location".
  final String title;

  /// Where the map opens, when something is already known.
  final GeoPoint? initialLocation;

  /// A location already chosen previously, shown as the starting pin.
  final ResolvedLocation? initialSelection;

  /// Prefills the delivery instructions field.
  final String initialInstructions;

  /// Shows the "Delivery Instructions" field and returns its text.
  final bool collectInstructions;

  /// Label under the confirm button's pin, e.g. "Delivery Location".
  final String markerLabel;

  final String confirmLabel;

  /// When true (the default) the pin follows the map's centre crosshair, which
  /// suits picking a precise drop-off while panning. The seller's store picker
  /// sets it false so the marker only appears exactly where they tap.
  final bool useCentrePin;

  /// One line of guidance under the map, e.g. "Tap the map to place your
  /// store." Optional.
  final String helperText;

  const LocationPickerScreen({
    super.key,
    this.title = 'Select Location',
    this.initialLocation,
    this.initialSelection,
    this.initialInstructions = '',
    this.collectInstructions = false,
    this.markerLabel = 'Selected Location',
    this.confirmLabel = 'Confirm Location',
    this.useCentrePin = true,
    this.helperText = '',
  });

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  // Existing BagSakAni palette — unchanged from the checkout / order screens.
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color background = Color(0xFFF8FAF8);
  static const Color textDark = Color(0xFF26352B);
  static const Color softText = Color(0xFF6B756E);
  static const Color softBorder = Color(0xFFD9E5DC);

  final GlobalKey<LocationPickerMapState> _mapKey =
      GlobalKey<LocationPickerMapState>();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _instructionsController = TextEditingController();

  GeoPoint? _selected;
  String _address = '';
  bool _isResolvingAddress = false;
  bool _isSearching = false;
  String? _addressError;

  /// Reverse geocoding is debounced so panning the map does not fire a
  /// request per frame.
  Timer? _addressDebounce;

  /// Guards against a slow lookup overwriting the address of a newer pin.
  int _addressRequestId = 0;

  @override
  void initState() {
    super.initState();
    _instructionsController.text = widget.initialInstructions;

    final selection = widget.initialSelection;
    if (selection != null) {
      _selected = selection.point;
      _address = selection.address;
      if (_address.isEmpty) _resolveAddress(selection.point);
    } else if (widget.initialLocation != null) {
      _selected = widget.initialLocation;
      _resolveAddress(widget.initialLocation!);
    }
  }

  @override
  void dispose() {
    _addressDebounce?.cancel();
    _searchController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  // LOCATION SELECTION
  void _onLocationSelected(GeoPoint point) {
    setState(() {
      _selected = point;
      _addressError = null;
    });

    _addressDebounce?.cancel();
    _addressDebounce = Timer(
      const Duration(milliseconds: 700),
      () => _resolveAddress(point),
    );
  }

  /// Turns the pinned coordinates into a readable address for confirmation.
  /// A failure is never fatal — the buyer can still confirm the pin, and the
  /// coordinates stand in for the address.
  Future<void> _resolveAddress(GeoPoint point) async {
    final requestId = ++_addressRequestId;
    setState(() {
      _isResolvingAddress = true;
      _addressError = null;
    });

    try {
      final address = await mapService.reverseGeocode(point);
      if (!mounted || requestId != _addressRequestId) return;
      setState(() {
        _address = address;
        _isResolvingAddress = false;
      });
    } on MapServiceException catch (e) {
      if (!mounted || requestId != _addressRequestId) return;
      setState(() {
        _address = '';
        _addressError = e.message;
        _isResolvingAddress = false;
      });
    } catch (_) {
      if (!mounted || requestId != _addressRequestId) return;
      setState(() {
        _address = '';
        _addressError = 'Could not find the address for this location.';
        _isResolvingAddress = false;
      });
    }
  }

  // ADDRESS SEARCH
  Future<void> _searchAddress() async {
    final query = _searchController.text.trim();
    if (query.isEmpty || _isSearching) return;

    FocusScope.of(context).unfocus();
    setState(() => _isSearching = true);

    try {
      final results = await mapService.searchAddress(query);
      if (!mounted) return;

      if (results.isEmpty) {
        _showMessage('No place matched "$query". Try a nearby landmark.');
        return;
      }

      final match = results.first;
      setState(() {
        _selected = match.point;
        _address = match.address;
        _addressError = null;
      });
    } on MapServiceException catch (e) {
      if (mounted) _showMessage(e.message);
    } catch (_) {
      if (mounted) {
        _showMessage('Could not search for that address right now.');
      }
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  void _confirm() {
    final point = _selected;
    if (point == null) {
      _showMessage(
        'Move the map to your exact location, or tap "Use My Location".',
      );
      return;
    }

    Navigator.pop(
      context,
      LocationPickerResult(
        location: ResolvedLocation(
          point: point,
          // Coordinates stand in when the address could not be resolved, so
          // an order is never saved with an empty location label.
          address: _address.trim().isNotEmpty
              ? _address.trim()
              : point.formattedCoordinates,
        ),
        instructions: _instructionsController.text.trim(),
      ),
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideAppSnackBar()
      ..showAppSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  // BUILD
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              children: [
                _buildHeader(context),
                _buildSearchBar(),
                Expanded(
                  child: ClipRRect(
                    child: LocationPickerMap(
                      key: _mapKey,
                      initialLocation: widget.initialLocation ?? _selected,
                      markerLocation: _selected,
                      markers: (!widget.useCentrePin && _selected != null)
                          ? [
                              MapMarkerData(
                                id: 'selected',
                                point: _selected!,
                                label: widget.markerLabel,
                                icon: Icons.location_on,
                                color: const Color(0xFFB3261E),
                              ),
                            ]
                          : const [],
                      onLocationSelected: _onLocationSelected,
                      allowCurrentLocation: true,
                      allowLocationSelection: true,
                      showCentrePin: widget.useCentrePin,
                      showDeliveryMarker: true,
                      showSellerMarker: false,
                      deliveryLabel: widget.markerLabel,
                      onMapTap: widget.useCentrePin ? null : _onLocationSelected,
                      onLocationError: _showMessage,
                    ),
                  ),
                ),
                _buildBottomPanel(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 62,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: softBorder, width: 1)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.maybePop(context),
            splashRadius: 22,
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: darkGreen,
              size: 20,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: darkGreen,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _searchAddress(),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search a barangay, street or landmark',
                hintStyle: const TextStyle(fontSize: 12.5, color: softText),
                prefixIcon: const Icon(Icons.search, size: 19, color: softText),
                contentPadding: const EdgeInsets.symmetric(vertical: 11),
                filled: true,
                fillColor: background,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: softBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: softBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: darkGreen),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 42,
            child: ElevatedButton(
              onPressed: _isSearching ? null : _searchAddress,
              style: ElevatedButton.styleFrom(
                backgroundColor: darkGreen,
                disabledBackgroundColor: darkGreen.withValues(alpha: 0.55),
                foregroundColor: Colors.white,
                elevation: 0,
                // The app theme's Size.fromHeight(52) means "infinitely wide",
                // which cannot be laid out inside this Row.
                minimumSize: const Size(0, 42),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _isSearching
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Search',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomPanel() {
    final point = _selected;

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: softBorder, width: 1)),
      ),
      padding: EdgeInsets.fromLTRB(
        Responsive.value(context: context, mobile: 12.0, tablet: 16.0, desktop: 20.0),
        12,
        Responsive.value(context: context, mobile: 12.0, tablet: 16.0, desktop: 20.0),
        14,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.helperText.isNotEmpty) ...[
              Text(
                widget.helperText,
                style: const TextStyle(fontSize: 12, color: softText),
              ),
              const SizedBox(height: 10),
            ],
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton.icon(
                onPressed: () => _mapKey.currentState?.useCurrentLocation(),
                icon: const Icon(Icons.my_location, size: 18),
                label: const Text(
                  'Use My Location',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: darkGreen,
                  side: const BorderSide(color: darkGreen),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),

            Text(
              widget.markerLabel,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: textDark,
                fontSize: 14,
              ),
            ),

            const SizedBox(height: 6),

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: lightGreen,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('📍 ', style: TextStyle(fontSize: 14)),
                  Expanded(child: _buildAddressText(point)),
                ],
              ),
            ),

            if (widget.collectInstructions) ...[
              const SizedBox(height: 12),
              const Text(
                'Delivery Instructions',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: textDark,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 2),
              TextField(
                controller: _instructionsController,
                maxLines: 2,
                maxLength: 300,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  hintText: 'e.g. Blue gate beside the sari-sari store.',
                  hintStyle: TextStyle(fontSize: 12, color: softText),
                  counterText: '',
                ),
              ),
            ],

            const SizedBox(height: 14),

            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: point == null ? null : _confirm,
                style: ElevatedButton.styleFrom(
                  backgroundColor: darkGreen,
                  disabledBackgroundColor: darkGreen.withValues(alpha: 0.55),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
                child: Text(
                  widget.confirmLabel,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddressText(GeoPoint? point) {
    if (point == null) {
      return const Text(
        'Move the map or tap "Use My Location" to drop your pin.',
        style: TextStyle(fontSize: 12.5, color: softText, height: 1.35),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_isResolvingAddress)
          const Text(
            'Finding the address…',
            style: TextStyle(fontSize: 12.5, color: softText),
          )
        else if (_address.isNotEmpty)
          Text(
            _address,
            style: const TextStyle(
              fontSize: 13,
              color: textDark,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
          )
        else
          Text(
            _addressError ??
                'No address found for this pin. Your coordinates will be used.',
            style: const TextStyle(fontSize: 12, color: softText, height: 1.35),
          ),
        const SizedBox(height: 3),
        Text(
          point.formattedCoordinates,
          style: const TextStyle(fontSize: 11.5, color: softText),
        ),
      ],
    );
  }
}
