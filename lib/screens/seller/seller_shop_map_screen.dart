import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/geo_point.dart';
import '../../models/seller.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/map_service.dart';
import '../../services/store_service.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/map/location_picker_map.dart';
import '../location/location_picker_screen.dart';
import 'seller_store_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Loads the signed-in seller's own shop; null when they have no seller
/// profile.
typedef MyShopLoader = Future<Seller?> Function();

/// Persists the seller's shop pin and returns the shop as the server saved it.
typedef ShopLocationSaver = Future<Seller> Function({
  required GeoPoint point,
  required String address,
  String? barangay,
});

/// Lets the seller choose a point: search, "Use My Location", or tap the map.
typedef ShopLocationPicker = Future<LocationPickerResult?> Function(
  BuildContext context,
  ResolvedLocation? current,
);

/// Seller Mode "Map" — add and manage the seller's own shop location.
///
/// This is the SELLER map. It only ever shows and edits the signed-in
/// seller's own shop pin (`SellerProfile.latitude/longitude` via
/// PATCH /api/sellers/me/). Store discovery for buyers is the separate
/// NearbyStoresScreen on the buyer's Map tab; the buyer's GPS location and an
/// order's delivery pin are separate records this screen never reads or writes.
class SellerShopMapScreen extends StatefulWidget {
  @visibleForTesting
  final MyShopLoader? shopLoader;

  @visibleForTesting
  final ShopLocationSaver? locationSaver;

  @visibleForTesting
  final ShopLocationPicker? locationPicker;

  const SellerShopMapScreen({
    super.key,
    this.shopLoader,
    this.locationSaver,
    this.locationPicker,
  });

  @override
  State<SellerShopMapScreen> createState() => _SellerShopMapScreenState();
}

class _SellerShopMapScreenState extends State<SellerShopMapScreen> {
  // Existing BagsakAni palette, as on My Store and the location picker.

  Seller? _shop;
  bool _isLoading = true;
  bool _isSaving = false;
  String? _loadError;

