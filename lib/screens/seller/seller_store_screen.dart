import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../utils/image_picking.dart';

import '../../models/category.dart';
import '../../models/geo_point.dart';
import '../../models/seller.dart';
import '../../services/api_service.dart';
import '../../services/product_service.dart';
import '../../services/map_service.dart';
import '../../services/store_service.dart';
import '../../services/subscription_service.dart';
import '../../widgets/map/location_picker_map.dart';
import '../../widgets/responsive_layout.dart';
import '../location/location_map_view_screen.dart';
import '../location/location_picker_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';

/// Seller store management — "My Store".
///
/// A BagSakAni store is the seller's own profile, so this screen reads and
/// writes the existing seller profile (shop name, description, address,
/// coordinates, produce type, phone, opening hours, shop photo) rather than
/// creating a second store record. Once a location is saved, the shop appears
/// on the buyers' Nearby Stores map.
class SellerStoreScreen extends StatefulWidget {
  const SellerStoreScreen({super.key});

  @override
  State<SellerStoreScreen> createState() => _SellerStoreScreenState();
}

class _SellerStoreScreenState extends State<SellerStoreScreen> {
  // Existing BagSakAni palette.

  static const int _maxImageBytes = 5 * 1024 * 1024;

  final _formKey = GlobalKey<FormState>();

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _barangayController = TextEditingController();
  final TextEditingController _contactController = TextEditingController();

  Seller? _store;
  ResolvedLocation? _location;
  String _category = '';
  TimeOfDay? _openingTime;
  TimeOfDay? _closingTime;

  Uint8List? _pickedImageBytes;
  String? _pickedImageName;

