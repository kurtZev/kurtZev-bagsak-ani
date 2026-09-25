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
  // Existing BagSakAni palette, as on My Store and the location picker.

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
      return 'Your session expired. Please log in again to manage your shop location.';
    }
    if (error is NetworkException) {
      return 'No connection to the server. Please check your internet and try again.';
    }
    if (error is ApiException) {
      if (error.statusCode == 500) {
        return 'Something went wrong on our side. Please try again shortly.';
      }
      return error.message;
    }
    return 'Something went wrong. Please try again.';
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
          title: current == null ? 'Set Shop Location' : 'Edit Shop Location',
          markerLabel: 'Shop Location',
          confirmLabel: 'Use This Location',
          helperText: 'Search for your shop, tap "Use My Location", or tap '
              'the map where your shop is.',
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
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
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
      _showMessage('Shop location saved. Buyers can now find your shop on the map.');
      _refreshCachedSellerProfile();
    } catch (e) {
      if (!mounted) return;
      final message = _friendlyError(e);
      setState(() {
        _isSaving = false;
        _saveError = message;
        _failedSave = pending;
      });
      _showMessage('Your shop location was not saved. $message');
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
            tooltip: 'Back',
            onPressed: _isSaving ? null : () => Navigator.maybePop(context),
            icon: Icon(
              Icons.arrow_back_ios_new_rounded,
              color: AppColors.primaryGreen,
              size: 20,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(
              'Shop Location',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.primaryGreen,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (_shop != null)
            IconButton(
              tooltip: 'Refresh',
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
                const Expanded(child: SkeletonMap(label: 'Loading shop location')),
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
              const Expanded(child: SkeletonMap(label: 'Loading shop location')),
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
        title: 'Could not load your shop',
        message: _loadError!,
        actionLabel: 'Try Again',
        onAction: _loadShop,
      );
    }
    final shop = _shop;
    if (shop == null) {
      return const _CenteredMessage(
        icon: Icons.storefront_outlined,
        title: 'No seller profile yet',
        message: 'Register as a BagSakAni seller first, then set your shop '
            'location so buyers can find you.',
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
                  badge: 'My Shop',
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
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Row(
                  children: [
                    Icon(Icons.add_location_alt_outlined, color: AppColors.primaryGreen),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Your shop is not on the map yet. Set your shop '
                        'location so buyers can find you.',
                        style: TextStyle(fontSize: 13.5, color: AppColors.primaryText, height: 1.35),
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
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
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
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryText,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _StatusChip(onMap: hasPin),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.location_on_rounded, size: 18, color: AppColors.primaryGreen),
                const SizedBox(width: 8),
                Expanded(
                  child: hasPin
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              place.isNotEmpty ? place : 'No address saved',
                              style: TextStyle(
                                fontSize: 14,
                                color: AppColors.primaryText,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              point.formattedCoordinates,
                              key: const ValueKey('saved-shop-coordinates'),
                              style: TextStyle(fontSize: 12.5, color: AppColors.secondaryText),
                            ),
                          ],
                        )
                      : Text(
                          'No shop location saved yet.',
                          style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText),
                        ),
                ),
              ],
            ),
          ),
          if (_saveError != null) ...[
            const SizedBox(height: 10),
            _buildSaveError(),
          ],
          const SizedBox(height: 12),
          SizedBox(
            height: 48,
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
                    ? 'Saving...'
                    : (hasPin ? 'Edit Shop Location' : 'Set Shop Location'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGreen,
                disabledBackgroundColor: AppColors.primaryGreen.withValues(alpha: 0.55),
                foregroundColor: AppColors.onPrimary,
                disabledForegroundColor: AppColors.onPrimary,
                elevation: 0,
                // The app theme's Size.fromHeight means "infinitely wide".
                minimumSize: const Size(0, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: _isSaving ? null : _openStoreDetails,
              icon: const Icon(Icons.storefront_outlined, size: 18),
              label: const Text(
                'Store Details',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryGreen,
                side: BorderSide(color: AppColors.primaryGreen),
                minimumSize: const Size(0, 44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            hasPin
                ? 'Approved shops with a saved location appear on the buyers\' '
                    'BagSakAni Map. This is your permanent shop location — it is '
                    'separate from your buyer location and delivery addresses.'
                : 'Your shop location is saved to your seller profile and shown '
                    'to buyers on the BagSakAni Map. It is separate from your '
                    'buyer location and delivery addresses.',
            style: TextStyle(fontSize: 12.5, color: AppColors.secondaryText, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _buildSaveError() {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: AppColors.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Not saved: $_saveError',
              style: TextStyle(fontSize: 13, color: AppColors.error, height: 1.35),
            ),
          ),
          if (_failedSave != null)
            TextButton(
              onPressed: _isSaving ? null : () => _save(_failedSave!),
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
              child: const Text('Try Again'),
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
        labelStyle: TextStyle(fontSize: 14, color: AppColors.secondaryText),
        hintStyle: TextStyle(fontSize: 13.5, color: AppColors.secondaryText),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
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
                  'Confirm Shop Location',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryGreen,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Coordinates: ${widget.point.formattedCoordinates}',
                  style: TextStyle(fontSize: 13, color: AppColors.primaryText),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  key: const ValueKey('confirm-shop-address'),
                  controller: _address,
                  maxLines: 2,
                  minLines: 1,
                  style: const TextStyle(fontSize: 14),
                  decoration: _decoration(
                    'Shop Address *',
                    'e.g. Poblacion, Barotac Nuevo, Iloilo',
                  ),
                  validator: (value) => (value == null || value.trim().isEmpty)
                      ? 'Enter your shop address'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _barangay,
                  style: const TextStyle(fontSize: 14),
                  decoration: _decoration('Barangay', 'e.g. Sohoton'),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.primaryGreen,
                            side: BorderSide(color: AppColors.primaryGreen),
                            minimumSize: const Size(0, 46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          child: const Text('Cancel'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: ElevatedButton(
                          onPressed: _submit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primaryGreen,
                            foregroundColor: AppColors.onPrimary,
                            elevation: 0,
                            minimumSize: const Size(0, 46),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          child: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Save Shop Location',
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: onMap ? AppColors.elevatedSurface : AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 7, color: color),
          const SizedBox(width: 5),
          Text(
            onMap ? 'On the map' : 'Not on map',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color),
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
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: AppColors.secondaryText),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: AppColors.secondaryText,
                height: 1.4,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(actionLabel!),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primaryGreen,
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