  /// A confirmed choice whose save failed, kept so "Try Again" does not make
  /// the seller pick the point a second time.
  _PendingShopLocation? _failedSave;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _loadShop();
  }

  // LOADING -------------------------------------------------------------------

  Future<void> _loadShop() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final loader = widget.shopLoader ?? storeService.fetchMyStore;
      final shop = await loader();
      if (!mounted) return;
      setState(() {
        _shop = shop;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = _friendlyError(e);
      });
    }
  }

  String _friendlyError(Object error) {
    if (error is UnauthorizedException) {
      return l10n.yourSessionExpiredPleaseLogIn4;
    }
    if (error is NetworkException) {
      return l10n.noConnectionToTheServerPlease;
    }
    if (error is ApiException) {
      if (error.statusCode == 500) {
        return l10n.somethingWentWrongOnOurSide;
      }
      return error.message;
    }
    return l10n.somethingWentWrongPleaseTryAgain;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideAppSnackBar()
      ..showAppSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  // PICK → CONFIRM → SAVE -----------------------------------------------------

  Future<void> _pickLocation() async {
    final shop = _shop;
    if (shop == null || _isSaving) return;

    final current = shop.location == null
        ? null
        : ResolvedLocation(point: shop.location!, address: shop.address);

    final picker = widget.locationPicker ?? _openPicker;
    final result = await picker(context, current);
    if (result == null || !mounted) return;

    // The picker falls back to raw coordinates when it cannot resolve an
    // address; never replace a real saved address with those.
    final pickedAddress = result.address.trim();
    final looksLikeCoordinates =
        pickedAddress == result.location.point.formattedCoordinates;
    final suggestedAddress = pickedAddress.isNotEmpty && !looksLikeCoordinates
        ? pickedAddress
        : shop.address;

    final pending = await _confirmLocation(
      point: result.location.point,
      address: suggestedAddress,
      barangay: shop.barangay,
    );
    if (pending == null || !mounted) return;

    await _save(pending);
  }

  Future<LocationPickerResult?> _openPicker(
    BuildContext context,
    ResolvedLocation? current,
  ) {
    return Navigator.push<LocationPickerResult>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          title: current == null ? l10n.setShopLocation : l10n.editShopLocation,
          markerLabel: l10n.shopLocation,
          confirmLabel: l10n.useThisLocation,
          helperText: l10n.searchForYourShopTapUse,
          useCentrePin: false,
          initialLocation: current?.point,
          initialSelection: current,
        ),
      ),
    );
  }

  /// The last look before saving, with the shop address editable.
  Future<_PendingShopLocation?> _confirmLocation({
    required GeoPoint point,
    required String address,
    required String barangay,
  }) {
    return showModalBottomSheet<_PendingShopLocation>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (_) => _ConfirmShopLocationSheet(
        point: point,
        initialAddress: address,
        initialBarangay: barangay,
      ),
    );
  }

  Future<void> _save(_PendingShopLocation pending) async {
    setState(() {
      _isSaving = true;
      _saveError = null;
      _failedSave = null;
    });

    try {
      final saver = widget.locationSaver ?? storeService.saveMyShopLocation;
      final saved = await saver(
        point: pending.point,
        address: pending.address,
        barangay: pending.barangay,
      );
      if (!mounted) return;

      setState(() {
        _shop = saved;
        _isSaving = false;
      });
      _showMessage(l10n.shopLocationSavedBuyersCanNow);
      _refreshCachedSellerProfile();
    } catch (e) {
      if (!mounted) return;
      final message = _friendlyError(e);
      setState(() {
        _isSaving = false;
        _saveError = message;
        _failedSave = pending;
      });
      _showMessage(l10n.yourShopLocationWasNotSaved(message));
    }
  }

  /// Other seller screens read the cached seller profile; refresh it so they
  /// show the new pin. Best effort — the save itself already succeeded.
  void _refreshCachedSellerProfile() {
    try {
      context.read<AuthProvider>().refreshProfile();
    } catch (_) {
      // No AuthProvider above this screen (e.g. in isolation); nothing cached.
    }
  }

  Future<void> _openStoreDetails() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerStoreScreen()),
    );
    if (mounted && widget.shopLoader == null) _loadShop();
  }

  // BUILD ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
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
            tooltip: l10n.back,
            onPressed: _isSaving ? null : () => Navigator.maybePop(context),
            icon: Icon(
              Icons.arrow_back_rounded,
              color: AppColors.primaryGreen,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpace.xxs),
          Expanded(
            child: Text(
              l10n.shopLocation,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
            ),
          ),
          if (_shop != null)
            IconButton(
              tooltip: l10n.refresh,
              onPressed: _isSaving || _isLoading ? null : _loadShop,
              icon: Icon(Icons.refresh_rounded, color: AppColors.primaryGreen),
            ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      // Blank map area + details panel: no pins until the shop's saved
      // location has actually loaded.
      return LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 840) {
            return Row(
              children: [
                Expanded(child: SkeletonMap(label: l10n.loadingShopLocation)),
                SizedBox(
                  width: 380,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border(left: BorderSide(color: AppColors.border)),
                    ),
                    child: const Align(
                      alignment: Alignment.topCenter,
                      child: SkeletonMapPanel(),
                    ),
                  ),
                ),
              ],
            );
          }
          return Column(
            children: [
              Expanded(child: SkeletonMap(label: l10n.loadingShopLocation)),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: const SkeletonMapPanel(),
              ),
            ],
          );
        },
      );
    }
    if (_loadError != null) {
      return _CenteredMessage(
        icon: Icons.cloud_off_rounded,
        title: l10n.couldNotLoadYourShop,
        message: _loadError!,
        actionLabel: l10n.tryAgain,
        onAction: _loadShop,
      );
    }
    final shop = _shop;
    if (shop == null) {
      return _CenteredMessage(
        icon: Icons.storefront_outlined,
        title: l10n.noSellerProfileYet,
        message: l10n.registerAsABagsakaniSellerFirst2,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 840;
        final map = _buildMap(shop);
        final panel = _buildPanel(shop);

        if (wide) {
          return Row(
            children: [
              Expanded(child: map),
              SizedBox(
                width: 380,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border(left: BorderSide(color: AppColors.border)),
                  ),
                  child: SingleChildScrollView(child: panel),
                ),
              ),
            ],
          );
        }

        return Column(
          children: [
            Expanded(child: map),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight * 0.6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: SingleChildScrollView(child: panel),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMap(Seller shop) {
    final point = shop.location;

    return Stack(
      children: [
        Positioned.fill(
          child: LocationPickerMap(
            // A new key re-centres the map on a newly saved pin.
            key: ValueKey('seller-shop-map-${point?.latitude}-${point?.longitude}'),
            initialLocation: point,
            markers: [
              if (point != null)
                MapMarkerData(
                  id: 'my-shop',
                  point: point,
                  label: shop.shopName,
                  badge: l10n.myShop,
                  imageUrl: shop.shopImage,
                  style: MapMarkerStyle.avatar,
                  isSelected: true,
                ),
            ],
            allowLocationSelection: false,
            allowCurrentLocation: false,
            showDeliveryMarker: false,
            showSellerMarker: false,
            initialZoom: MapProviderConfig.defaultZoom,
          ),
        ),
        if (point == null)
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: Material(
              color: AppColors.surface,
              elevation: 2,
              shadowColor: AppColors.shadow.withValues(alpha: 0.26),
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Padding(
                padding: EdgeInsets.all(AppSpace.md),
                child: Row(
                  children: [
                    Icon(Icons.add_location_alt_outlined, color: AppColors.primaryGreen),
                    SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Text(
                        l10n.yourShopIsNotOnThe,
                        style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText, height: 1.35),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPanel(Seller shop) {
    final point = shop.location;
    final hasPin = point != null;
    final place = [
      if (shop.barangay.trim().isNotEmpty) 'Brgy. ${shop.barangay.trim()}',
      if (shop.address.trim().isNotEmpty) shop.address.trim(),
    ].join(', ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  shop.shopName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleMedium,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              _StatusChip(onMap: hasPin),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Container(
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.location_on_rounded, size: 18, color: AppColors.primaryGreen),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: hasPin
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              place.isNotEmpty ? place : l10n.noAddressSaved,
                              style: TextStyle(
                                fontSize: AppTextSize.body,
                                color: AppColors.primaryText,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: AppSpace.xs),
                            Text(
                              point.formattedCoordinates,
                              key: const ValueKey('saved-shop-coordinates'),
                              style: context.text.bodySmall,
                            ),
                          ],
                        )
                      : Text(
                          l10n.noShopLocationSavedYet,
                          style: context.text.bodySmall,
                        ),
                ),
              ],
            ),
          ),
          if (_saveError != null) ...[
            const SizedBox(height: AppSpace.md),
            _buildSaveError(),
          ],
          const SizedBox(height: AppSpace.md),
          SizedBox(
            child: ElevatedButton.icon(
              onPressed: _isSaving ? null : _pickLocation,
              icon: _isSaving
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.onPrimary,
                      ),
                    )
                  : Icon(
                      hasPin ? Icons.edit_location_alt_rounded : Icons.add_location_alt_rounded,
                      size: 20,
                    ),
              label: Text(
                _isSaving
                    ? l10n.saving2
                    : (hasPin ? l10n.editShopLocation : l10n.setShopLocation),
                style: const TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700),
              ),
              style: ElevatedButton.styleFrom(
                disabledBackgroundColor: AppColors.primaryGreen.withValues(alpha: 0.55),
                disabledForegroundColor: AppColors.onPrimary,
                // The app theme's Size.fromHeight means "infinitely wide".
                minimumSize: const Size(0, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          SizedBox(
            child: OutlinedButton.icon(
              onPressed: _isSaving ? null : _openStoreDetails,
              icon: const Icon(Icons.storefront_outlined, size: 18),
              label: Text(
                l10n.storeDetails,
                style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppColors.primaryGreen),
                minimumSize: const Size(0, 44),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Text(
            hasPin
                ? l10n.approvedShopsWithASavedLocation
                : l10n.yourShopLocationIsSavedTo,
            style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _buildSaveError() {
    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.xs, AppSpace.sm),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: AppColors.error),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              l10n.notSaved(_saveError),
              style: TextStyle(fontSize: AppTextSize.small, color: AppColors.error, height: 1.35),
            ),
          ),
          if (_failedSave != null)
            TextButton(
              onPressed: _isSaving ? null : () => _save(_failedSave!),
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
              child: Text(l10n.tryAgain),
            ),
        ],
      ),
    );
  }
}

