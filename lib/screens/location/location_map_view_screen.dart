import 'package:flutter/material.dart';

import '../../models/geo_point.dart';
import '../../services/map_service.dart';
import '../../widgets/map/location_picker_map.dart';

/// Read-only map viewer, shared by every "View on Map" button in the app:
///
///  * the buyer looking at a farm from the product / shop screen,
///  * the buyer reviewing the drop-off saved on their order,
///  * the seller checking where an order has to be delivered.
///
/// It never lets anyone move a pin — changing a delivery location goes through
/// [LocationPickerScreen] from the order it belongs to.
class LocationMapViewScreen extends StatelessWidget {
  /// Header title, e.g. "Farm Location" or "Delivery Location".
  final String title;

  /// The farm / seller pin, when this view shows one.
  final GeoPoint? sellerLocation;
  final String sellerLabel;
  final String sellerAddress;

  /// The buyer's drop-off pin, when this view shows one.
  final GeoPoint? deliveryLocation;
  final String deliveryLabel;
  final String deliveryAddress;

  /// Buyer instructions, shown to the parties fulfilling the order.
  final String deliveryInstructions;

  /// Straight-line distance supplied by the backend. When null and both pins
  /// are present it is computed locally from the coordinates.
  final double? distanceKm;

  const LocationMapViewScreen({
    super.key,
    required this.title,
    this.sellerLocation,
    this.sellerLabel = 'Farm / Seller Location',
    this.sellerAddress = '',
    this.deliveryLocation,
    this.deliveryLabel = 'Delivery Location',
    this.deliveryAddress = '',
    this.deliveryInstructions = '',
    this.distanceKm,
  });

  // Existing BagSakAni palette.
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color background = Color(0xFFF8FAF8);
  static const Color textDark = Color(0xFF26352B);
  static const Color softText = Color(0xFF6B756E);
  static const Color softBorder = Color(0xFFD9E5DC);

  bool get _hasBothPins => sellerLocation != null && deliveryLocation != null;

  /// Straight-line distance between the two pins — never a driving distance.
  double? get _effectiveDistanceKm {
    if (distanceKm != null) return distanceKm;
    if (!_hasBothPins) return null;
    return sellerLocation!.distanceKmTo(deliveryLocation!);
  }

  /// Opens between the two pins when both are shown, otherwise on the one pin.
  GeoPoint? get _centre {
    if (_hasBothPins) {
      return GeoPoint(
        (sellerLocation!.latitude + deliveryLocation!.latitude) / 2,
        (sellerLocation!.longitude + deliveryLocation!.longitude) / 2,
      );
    }
    return deliveryLocation ?? sellerLocation;
  }

  @override
  Widget build(BuildContext context) {
    final centre = _centre;

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              children: [
                _buildHeader(context),
                Expanded(
                  child: centre == null
                      ? _buildMissingLocation()
                      : LocationPickerMap(
                          initialLocation: centre,
                          markerLocation: deliveryLocation,
                          sellerLocation: sellerLocation,
                          showSellerMarker: sellerLocation != null,
                          showDeliveryMarker: deliveryLocation != null,
                          sellerLabel: sellerLabel,
                          deliveryLabel: deliveryLabel,
                          // Viewing only: no pin moves, and no GPS prompt.
                          allowLocationSelection: false,
                          allowCurrentLocation: false,
                          initialZoom: _hasBothPins
                              ? MapProviderConfig.areaZoom
                              : MapProviderConfig.defaultZoom,
                        ),
                ),
                if (centre != null) _buildDetails(),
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
              title,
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

  /// A seller or order that predates the map feature simply has no pin.
  Widget _buildMissingLocation() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_off_outlined, size: 44, color: softText),
            const SizedBox(height: 12),
            const Text(
              'No map location saved yet',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: textDark,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              sellerAddress.isNotEmpty
                  ? sellerAddress
                  : (deliveryAddress.isNotEmpty
                      ? deliveryAddress
                      : 'This location has not been pinned on the map.'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: softText, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetails() {
    final distance = _effectiveDistanceKm;

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: softBorder, width: 1)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sellerLocation != null)
              _locationBlock(
                label: sellerLabel,
                address: sellerAddress,
                point: sellerLocation!,
              ),

            if (sellerLocation != null && deliveryLocation != null)
              const SizedBox(height: 10),

            if (deliveryLocation != null)
              _locationBlock(
                label: deliveryLabel,
                address: deliveryAddress,
                point: deliveryLocation!,
              ),

            if (deliveryInstructions.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'Delivery Instructions',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: textDark,
                  fontSize: 13.5,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                deliveryInstructions.trim(),
                style: const TextStyle(
                  fontSize: 12.5,
                  color: softText,
                  height: 1.35,
                ),
              ),
            ],

            if (distance != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.straighten, size: 16, color: darkGreen),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Estimated Distance',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: textDark,
                          ),
                        ),
                        Text(
                          '${formatDistanceKm(distance)} in a straight line '
                          '(not driving distance)',
                          style: const TextStyle(fontSize: 11.5, color: softText),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _locationBlock({
    required String label,
    required String address,
    required GeoPoint point,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: lightGreen,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: darkGreen,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('📍 ', style: TextStyle(fontSize: 13)),
              Expanded(
                child: Text(
                  address.trim().isNotEmpty
                      ? address.trim()
                      : point.formattedCoordinates,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: textDark,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