  List<Category> _categories = [];

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isRemoving = false;
  bool _isEditing = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadStore();
    _loadCategories();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _addressController.dispose();
    _barangayController.dispose();
    _contactController.dispose();
    super.dispose();
  }

  // LOADING
  Future<void> _loadStore() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final store = await storeService.fetchMyStore();
      if (!mounted) return;
      setState(() {
        _store = store;
        _isLoading = false;
      });
      if (store != null) _fillFormFrom(store);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = _friendlyError(e);
      });
    }
  }

  /// Categories are reused from the marketplace's own list; a failure here is
  /// not fatal, the seller can still type their produce type.
  Future<void> _loadCategories() async {
    try {
      final categories = await productService.getCategories();
      if (mounted) setState(() => _categories = categories);
    } catch (_) {
      // Silently ignored — the category field falls back to free text.
    }
  }

  void _fillFormFrom(Seller store) {
    _nameController.text = store.shopName;
    _descriptionController.text = store.description;
    _addressController.text = store.address;
    _barangayController.text = store.barangay;
    _contactController.text = store.phone;
    if (_category.isEmpty) _category = store.produceType;

    final point = store.location;
    if (point != null) {
      _location = ResolvedLocation(point: point, address: store.address);
    }

    _openingTime = _parseApiTime(store.openingTime);
    _closingTime = _parseApiTime(store.closingTime);
  }

  /// Reads Django's "HH:MM:SS" back into a [TimeOfDay]; null when unset or in
  /// an unexpected shape, so a bad value never breaks the form.
  TimeOfDay? _parseApiTime(String value) {
    final parts = value.split(':');
    if (parts.length < 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return TimeOfDay(hour: hour, minute: minute);
  }

  String _friendlyError(Object error) {
    if (error is UnauthorizedException) {
      return 'Your session expired. Please log in again to manage your store.';
    }
    if (error is NetworkException) {
      return 'No connection to the server. Please check your internet and try again.';
    }
    if (error is ApiException) {
      switch (error.statusCode) {
        case 400:
          return error.message;
        case 403:
          // Covers both "not your store" and "store mapping needs Pro"; the
          // backend already words each one for the seller.
          return error.message;
        case 500:
          return 'Something went wrong on our side. Please try again shortly.';
        default:
          return error.message;
      }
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

  // LOCATION
  /// Opens the shared map picker in tap-to-place mode.
  Future<void> _selectLocation() async {
    final result = await Navigator.push<LocationPickerResult>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          title: 'Select Store Location',
          markerLabel: 'Store Location',
          confirmLabel: 'Confirm Location',
          helperText: 'Tap the map to place your store, or drop a pin with '
              '"Use My Location".',
          useCentrePin: false,
          initialLocation: _location?.point,
          initialSelection: _location,
        ),
      ),
    );

    if (result == null || !mounted) return;

    setState(() {
      _location = result.location;
      // Reverse geocoding may have failed, in which case the picker returns
      // the coordinates — the seller can still type a proper address.
      if (_addressController.text.trim().isEmpty && result.address.isNotEmpty) {
        _addressController.text = result.address;
      }
    });
  }

  void _viewOnMap() {
    final point = _location?.point ?? _store?.location;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocationMapViewScreen(
          title: 'Store Location',
          sellerLocation: point,
          sellerLabel: _nameController.text.trim().isNotEmpty
              ? _nameController.text.trim()
              : (_store?.shopName ?? 'My Store'),
          sellerAddress: _addressController.text.trim(),
        ),
      ),
    );
  }

  // PHOTO
  Future<void> _pickStorePhoto() async {
    // Reuses the app's existing image_picker flow — no new storage layer.
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: Icon(Icons.photo_camera_outlined, color: AppColors.primaryGreen),
              title: const Text('Take Photo with Camera'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
              title: const Text('Choose from Photo Gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    final picked = await AppImagePicker.pick(
      source: source,
      onError: _showMessage,
      maxBytes: _maxImageBytes,
    );

    // Cancelled, denied or unreadable: keep the current store photo as it is.
    if (picked == null || !mounted) return;

    setState(() {
      _pickedImageBytes = picked.bytes;
      _pickedImageName = picked.filename;
    });
  }

  // SAVING
  Future<void> _confirmAndSave() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    if (_location == null) {
      _showMessage('Please select your store location on the map first.');
      return;
    }

    final confirmed = await _showConfirmSheet();
    if (confirmed != true) return;

    await _save();
  }

  /// The "Confirm Store" summary from the spec — a last look before saving.
  Future<bool?> _showConfirmSheet() {
    final location = _location!;

    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Confirm Store',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryGreen,
                ),
              ),
              const SizedBox(height: 14),
              _confirmRow('Store', _nameController.text.trim()),
              const SizedBox(height: 10),
              _confirmRow(
                'Location',
                '📍 ${[
                  if (_barangayController.text.trim().isNotEmpty)
                    'Brgy. ${_barangayController.text.trim()}',
                  _addressController.text.trim(),
                ].join(', ')}',
              ),
              const SizedBox(height: 10),
              _confirmRow('Coordinates', location.point.formattedCoordinates),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.primaryGreen,
                          side: BorderSide(color: AppColors.primaryGreen),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        child: const Text('Edit'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryGreen,
                          foregroundColor: AppColors.onPrimary,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Save Store Location',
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
    );
  }

  Widget _confirmRow(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppColors.secondaryText,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(fontSize: 13.5, color: AppColors.primaryText, height: 1.35),
        ),
      ],
    );
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);

    try {
      final saved = await storeService.saveMyStore(
        storeName: _nameController.text,
        address: _addressController.text,
        barangay: _barangayController.text,
        location: _location!,
        description: _descriptionController.text,
        category: _category,
        contactNumber: _contactController.text,
        // Hours are Pro store customization; sending them on another plan
        // would make the server refuse the whole save, pin included.
        openingTime: _canSetHours ? _formatTimeForApi(_openingTime) : null,
        closingTime: _canSetHours ? _formatTimeForApi(_closingTime) : null,
        imageBytes: _pickedImageBytes,
        imageFilename: _pickedImageName,
      );

      if (!mounted) return;
      setState(() {
        _store = saved;
        _isSaving = false;
        _isEditing = false;
        _pickedImageBytes = null;
        _pickedImageName = null;
      });
      _fillFormFrom(saved);
      _showMessage('Your store has been saved. Buyers can now find you on the map.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      _showMessage(_friendlyError(e));
    }
  }

  bool get _canSetHours =>
      subscriptionService.hasFeature(PlanFeature.storeCustomization);

  /// Django's TimeField wants "HH:MM:SS"; null when the seller left it unset.
  String? _formatTimeForApi(TimeOfDay? time) {
    if (time == null) return null;
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$hour:$minute:00';
  }

  Future<void> _pickTime({required bool isOpening}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: (isOpening ? _openingTime : _closingTime) ??
          const TimeOfDay(hour: 6, minute: 0),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isOpening) {
        _openingTime = picked;
      } else {
        _closingTime = picked;
      }
    });
  }

  // BUILD
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: ResponsiveBreakpoints.formMaxWidth + 120,
            ),
            child: Column(
              children: [
                _buildHeader(),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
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
        border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _isSaving ? null : () => Navigator.maybePop(context),
            splashRadius: 22,
            icon: Icon(
              Icons.arrow_back_ios_new_rounded,
              color: AppColors.primaryGreen,
              size: 20,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(
              'My Store',
              style: TextStyle(
                color: AppColors.primaryGreen,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      // No map pin or address until the saved store record has loaded.
      return const SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: SkeletonShimmer(
          semanticLabel: 'Loading store',
          child: Column(
            children: [
              SizedBox(
                height: 180,
                child: SkeletonMap(label: 'Loading store location'),
              ),
              SkeletonMapPanel(),
            ],
          ),
        ),
      );
    }

    if (_loadError != null) {
      return _buildLoadError();
    }

    if (_store == null) {
      return _buildNoSellerProfile();
    }

    if (_isEditing) {
      return _buildStoreForm();
    }

    return _store!.hasMapLocation ? _buildStoreSummary() : _buildEmptyStore();
  }

  Widget _buildLoadError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 40, color: AppColors.secondaryText),
            const SizedBox(height: 12),
            Text(
              _loadError!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: AppColors.secondaryText, height: 1.4),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _loadStore,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Try Again'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryGreen,
                side: BorderSide(color: AppColors.primaryGreen),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Reached when the signed-in account has no seller profile at all.
  Widget _buildNoSellerProfile() {
    return Center(
      child: Padding(
        padding: EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.storefront_outlined, size: 44, color: AppColors.secondaryText),
            SizedBox(height: 12),
            Text(
              'No seller profile yet',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'Register as a BagSakAni seller first, then add your store '
              'location so buyers can find you.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyStore() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_location_alt_outlined,
                size: 46, color: AppColors.secondaryText),
            const SizedBox(height: 14),
            Text(
              "You don't have a store location yet.",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Add your store so buyers can discover you on the BagSakAni map.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText, height: 1.4),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: 220,
              height: 48,
              child: ElevatedButton(
                onPressed: () => setState(() => _isEditing = true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryGreen,
                  foregroundColor: AppColors.onPrimary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  'Add My Store',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStoreSummary() {
    final store = _store!;
    final hours = _storeHoursLabel();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  store.shopName,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryText,
                  ),
                ),
                if (store.isOpen != null) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        Icons.circle,
                        size: 8,
                        color: store.isOpen!
                            ? AppColors.brightAccent
                            : AppColors.error,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        store.isOpen! ? 'Open now' : 'Closed now',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: store.isOpen!
                              ? AppColors.brightAccent
                              : AppColors.error,
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                _buildPinPreview(store.location!, onTap: _viewOnMap),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('📍 ', style: TextStyle(fontSize: 14)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                if (store.barangay.isNotEmpty)
                                  'Brgy. ${store.barangay}',
                                store.address.isNotEmpty
                                    ? store.address
                                    : store.location!.formattedCoordinates,
                              ].join(', '),
                              style: TextStyle(
                                fontSize: 14,
                                color: AppColors.primaryText,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              store.location!.formattedCoordinates,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (store.description.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    store.description,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: AppColors.secondaryText,
                      height: 1.4,
                    ),
                  ),
                ],
                if (store.phone.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _summaryLine(Icons.call_outlined, store.phone),
                ],
                if (hours.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  _summaryLine(Icons.schedule, hours),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: OutlinedButton(
                          onPressed: () => setState(() => _isEditing = true),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.primaryGreen,
                            side: BorderSide(color: AppColors.primaryGreen),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          child: const Text('Edit Store'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: ElevatedButton(
                          onPressed: _viewOnMap,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primaryGreen,
                            foregroundColor: AppColors.onPrimary,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          child: const Text(
                            'View on Map',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 40,
                  child: TextButton.icon(
                    onPressed: _isRemoving ? null : _confirmRemoveFromMap,
                    icon: _isRemoving
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.location_off_outlined, size: 17),
                    label: const Text('Remove from Map'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Your store is visible to buyers on the BagSakAni Map. Buyers can '
            'tap your pin to see your store, get directions, and shop your '
            'products.',
            style: TextStyle(fontSize: 12.5, color: AppColors.secondaryText, height: 1.4),
          ),
        ],
      ),
    );
  }

  // REMOVE FROM MAP (soft-deactivate)
  Future<void> _confirmRemoveFromMap() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove from Map?'),
        content: const Text(
          'Your store will be hidden from the buyers\' Nearby Stores map. '
          'Your store details are kept, and you can place your pin again '
          'anytime to go live.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await _removeFromMap();
  }

  Future<void> _removeFromMap() async {
    setState(() => _isRemoving = true);
    try {
      final updated = await storeService.removeFromMap();
      if (!mounted) return;
      setState(() {
        _store = updated;
        _location = null;
        _isRemoving = false;
      });
      _showMessage('Your store has been removed from the map.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isRemoving = false);
      _showMessage(_friendlyError(e));
    }
  }

  String _storeHoursLabel() {
    final opening = _openingTime;
    final closing = _closingTime;
    if (opening == null || closing == null) return '';
    if (opening == closing) return 'Open 24 hours';
    return '${opening.format(context)} - ${closing.format(context)}';
  }

  Widget _summaryLine(IconData icon, String value) {
    return Row(
      children: [
        Icon(icon, size: 14, color: AppColors.secondaryText),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            value,
            style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
          ),
        ),
      ],
    );
  }

  // STORE FORM
  Widget _buildStoreForm() {
    return Form(
      key: _formKey,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Store Location',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
            const SizedBox(height: 8),
            _buildLocationCard(),

            const SizedBox(height: 18),
            Text(
              'Store Information',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryText,
              ),
            ),
            const SizedBox(height: 10),

            _field(
              label: 'Store Name *',
              controller: _nameController,
              hint: 'e.g. Green Harvest Farm',
              validator: (value) => (value == null || value.trim().length < 2)
                  ? 'Enter your store name'
                  : null,
            ),
            const SizedBox(height: 12),

            _field(
              label: 'Address *',
              controller: _addressController,
              hint: 'e.g. Barotac Nuevo, Iloilo',
              validator: (value) => (value == null || value.trim().isEmpty)
                  ? 'Enter your store address'
                  : null,
            ),
            const SizedBox(height: 12),

            _field(
              label: 'Barangay',
              controller: _barangayController,
              hint: 'e.g. Sohoton',
            ),
            const SizedBox(height: 12),

            // The shop bio buyers read on the shop page. Optional, saved
            // verbatim, and clearable — the hint is guidance, never content.
            _field(
              label: 'Description',
              controller: _descriptionController,
              hint: 'Add a short description of your shop.',
              maxLines: 3,
              maxLength: maxShopBioLength,
            ),
            const SizedBox(height: 12),

            _buildCategoryField(),
            const SizedBox(height: 12),

            _field(
              label: 'Contact Number',
              controller: _contactController,
              hint: '09XXXXXXXXX',
              keyboardType: TextInputType.phone,
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  child: _timeField(
                    label: 'Opening Time',
                    time: _openingTime,
                    onTap: _canSetHours ? () => _pickTime(isOpening: true) : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _timeField(
                    label: 'Closing Time',
                    time: _closingTime,
                    onTap: _canSetHours ? () => _pickTime(isOpening: false) : null,
                  ),
                ),
              ],
            ),
            if (!_canSetHours) ...[
              const SizedBox(height: 6),
              Text(
                'Store hours are a Pro feature. Your store and its map '
                'location save on any plan.',
                style: TextStyle(fontSize: 12.5, color: AppColors.secondaryText, height: 1.35),
              ),
            ],
            const SizedBox(height: 12),

            _buildPhotoField(),

            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _isSaving ? null : _confirmAndSave,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryGreen,
                  disabledBackgroundColor: AppColors.primaryGreen.withValues(alpha: 0.55),
                  foregroundColor: AppColors.onPrimary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
                child: _isSaving
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: AppColors.onPrimary,
                        ),
                      )
                    : const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.save_alt_rounded, size: 20),
                          SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Save Store Location',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton(
                onPressed: _isSaving
                    ? null
                    : () {
                        setState(() => _isEditing = false);
                        if (_store != null) _fillFormFrom(_store!);
                      },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primaryGreen,
                  side: BorderSide(color: AppColors.primaryGreen),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                child: const Text('Cancel'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A small, non-interactive map of the store pin — exactly what buyers will
  /// see on their map. Tapping it opens the full picker (or viewer).
  Widget _buildPinPreview(GeoPoint point, {required VoidCallback onTap}) {
    final name = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : (_store?.shopName ?? 'My Store');

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 170,
        child: Stack(
          children: [
            // Ignoring pointers keeps the page scrollable over the preview.
            IgnorePointer(
              child: LocationPickerMap(
                key: ValueKey('store-pin-${point.latitude}-${point.longitude}'),
                initialLocation: point,
                markers: [
                  MapMarkerData(
                    id: 'my-store',
                    point: point,
                    label: name,
                    imageUrl: _store?.shopImage,
                    style: MapMarkerStyle.avatar,
                    isSelected: true,
                  ),
                ],
                allowLocationSelection: false,
                showDeliveryMarker: false,
                allowCurrentLocation: false,
                showZoomControls: false,
                initialZoom: MapProviderConfig.defaultZoom,
              ),
            ),
            Positioned.fill(
              child: Material(
                color: Colors.transparent,
                child: InkWell(onTap: _isSaving ? null : onTap),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationCard() {
    final location = _location;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (location != null) ...[
            _buildPinPreview(location.point, onTap: _selectLocation),
            const SizedBox(height: 10),
          ],
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.elevatedSurface,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('📍 ', style: TextStyle(fontSize: 14)),
                Expanded(
                  child: location == null
                      ? Text(
                          'No store location selected yet.',
                          style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              location.displayLabel,
                              style: TextStyle(
                                fontSize: 14,
                                color: AppColors.primaryText,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              location.point.formattedCoordinates,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: OutlinedButton.icon(
              onPressed: _isSaving ? null : _selectLocation,
              icon: const Icon(Icons.map_outlined, size: 18),
              label: Text(
                location == null
                    ? 'Select Location on Map'
                    : 'Change Location on Map',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryGreen,
                side: BorderSide(color: AppColors.primaryGreen),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Reuses the marketplace's own categories; "Other" keeps the field usable
  /// when a seller's produce does not match any of them.
  Widget _buildCategoryField() {
    final names = <String>{
      ..._categories.map((c) => c.name).where((n) => n.isNotEmpty),
      if (_category.isNotEmpty) _category,
    }.toList()
      ..sort();

    if (names.isEmpty) {
      return _field(
        label: 'Store Category',
        controller: TextEditingController(text: _category),
        hint: 'e.g. Vegetables',
        onChanged: (value) => _category = value,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Store Category',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            color: AppColors.primaryText,
          ),
        ),
        const SizedBox(height: 6),
        DropdownButtonFormField<String>(
          initialValue: _category.isEmpty ? null : _category,
          isExpanded: true,
          hint: Text(
            'Select a category',
            style: TextStyle(fontSize: 14, color: AppColors.secondaryText),
          ),
          items: names
              .map(
                (name) => DropdownMenuItem(
                  value: name,
                  child: Text(name, style: const TextStyle(fontSize: 14)),
                ),
              )
              .toList(),
          onChanged: (value) => setState(() => _category = value ?? ''),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: AppColors.inputBackground,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
          ),
        ),
      ],
    );
  }

  Widget _buildPhotoField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Store Photo',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            color: AppColors.primaryText,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                color: AppColors.elevatedSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: _buildPhotoPreview(),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isSaving ? null : _pickStorePhoto,
                icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                label: const Text(
                  'Add Store Photo',
                  style: TextStyle(fontSize: 14),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primaryGreen,
                  side: BorderSide(color: AppColors.primaryGreen),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPhotoPreview() {
    if (_pickedImageBytes != null) {
      return Image.memory(_pickedImageBytes!, fit: BoxFit.cover);
    }

    final existing = _store?.shopImage?.trim() ?? '';
    if (existing.startsWith('http://') || existing.startsWith('https://')) {
      return Image.network(
        existing,
        frameBuilder: skeletonImageFrameBuilder,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) =>
            Icon(Icons.storefront, color: AppColors.primaryGreen, size: 24),
      );
    }

    return Icon(Icons.storefront, color: AppColors.primaryGreen, size: 24);
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    String hint = '',
    int maxLines = 1,
    int? maxLength,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
    ValueChanged<String>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            color: AppColors.primaryText,
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          maxLines: maxLines,
          maxLength: maxLength,
          keyboardType: keyboardType,
          validator: validator,
          onChanged: onChanged,
          enabled: !_isSaving,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: TextStyle(fontSize: 13.5, color: AppColors.secondaryText),
            filled: true,
            fillColor: AppColors.inputBackground,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
          ),
        ),
      ],
    );
  }

  Widget _timeField({
    required String label,
    required TimeOfDay? time,
    required VoidCallback? onTap,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            color: AppColors.primaryText,
          ),
        ),
        const SizedBox(height: 6),
        InkWell(
          onTap: _isSaving ? null : onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Icon(Icons.schedule, size: 17, color: AppColors.secondaryText),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    time == null ? 'Not set' : time.format(context),
                    style: TextStyle(
                      fontSize: 14,
                      color: time == null ? AppColors.secondaryText : AppColors.primaryText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