class _PendingShopLocation {
  final GeoPoint point;
  final String address;
  final String barangay;

  const _PendingShopLocation({
    required this.point,
    required this.address,
    required this.barangay,
  });
}

class _ConfirmShopLocationSheet extends StatefulWidget {
  final GeoPoint point;
  final String initialAddress;
  final String initialBarangay;

  const _ConfirmShopLocationSheet({
    required this.point,
    required this.initialAddress,
    required this.initialBarangay,
  });

  @override
  State<_ConfirmShopLocationSheet> createState() =>
      _ConfirmShopLocationSheetState();
}

class _ConfirmShopLocationSheetState extends State<_ConfirmShopLocationSheet> {

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _address =
      TextEditingController(text: widget.initialAddress);
  late final TextEditingController _barangay =
      TextEditingController(text: widget.initialBarangay);

  @override
  void dispose() {
    _address.dispose();
    _barangay.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.pop(
      context,
      _PendingShopLocation(
        point: widget.point,
        address: _address.text.trim(),
        barangay: _barangay.text.trim(),
      ),
    );
  }

  InputDecoration _decoration(String label, String hint) => InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        filled: true,
        fillColor: AppColors.inputBackground,
        labelStyle: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
        hintStyle: context.text.bodySmall,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: AppColors.primaryGreen),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          14,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.confirmShopLocation,
                  style: TextStyle(
                    fontSize: AppTextSize.bodyLarge,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryGreen,
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  l10n.coordinates2(widget.point.formattedCoordinates),
                  style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText),
                ),
                const SizedBox(height: AppSpace.lg),
                TextFormField(
                  key: const ValueKey('confirm-shop-address'),
                  controller: _address,
                  maxLines: 2,
                  minLines: 1,
                  style: const TextStyle(fontSize: AppTextSize.body),
                  decoration: _decoration(
                    l10n.shopAddress,
                    l10n.eGPoblacionBarotacNuevoIloilo,
                  ),
                  validator: (value) => (value == null || value.trim().isEmpty)
                      ? l10n.enterYourShopAddress
                      : null,
                ),
                const SizedBox(height: AppSpace.md),
                TextFormField(
                  controller: _barangay,
                  style: const TextStyle(fontSize: AppTextSize.body),
                  decoration: _decoration(l10n.barangay, l10n.eGSohoton),
                ),
                const SizedBox(height: AppSpace.lg),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: AppColors.primaryGreen),
                            minimumSize: const Size(0, 46),
                          ),
                          child: Text(l10n.cancel),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: SizedBox(
                        child: ElevatedButton(
                          onPressed: _submit,
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(0, 46),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              l10n.saveShopLocation,
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final bool onMap;

  const _StatusChip({required this.onMap});

  @override
  Widget build(BuildContext context) {
    final color = onMap
        ? AppColors.brightAccent
        : AppColors.secondaryText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
      decoration: BoxDecoration(
        color: onMap ? AppColors.elevatedSurface : AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 7, color: color),
          const SizedBox(width: AppSpace.xs),
          Text(
            onMap ? l10n.onTheMap : l10n.notOnMap,
            style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}

class _CenteredMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _CenteredMessage({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: AppColors.secondaryText),
            const SizedBox(height: AppSpace.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTextSize.body,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
            const SizedBox(height: AppSpace.sm),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTextSize.small,
                color: AppColors.secondaryText,
                height: 1.4,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: AppSpace.lg),
              OutlinedButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(actionLabel!),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: AppColors.primaryGreen),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
