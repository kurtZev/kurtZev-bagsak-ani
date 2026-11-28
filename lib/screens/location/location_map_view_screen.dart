import 'package:flutter/material.dart';

import '../../models/geo_point.dart';
import '../../services/map_service.dart';
import '../../widgets/map/location_picker_map.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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
  final String? sellerLabel;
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
    this.sellerLabel,
    this.sellerAddress = '',
    this.deliveryLocation,
    this.deliveryLabel = 'Delivery Location',
    this.deliveryAddress = '',
    this.deliveryInstructions = '',
    this.distanceKm,
  });

  // Existing BagsakAni palette.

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
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              children: [
                _buildHeader(context),
                Expanded(
                  child: centre == null
                      ? _buildMissingLocation(context)
                      : LocationPickerMap(
                          initialLocation: centre,
                          markerLocation: deliveryLocation,
                          sellerLocation: sellerLocation,
                          showSellerMarker: sellerLocation != null,
                          showDeliveryMarker: deliveryLocation != null,
                          sellerLabel: sellerLabel ?? l10n.farmSellerLocation,
                          deliveryLabel: (deliveryLabel == 'Delivery Location' ? l10n.deliveryLocation : deliveryLabel),
                          // Viewing only: no pin moves, and no GPS prompt.
                          allowLocationSelection: false,
                          allowCurrentLocation: false,
                          initialZoom: _hasBothPins
                              ? MapProviderConfig.areaZoom
                              : MapProviderConfig.defaultZoom,
                        ),
                ),
                if (centre != null) _buildDetails(context),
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
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.maybePop(context),
            tooltip: l10n.back,
            icon: Icon(
              Icons.arrow_back_rounded,
              color: AppColors.primaryGreen,
              size: 26,
            ),
          ),
          const SizedBox(width: AppSpace.xxs),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
        ],
      ),
    );
  }

  /// A seller or order that predates the map feature simply has no pin.
  Widget _buildMissingLocation(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.location_off_outlined, size: 44, color: AppColors.secondaryText),
            const SizedBox(height: AppSpace.md),
            Text(
              l10n.notOnTheMapYet,
              style: context.text.titleMedium,
            ),
            if (sellerAddress.isNotEmpty || deliveryAddress.isNotEmpty) ...[
              const SizedBox(height: AppSpace.sm),
              Text(
                sellerAddress.isNotEmpty ? sellerAddress : deliveryAddress,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, height: 1.4),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDetails(BuildContext context) {
    final distance = _effectiveDistanceKm;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border, width: 1)),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sellerLocation != null)
              _locationBlock(
                label: sellerLabel ?? l10n.farmSellerLocation,
                address: sellerAddress,
                point: sellerLocation!,
              ),

            if (sellerLocation != null && deliveryLocation != null)
              const SizedBox(height: AppSpace.md),

            if (deliveryLocation != null)
              _locationBlock(
                label: (deliveryLabel == 'Delivery Location' ? l10n.deliveryLocation : deliveryLabel),
                address: deliveryAddress,
                point: deliveryLocation!,
              ),

            if (deliveryInstructions.trim().isNotEmpty) ...[
              const SizedBox(height: AppSpace.md),
              Text(
                l10n.note(deliveryInstructions.trim()),
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  color: AppColors.primaryText,
                  height: 1.35,
                ),
              ),
            ],

            if (distance != null) ...[
              const SizedBox(height: AppSpace.md),
              Row(
                children: [
                  Icon(Icons.straighten, size: 22, color: AppColors.primaryGreen),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Text(
                      l10n.aboutApartStraightLine(formatDistanceKm(distance)),
                      style: context.text.titleSmall,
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
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: AppTextSize.body,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryGreen,
            ),
          ),
          if (address.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.location_on, size: 20, color: AppColors.primaryGreen),
                const SizedBox(width: AppSpace.xs),
                Expanded(
                  child: Text(
                    address.trim(),
                    style: TextStyle(
                      fontSize: AppTextSize.body,
                      color: AppColors.primaryText,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
