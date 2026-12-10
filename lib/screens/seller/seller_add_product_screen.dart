import '../../utils/subscription_errors.dart';
import 'package:bagsak_ani/utils/seller_agreement_gate.dart';
import '../../widgets/product_selling_options.dart';
import '../../widgets/subscription_widgets.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';

import '../../config/feature_flags.dart';
import 'package:image_picker/image_picker.dart';
import '../../utils/image_picking.dart';
import '../../models/category.dart';
import '../../models/freshness_check_result.dart';
import '../../services/api_service.dart';
import '../../services/product_service.dart';
import '../../services/subscription_service.dart';
import '../../services/location_service.dart';
import '../../services/auth_provider.dart';
import '../../services/connectivity_service.dart';
import '../../services/listing_draft_store.dart';
import 'product_repository_screen.dart';
import 'seller_subscription_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../widgets/ai_disclaimer.dart';
import '../../widgets/freshness_check_panel.dart';
import '../../utils/freshness_errors.dart';
import '../../utils/scan_debug_log.dart';
import '../../widgets/freshness_scan_animation.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/localization/l10n.dart';
import '../../widgets/app_back_button.dart';
/// Scanner button labels: before a photo is chosen, and once one is.
String get kScanFreshnessLabel => l10n.scanFreshness;
String get kStartFreshnessScanLabel => l10n.startFreshnessScan;

class SellerAddProductScreen extends StatefulWidget {
  const SellerAddProductScreen({super.key});

  @override
  State<SellerAddProductScreen> createState() => _SellerAddProductScreenState();
}

class _SellerAddProductScreenState extends State<SellerAddProductScreen> {

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _priceController = TextEditingController();
  final TextEditingController _stockController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _conditionController = TextEditingController();

  // Location Controllers & State (4th District of Iloilo Service Area).
  // Starts empty: the seller's saved store pin fills it in when there is one,
  // otherwise the seller sets it with GPS or by choosing their town. It is
  // never pre-filled with a place the seller did not pick.
  final TextEditingController _locationNameController = TextEditingController();
  final TextEditingController _barangayController = TextEditingController();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _provinceController =
      TextEditingController(text: 'Iloilo');
  String? _selectedMunicipality;
  double? _latitude;
  double? _longitude;
  bool _isUsingCurrentLocation = false;
  bool _isManualLocationExpanded = false;

  String? _selectedCategory;
  int? _selectedCategoryId;
  String? _selectedUnit = 'kg';
  DateTime? _harvestDate;
  bool _availableForDelivery = true;
  bool _isSubmitting = false;

  /// Set once the product is saved, so leaving afterwards never asks.
  bool _published = false;

  // Selected product photos, cached as bytes so the preview and upload both
  // work on Flutter Web (which has no filesystem access and cannot use
  // dart:io.File / Image.file). Index 0 is always the cover photo.
  //
  // Empty means "the seller picked no photo" and stays empty unless they
  // actually capture or choose one — nothing is ever filled in on their behalf.
  final List<PickedImage> _pickedImages = [];
  bool _isImageLoading = false;

  // AI freshness scan of the selected cover photo, before publishing. The
  // button is always shown; Premium, "no photo" and errors are explained when
  // it is tapped. The backend decides every result and enforces Premium.
  //
  // States: idle (no photo) -> photo selected -> scanning (animation) ->
  // result / product undetected / error. Only one scan runs at a time.
  bool _isScanningFreshness = false;
  FreshnessCheckResult? _scanResult;
  PickedImage? _scannedImage;
  FreshnessScanIssue? _scanIssue;

  /// The photo being scanned right now, shown in the scanning animation.
  PickedImage? _scanningImage;

  /// The backend's answer, held while "Assessment complete" plays.
  FreshnessCheckResult? _pendingScanResult;

  /// The scan still describes the photo that will be published as the cover.
  bool get _scanMatchesCover =>
      _scannedImage != null && _pickedImages.isNotEmpty && identical(_pickedImages.first, _scannedImage);

  int get _maxImages => subscriptionService.getMaxImages();

  // ── Product Options / Variants ─────────────────────────────────────────────
  // Optional colour / size choices buyers pick from. Stock is tracked per row.
  final List<_VariantDraft> _variants = [];

  // ── Bagsak Presyo State ────────────────────────────────────────────────────
  bool _isBagsakPresyoEnabled = false;
  final TextEditingController _bagsakPriceController = TextEditingController();
  final TextEditingController _bagsakQuantityController = TextEditingController();
  final TextEditingController _bagsakReasonController = TextEditingController();
  DateTime? _bagsakExpiresAt;

  Future<void> _showImageSourceSheet() async {
    final int remaining = _maxImages - _pickedImages.length;
    if (remaining <= 0) {
      _showError(l10n.youHaveReachedYourPhotoLimit2(_maxImages));
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.lg, horizontal: AppSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.uploadProductPhotos,
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryGreen,
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Text(
                l10n.chooseClearPhotosOfYourFresh(remaining),
                style: context.text.bodySmall,
              ),
              const SizedBox(height: AppSpace.lg),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(AppSpace.sm),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(Icons.camera_alt_outlined, color: AppColors.primaryGreen),
                ),
                title: Text(l10n.takePhotoWithCamera, style: TextStyle(fontWeight: FontWeight.w600, fontSize: AppTextSize.body)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await _pickSingleImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(AppSpace.sm),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
                ),
                title: Text(l10n.chooseFromPhotoGallery, style: TextStyle(fontWeight: FontWeight.w600, fontSize: AppTextSize.body)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await _pickMultipleImages();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickSingleImage(ImageSource source) async {
    setState(() => _isImageLoading = true);

    final picked = await AppImagePicker.pick(
      source: source,
      onError: _showError,
    );

    if (!mounted) return;

    // Cancelled the camera, denied permission, or an unreadable file: leave
    // the gallery exactly as it was. Never substitute a photo.
    if (picked == null) {
      scanLog('No photo from ${source.name} (cancelled or unreadable); photos unchanged.');
    } else {
      logPickedImage(source.name, picked.bytes, picked.filename);
    }
    setState(() {
      if (picked != null) _pickedImages.add(picked);
      _isImageLoading = false;
    });
  }

  Future<void> _pickMultipleImages() async {
    setState(() => _isImageLoading = true);

    final picked = await AppImagePicker.pickMulti(
      remainingSlots: _maxImages - _pickedImages.length,
      onError: _showError,
    );

    if (!mounted) return;

    if (picked.isEmpty) scanLog('No photo from gallery (cancelled); photos unchanged.');
    for (final image in picked) {
      logPickedImage('gallery', image.bytes, image.filename);
    }
    setState(() {
      _pickedImages.addAll(picked);
      _isImageLoading = false;
    });
  }

  void _removePickedImage(PickedImage image) {
    setState(() => _pickedImages.remove(image));
  }

  void _setCoverImage(PickedImage image) {
    setState(() {
      _pickedImages.remove(image);
      _pickedImages.insert(0, image);
    });
  }

  void _movePickedImage(int index, int delta) {
    final newIndex = index + delta;
    if (newIndex < 0 || newIndex >= _pickedImages.length) return;
    setState(() {
      final image = _pickedImages.removeAt(index);
      _pickedImages.insert(newIndex, image);
    });
  }

  // Only real categories from the API: a name without an id would save the
  // product with no category, hiding it from that category's page.
  List<Category> _apiCategories = [];

  // The units farmers and buyers here use, local terms first. Products
  // saved earlier with another unit ("sack", "bundle") keep it: the
  // dropdown adds any unit that is not in this list.
  final List<String> _units = const [
    'kg',
    'sako',
    'tali',
    'piece',
    'crate',
    'tray',
    'dozen',
    'pack',
    'box',
    'gram',
    'liter',
    'bottle',
    'set',
    'pair',
  ];

  static const String _addCategorySentinel = '__add_new_category__';
  static const String _customUnitSentinel = '__custom_unit__';

  @override
  void initState() {
    super.initState();
    // Explicitly blank: this screen must never inherit photos from a previous
    // product, a previous camera session, the profile picture or another screen.
    _pickedImages.clear();
    _prefillFromStoreLocation();
    _loadCategories();
    // Web (PWA) only: offer back a draft this account saved on this device.
    WidgetsBinding.instance.addPostFrameCallback((_) => _offerSavedDraft());
  }

  // ── Local drafts (web only, see ListingDraftStore) ────────────────────

  /// Saves the typed text (not photos) on this device. Never submits it.
  Future<void> _saveDraft() async {
    final userId = authProvider.userId;
    if (userId == null) return;
    final saved = await ListingDraftStore.save(
      userId,
      ListingDraft(
        name: _nameController.text,
        price: _priceController.text,
        stock: _stockController.text,
        description: _descriptionController.text,
        category: _selectedCategory,
        unit: _selectedUnit,
        availableForDelivery: _availableForDelivery,
        savedAt: DateTime.now(),
      ),
    );
    if (!mounted) return;
    if (saved) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(content: Text(l10n.draftSavedOnThisDevice), backgroundColor: AppColors.primaryGreen),
      );
    } else {
      _showError(l10n.couldNotSavePleaseTryAgain);
    }
  }

  /// Asks before refilling the form; the seller then reviews and publishes
  /// it themselves, through the normal checks.
  Future<void> _offerSavedDraft() async {
    final userId = authProvider.userId;
    if (userId == null) return;
    final draft = await ListingDraftStore.load(userId);
    if (draft == null || !mounted || _hasUnsavedWork) return;
    final restore = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.restoreSavedDraftTitle),
        content: Text(l10n.restoreSavedDraftBody(formatShortDateTime(draft.savedAt))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(l10n.discardDraft),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.restoreDraft),
          ),
        ],
      ),
    );
    if (!mounted || restore == null) return;
    if (!restore) {
      await ListingDraftStore.clear(userId);
      return;
    }
    setState(() {
      _nameController.text = draft.name;
      _priceController.text = draft.price;
      _stockController.text = draft.stock;
      _descriptionController.text = draft.description;
      _availableForDelivery = draft.availableForDelivery;
      if (draft.unit != null && draft.unit!.isNotEmpty) _selectedUnit = draft.unit;
      if (draft.category != null) {
        // Kept only if it is still one of the server's categories.
        final match = _apiCategories.where((c) => c.name == draft.category).firstOrNull;
        if (match != null) {
          _selectedCategory = match.name;
          _selectedCategoryId = match.id;
        } else if (_apiCategories.isEmpty) {
          _restoredCategoryName = draft.category;
        }
      }
    });
  }

  /// A restored draft's category, applied once the categories have loaded.
  String? _restoredCategoryName;

  /// Starts the product at the seller's own saved store pin, when they have
  /// one. The town is only filled in when the saved address names one of the
  /// 4th District towns; otherwise the seller picks it.
  void _prefillFromStoreLocation() {
    final pin = authProvider.sellerLocation;
    if (pin == null) return;
    _latitude = pin.latitude;
    _longitude = pin.longitude;
    final address = authProvider.sellerAddress.trim();
    final barangay =
        authProvider.sellerProfile?['barangay']?.toString().trim() ?? '';
    if (barangay.isNotEmpty) _barangayController.text = barangay;
    final lowerAddress = address.toLowerCase();
    for (final town in LocationService.district4Municipalities) {
      if (lowerAddress.contains(town.toLowerCase())) {
        _selectedMunicipality = town;
        _cityController.text = town;
        break;
      }
    }
    if (address.isNotEmpty) _locationNameController.text = address;
  }

  bool get _hasProductLocation =>
      (_latitude != null && _longitude != null) || _selectedMunicipality != null;

  /// "Brgy. Tiwi, Barotac Nuevo, Iloilo" from whatever parts the seller set.
  String get _composedLocationName => [
        _barangayController.text.trim(),
        _selectedMunicipality ?? '',
        _provinceController.text.trim(),
      ].where((part) => part.isNotEmpty).join(', ');

  Future<void> _loadCategories() async {
    try {
      final categories = await productService.getCategories();
      if (mounted) {
        setState(() {
          _apiCategories = categories;
          if (_apiCategories.isNotEmpty) {
            final restored = _apiCategories.where((c) => c.name == _restoredCategoryName).firstOrNull;
            _selectedCategory = (restored ?? _apiCategories.first).name;
            _selectedCategoryId = (restored ?? _apiCategories.first).id;
            _restoredCategoryName = null;
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    _stockController.dispose();
    _descriptionController.dispose();
    _conditionController.dispose();
    for (final draft in _variants) {
      draft.dispose();
    }
    _sellingOptions.dispose();
    super.dispose();
  }

  final SellingOptionsController _sellingOptions = SellingOptionsController();

  List<String> get availableCategories {
    return _apiCategories.map((c) => c.name).toList();
  }

  Future<void> _publishProduct() async {
    // Only active listings count toward the plan limit; the server re-checks
    // and answers PRODUCT_LIMIT_REACHED if the app's view is stale.
    final int currentCount = ProductRepository.instance.products.where((p) => p.isActive).length;
    if (!subscriptionService.canAddProduct(currentCount)) {
      final plan = subscriptionService.effectivePlan;
      showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          title: Text(
            l10n.productLimitReached,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: AppColors.primaryGreen,
            ),
          ),
          content: Text(
            l10n.youVeReachedTheActiveProduct(subscriptionService.productLimit, plan.name),
            style: context.text.bodyMedium,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText)),
            ),
            PressScale(child: ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogCtx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SellerSubscriptionScreen(),
                  ),
                );
              },
              child: Text(l10n.viewPlans2),
            )),
          ],
        ),
      );
      return;
    }

    final name = _nameController.text.trim();
    final priceStr = _priceController.text.trim();
    final stockStr = _stockController.text.trim();
    final description = _descriptionController.text.trim();

    if (name.isEmpty) {
      _showError(l10n.productNameIsRequired);
      return;
    }

    if (_selectedCategoryId == null) {
      _showError(l10n.pleaseSelectACategory);
      return;
    }

    final price = double.tryParse(priceStr);
    if (price == null || price <= 0) {
      _showError(l10n.pleaseEnterAValidPriceGreater);
      return;
    }

    final stock = double.tryParse(stockStr) ?? 0.0;

    if (_isBagsakPresyoEnabled) {
      final bagsak = double.tryParse(_bagsakPriceController.text.trim());
      if (bagsak == null || bagsak <= 0 || bagsak >= price) {
        _showError(
            l10n.setABagsakPresyoPriceLower(formatPeso(price)));
        return;
      }
    }

    if (!_hasProductLocation) {
      _showError(
          l10n.setWhereYourProduceIsTap);
      return;
    }

    // Validate optional colour / size options before hitting the network.
    final variantPayload = _collectVariants();
    if (variantPayload == null) return;

    final sellingPayload = _sellingOptions.toPayload(standardPrice: price, onError: _showError);
    if (sellingPayload == null) return;

    setState(() {
      _isSubmitting = true;
    });

    try {
      final payload = <String, dynamic>{
        'name': name,
        'description': description,
        'condition_note': _conditionController.text.trim(),
        'price': price.toStringAsFixed(2),
        'quantity': stock.toStringAsFixed(2),
        'unit': _selectedUnit ?? 'kg',
        'is_available': true,
        'available_for_delivery': _availableForDelivery,
        ...sellingPayload,
      };

      if (_selectedCategoryId != null) {
        payload['category_id'] = _selectedCategoryId;
      }

      final harvest = _harvestDate;
      if (harvest != null) {
        payload['harvest_date'] =
            '${harvest.year.toString().padLeft(4, '0')}-${harvest.month.toString().padLeft(2, '0')}-${harvest.day.toString().padLeft(2, '0')}';
      }

      // Sent as a JSON string so it survives the multipart upload used when a
      // product image is attached; the API accepts both forms.
      if (variantPayload.isNotEmpty) {
        payload['variants'] = jsonEncode(variantPayload);
      }

      // Location fields (4th District of Iloilo)
      // The town is sent only when the seller chose it; with GPS alone the
      // server derives it from the coordinates.
      payload['district'] = '4th District';
      final town = _selectedMunicipality;
      if (town != null) {
        payload['municipality'] = town;
        payload['city'] = town;
      }
      if (_latitude != null) payload['latitude'] = _latitude!.toStringAsFixed(6);
      if (_longitude != null) payload['longitude'] = _longitude!.toStringAsFixed(6);
      if (_barangayController.text.trim().isNotEmpty) {
        payload['barangay'] = _barangayController.text.trim();
      }
      if (_provinceController.text.trim().isNotEmpty) {
        payload['province'] = _provinceController.text.trim();
      }
      final locationName = _locationNameController.text.trim().isNotEmpty
          ? _locationNameController.text.trim()
          : _composedLocationName;
      if (locationName.isNotEmpty) {
        payload['location_name'] = locationName;
      }

      // A FRESH scan of this exact cover photo. The backend re-checks the
      // token against the uploaded bytes before applying any verification.
      final scanToken = _scanMatchesCover ? _scanResult?.scanToken : null;
      if (scanToken != null) {
        payload['freshness_scan_token'] = scanToken;
      }

      // No image parts are attached when nothing was picked, so the product
      // is saved with no photos rather than a stand-in.
      final createdProduct = await productService.createProduct(
        payload,
        images: _pickedImages,
      );

      // Published: a saved draft of it is no longer needed.
      final draftOwner = authProvider.userId;
      if (draftOwner != null) unawaited(ListingDraftStore.clear(draftOwner));

      // If Bagsak Presyo was enabled, activate it immediately after creation.
      // The product is published either way; a failed activation is
      // reported instead of hidden behind "published successfully".
      var bagsakFailed = false;
      if (_isBagsakPresyoEnabled) {
        final bagsakPrice = double.tryParse(_bagsakPriceController.text.trim());
        final productPrice = double.tryParse(_priceController.text.trim()) ?? 0.0;
        if (bagsakPrice != null && bagsakPrice > 0 && bagsakPrice < productPrice) {
          try {
            await productService.activateBagsakPresyo(
              createdProduct.id,
              bagsakPrice: bagsakPrice,
              originalPrice: productPrice,
              bagsakQuantity: double.tryParse(_bagsakQuantityController.text.trim()),
              bagsakReason: _bagsakReasonController.text.trim().isNotEmpty
                  ? _bagsakReasonController.text.trim()
                  : '',
              bagsakExpiresAt: _bagsakExpiresAt,
            );
          } catch (e) {
            bagsakFailed = true;
          }
        }
      }

      // Refresh product repository to ensure newly added product is immediately visible
      await ProductRepository.instance.fetchProducts();
      // The server now lists exactly one product for this seller: this was
      // their first listing, a moment worth marking once.
      final isFirstListing = ProductRepository.instance.error == null &&
          ProductRepository.instance.count == 1;

      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
        if (isFirstListing && !bagsakFailed) {
          await _showFirstListingDialog(createdProduct.name);
          if (!mounted) return;
          _published = true;
          Navigator.pop(context, createdProduct);
          return;
        }
        ScaffoldMessenger.of(context).showAppSnackBar(
          bagsakFailed
              ? SnackBar(
                  content: Text(
                      l10n.isPublishedButBagsakPresyoCould(createdProduct.name)),
                  backgroundColor: AppColors.warning,
                )
              : SnackBar(
                  content: Text(
                    createdProduct.hasActiveFreshVerification
                        ? l10n.isPublishedAndFreshVerifiedFor(createdProduct.name)
                        : createdProduct.hasFreshnessBadge
                            ? l10n.isPublishedAs(createdProduct.name, createdProduct.freshnessPercentage, createdProduct.freshnessLabel)
                            : l10n.isPublished(createdProduct.name),
                  ),
                  backgroundColor: AppColors.primaryGreen,
                ),
        );
        _published = true;
        Navigator.pop(context, createdProduct);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
        if (SellerAgreementGate.isRequiredError(e)) {
          await SellerAgreementGate.prompt(context);
        } else if (SubscriptionErrors.isSubscriptionError(e)) {
          await showSubscriptionErrorDialog(context, e, title: l10n.cannotPublishProduct);
        } else if (ListingDraftStore.enabled && connectivityService.isOffline) {
          // Nothing was sent. Point the seller at the draft instead.
          _showError(l10n.offlinePublishHint);
        } else {
          _showError(SubscriptionErrors.describe(e));
        }
      }
    }
  }

  /// Shown once, after a seller's very first product is published.
  Future<void> _showFirstListingDialog(String productName) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.agriculture_rounded, size: 40, color: AppColors.primaryGreen),
        title: Text(l10n.yourFirstHarvestIsListed),
        content: Text(
          l10n.buyersInYourDistrictCanNow(productName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.done),
          ),
        ],
      ),
    );
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.error),
    );
  }

  /// Anything the seller typed or picked that would be lost on leaving.
  bool get _hasUnsavedWork =>
      !_published &&
      (_nameController.text.trim().isNotEmpty ||
          _priceController.text.trim().isNotEmpty ||
          _stockController.text.trim().isNotEmpty ||
          _descriptionController.text.trim().isNotEmpty ||
          _pickedImages.isNotEmpty);

  /// Back from this screen: blocked while publishing, and asks before
  /// throwing away a half-filled product.
  Future<void> _handleBack() async {
    if (_isSubmitting) return;
    if (!_hasUnsavedWork) {
      Navigator.pop(context);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.discardThisProduct),
        content: Text(l10n.theDetailsAndPhotosYouAdded),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.keepEditing),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(l10n.discard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _buildAppBar(context),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Numbered parts, basics first; the extras come last and can
              // be skipped (owner 2026-12-10: easy to follow).
              _StepTitle(l10n.addStepPhotos),
              _buildUploadBox(),
              // Always visible, whatever the photo or subscription state.
              if (FeatureFlags.aiFreshness) ...[
                const SizedBox(height: AppSpace.md),
                _buildFreshnessScanSection(),
              ],
              const SizedBox(height: AppSpace.xl),

              _StepTitle(l10n.addStepDetails),
              _buildLabel(l10n.productName),
              _buildTextField(
                controller: _nameController,
                hint: l10n.eGNativeTomatoes,
              ),
              const SizedBox(height: AppSpace.lg),

              _buildLabel(l10n.category),
              _buildDropdown(
                hint: l10n.selectCategory,
                value: _selectedCategory,
                items: [...availableCategories, _addCategorySentinel],
                specialLabels: {
                  _addCategorySentinel: l10n.addNewCategory,
                },
                onChanged: (value) {
                  if (value == _addCategorySentinel) {
                    _showAddCategoryDialog();
                    return;
                  }
                  setState(() {
                    _selectedCategory = value;
                    final match = _apiCategories.where((c) => c.name == value).firstOrNull;
                    _selectedCategoryId = match?.id;
                  });
                },
              ),
              const SizedBox(height: AppSpace.lg),

              _buildLabel(l10n.pricePerUnit),
              _buildTextField(
                controller: _priceController,
                hint: '80',
                prefixText: '₱ ',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: AppSpace.lg),

              _buildLabel(l10n.unit),
              _buildDropdown(
                hint: l10n.eGKgSakoTali,
                value: _selectedUnit,
                items: [
                  ..._units,
                  if (_selectedUnit != null && !_units.contains(_selectedUnit)) _selectedUnit!,
                  _customUnitSentinel,
                ],
                specialLabels: {
                  _customUnitSentinel: l10n.customUnit,
                },
                onChanged: (value) {
                  if (value == _customUnitSentinel) {
                    _showCustomUnitDialog();
                    return;
                  }
                  setState(() => _selectedUnit = value);
                },
              ),
              const SizedBox(height: AppSpace.lg),

              _buildLabel(l10n.stockQuantity),
              _buildTextField(
                controller: _stockController,
                hint: 'e.g. 100',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: AppSpace.lg),

              _buildLabel(l10n.description),
              _buildTextField(
                controller: _descriptionController,
                hint:
                    l10n.provideAShortDescriptionOfThe,
                maxLines: 4,
              ),
              const SizedBox(height: AppSpace.lg),

              _buildLabel(l10n.productConditionLabel),
              _buildTextField(
                controller: _conditionController,
                hint: l10n.productConditionHint,
                maxLines: 2,
              ),
              const SizedBox(height: AppSpace.lg),

              _buildLabel(l10n.harvestDate),
              _buildDatePickerField(context),
              const SizedBox(height: AppSpace.xl),

              _StepTitle(l10n.addStepWhere),
              // Product Location Section (Requirement 2)
              _buildProductLocationSection(),
              const SizedBox(height: AppSpace.sm),

              _buildDeliverySwitch(),
              const SizedBox(height: AppSpace.xl),

              _StepTitle(l10n.addStepExtras),
              ProductSellingOptions(controller: _sellingOptions, unit: _selectedUnit ?? 'kg'),
              const SizedBox(height: AppSpace.lg),

              _buildVariantsSection(),
              const SizedBox(height: AppSpace.lg),

              _buildBagsakPresyoSection(),
              const SizedBox(height: AppSpace.xl),

              _buildPublishButton(),
              const SizedBox(height: AppSpace.md),
            ],
          ),
        ),
      ),
    ),
  ),
);
}

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    return AppBar(
      backgroundColor: AppColors.surface,
      elevation: 0,
      centerTitle: false,
      leading: AppBackButton(onPressed: _handleBack),
      title: Text(
        l10n.addProduct,
        style: TextStyle(
          color: AppColors.primaryGreen,
          fontWeight: FontWeight.bold,
          fontSize: AppTextSize.bodyLarge,
        ),
      ),
      actions: [
        // Web (PWA) only: keep the typed details on this device.
        if (ListingDraftStore.enabled)
          IconButton(
            key: const Key('saveListingDraft'),
            icon: Icon(Icons.save_outlined, color: AppColors.primaryGreen),
            tooltip: l10n.saveDraft,
            onPressed: _isSubmitting ? null : _saveDraft,
          ),
      ],
      shape: Border(
        bottom: BorderSide(color: AppColors.border, width: 1),
      ),
    );
  }

  Widget _buildUploadBox() {
    if (_pickedImages.isEmpty && !_isImageLoading) {
      // Fills the full width of the form so the whole area is one big target.
      return SizedBox(
        width: double.infinity,
        child: InkWell(
          key: const Key('emptyPhotoUploadBox'),
          onTap: _showImageSourceSheet,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: DottedBorderBox(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 180),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.xl, horizontal: AppSpace.lg),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: AppColors.elevatedSurface,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.camera_alt_outlined,
                        color: AppColors.primaryGreen,
                        size: 28,
                      ),
                    ),
                    const SizedBox(height: AppSpace.md),
                    Text(
                      l10n.uploadProductPhotos,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: AppTextSize.body,
                        color: AppColors.primaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final bool atLimit = _pickedImages.length >= _maxImages;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_pickedImages.isNotEmpty)
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.primaryGreen, width: 1.5),
            ),
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Image.memory(
                    _pickedImages.first.bytes,
                    width: double.infinity,
                    height: 180,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) {
                      return Container(
                        width: double.infinity,
                        height: 180,
                        color: AppColors.inputBackground,
                        child: Center(
                          child: Icon(Icons.broken_image_outlined, color: AppColors.secondaryText, size: 32),
                        ),
                      );
                    },
                  ),
                ),
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                    decoration: BoxDecoration(color: AppColors.primaryGreen, borderRadius: BorderRadius.circular(AppRadius.sm)),
                    child: Text(
                      l10n.coverPhoto,
                      style: TextStyle(color: AppColors.onPrimary, fontSize: AppTextSize.small, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Row(
                    children: [
                      Semantics(
                        button: true,
                        label: l10n.addAnotherPhoto,
                        child: GestureDetector(
                        onTap: atLimit ? null : _showImageSourceSheet,
                        child: Container(
                          padding: const EdgeInsets.all(AppSpace.md),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            shape: BoxShape.circle,
                            boxShadow: [BoxShadow(color: AppColors.shadow.withValues(alpha: 0.26), blurRadius: 4)],
                          ),
                          child: Icon(Icons.add_a_photo_outlined, size: 24, color: atLimit ? AppColors.secondaryText : AppColors.primaryGreen),
                        ),
                      )),
                      const SizedBox(width: AppSpace.md),
                      Semantics(
                        button: true,
                        label: l10n.removeCoverPhoto,
                        child: GestureDetector(
                        onTap: () => _removePickedImage(_pickedImages.first),
                        child: Container(
                          padding: const EdgeInsets.all(AppSpace.md),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            shape: BoxShape.circle,
                            boxShadow: [BoxShadow(color: AppColors.shadow.withValues(alpha: 0.26), blurRadius: 4)],
                          ),
                          child: Icon(Icons.close, size: 24, color: AppColors.error),
                        ),
                      )),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: AppSpace.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              l10n.images(_pickedImages.length, _maxImages),
              style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w600, color: AppColors.primaryText),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          height: 76,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (int i = 0; i < _pickedImages.length; i++) _pickedImageThumb(i),
              _addThumbTile(atLimit),
            ],
          ),
        ),
        if (atLimit && subscriptionService.currentPlan.id == 'free') ...[
          const SizedBox(height: AppSpace.md),
          _imageUpgradeBanner(),
        ],
      ],
    );
  }

  /// One photo in the strip. The thumbnail is too small for separate 48dp
  /// buttons, so tapping it opens a sheet with full-size actions (make
  /// cover, move, remove) that a thumb on a cracked screen can hit.
  Widget _pickedImageThumb(int index) {
    final image = _pickedImages[index];
    final bool isCover = index == 0;

    return Container(
      key: ValueKey('picked-${image.filename}-${image.bytes.length}-$index'),
      width: 68,
      margin: const EdgeInsets.only(right: AppSpace.sm),
      child: Semantics(
        button: true,
        label: isCover
            ? l10n.photoCoverPhotoTapForOptions(index + 1)
            : l10n.photoTapForOptions(index + 1),
        excludeSemantics: true,
        child: InkWell(
          onTap: () => _showPhotoActions(index),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: Image.memory(image.bytes, width: 68, height: 68, fit: BoxFit.cover),
              ),
              // A label, not a button: marks which photo buyers see first.
              if (isCover)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: AppSpace.xxs),
                    decoration: BoxDecoration(
                      color: AppColors.primaryGreen,
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(AppRadius.sm),
                      ),
                    ),
                    child: Text(
                      l10n.cover,
                      textAlign: TextAlign.center,
                      style: context.text.labelSmall!.copyWith(color: AppColors.onPrimary),
                    ),
                  ),
                ),
              Positioned(
                top: AppSpace.xs,
                right: AppSpace.xs,
                child: Container(
                  padding: const EdgeInsets.all(AppSpace.xxs),
                  decoration: BoxDecoration(
                    color: AppColors.shadow.withValues(alpha: 0.54),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.more_horiz, color: AppColors.onPrimary, size: 16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showPhotoActions(int index) async {
    if (index >= _pickedImages.length) return;
    final image = _pickedImages[index];
    final last = _pickedImages.length - 1;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (index != 0)
              ListTile(
                leading: const Icon(Icons.star_outline_rounded),
                title: Text(l10n.makeThisTheCoverPhoto),
                onTap: () {
                  Navigator.pop(ctx);
                  _setCoverImage(image);
                },
              ),
            if (index > 0)
              ListTile(
                leading: const Icon(Icons.chevron_left_rounded),
                title: Text(l10n.moveLeft),
                onTap: () {
                  Navigator.pop(ctx);
                  _movePickedImage(index, -1);
                },
              ),
            if (index < last)
              ListTile(
                leading: const Icon(Icons.chevron_right_rounded),
                title: Text(l10n.moveRight),
                onTap: () {
                  Navigator.pop(ctx);
                  _movePickedImage(index, 1);
                },
              ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: AppColors.error),
              title: Text(l10n.removePhoto, style: TextStyle(color: AppColors.error)),
              onTap: () {
                Navigator.pop(ctx);
                _removePickedImage(image);
              },
            ),
            const SizedBox(height: AppSpace.sm),
          ],
        ),
      ),
    );
  }

  Widget _addThumbTile(bool atLimit) {
    return GestureDetector(
      onTap: (atLimit || _isImageLoading) ? null : _showImageSourceSheet,
      child: Container(
        width: 68,
        height: 68,
        decoration: BoxDecoration(
          color: AppColors.inputBackground,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: AppColors.border),
        ),
        child: _isImageLoading
            ? Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen),
                ),
              )
            : Icon(Icons.add_a_photo_outlined, color: atLimit ? AppColors.secondaryText : AppColors.primaryGreen, size: 20),
      ),
    );
  }

  // ── AI Freshness Scan ──────────────────────────────────────────────────────

  Future<void> _scanFreshness() async {
    scanLog('Scan button tapped (photos: ${_pickedImages.length}, scanning: $_isScanningFreshness)');
    if (_isScanningFreshness || _isSubmitting) return;

    // Idle: the seller picks the photo first. Cancelling the camera/gallery
    // leaves everything as it was; nothing is scanned or invented.
    if (_pickedImages.isEmpty) {
      await _showImageSourceSheet();
      return;
    }

    final cover = _pickedImages.first;
    // Never send an empty file: that would only waste a round trip.
    if (cover.bytes.isEmpty) {
      setState(() => _scanIssue = FreshnessScanIssue(
            title: l10n.invalidImage,
            message: l10n.thatPhotoCouldNotBeRead,
            suggestNewPhoto: true,
          ));
      return;
    }

    setState(() {
      _isScanningFreshness = true;
      _scanningImage = cover;
      _pendingScanResult = null;
      _scanIssue = null;
    });

    // The local plan can be stale (e.g. approved by an admin a minute ago),
    // so re-read it before turning the seller away. The backend still decides
    // and counts the scan.
    if (!_canScan) {
      await subscriptionService.syncWithBackend();
      if (!mounted) return;
      if (!_canScan) {
        scanLog('Scan not started: plan has no AI freshness scans left.');
        _stopScanning();
        _showPremiumRequired();
        return;
      }
    }

    try {
      final result = await productService.scanFreshness(cover);
      if (!mounted) return;
      // Play "Assessment complete", then show the result (_onScanCompleteShown).
      setState(() => _pendingScanResult = result);
      // Show the server's new remaining count.
      subscriptionService.syncWithBackend();
    } on ApiException catch (e) {
      if (!mounted) return;
      _stopScanning();
      final data = e.data;
      if (e.statusCode == 403 && data is Map && data['error_code'] != null) {
        subscriptionService.syncWithBackend();
        await showSubscriptionErrorDialog(context, e, title: l10n.aiFreshnessScan);
        return;
      }
      setState(() {
        // No result for this photo: never leave an older result on screen.
        _scanResult = null;
        _scannedImage = null;
        _scanIssue = FreshnessScanIssue.fromError(e);
      });
    } catch (e) {
      if (!mounted) return;
      scanLog('Scan failed unexpectedly: ${e.runtimeType}');
      _stopScanning();
      setState(() => _scanIssue = FreshnessScanIssue.fromError(e));
    }
  }

  void _stopScanning() {
    setState(() {
      _isScanningFreshness = false;
      _scanningImage = null;
      _pendingScanResult = null;
    });
  }

  /// "Assessment complete" has played: swap the animation for the result.
  void _onScanCompleteShown() {
    final result = _pendingScanResult;
    if (!mounted || result == null) return;
    setState(() {
      _scanResult = result;
      _scannedImage = _scanningImage;
      _isScanningFreshness = false;
      _scanningImage = null;
      _pendingScanResult = null;
    });
  }

  /// After "Product undetected" or an unusable photo: the new photo replaces
  /// the rejected cover photo, so the next scan checks it. Cancelling leaves
  /// the photos exactly as they were.
  Future<void> _replaceCoverPhoto() async {
    if (_pickedImages.isEmpty || _isImageLoading) return;
    final rejected = _pickedImages.first;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.camera_alt_outlined, color: AppColors.primaryGreen),
              title: Text(l10n.takePhotoWithCamera, style: TextStyle(fontWeight: FontWeight.w600, fontSize: AppTextSize.body)),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
              title: Text(l10n.chooseFromPhotoGallery,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: AppTextSize.body)),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    setState(() => _isImageLoading = true);
    final picked = await AppImagePicker.pick(source: source, onError: _showError);
    if (!mounted) return;
    if (picked == null) {
      scanLog('Replacement photo cancelled; the current photo is kept.');
    } else {
      logPickedImage(source.name, picked.bytes, picked.filename);
    }
    setState(() {
      _isImageLoading = false;
      if (picked == null) return;
      final index = _pickedImages.indexOf(rejected);
      if (index >= 0) {
        _pickedImages[index] = picked;
        if (index != 0) {
          _pickedImages.removeAt(index);
          _pickedImages.insert(0, picked);
        }
      } else {
        _pickedImages.insert(0, picked);
      }
      _scanIssue = null;
    });
  }

  /// AI freshness is included (Free 5/month, Trial 30, Pro 30/month,
  /// Premium 150 per 3 months) and scans remain.
  bool get _canScan =>
      subscriptionService.hasFeature(PlanFeature.aiFreshness) && subscriptionService.aiScansAvailable > 0;

  void _showPremiumRequired() {
    final pending = subscriptionService.isPending || subscriptionService.pendingPlan != null;
    final outOfScans = subscriptionService.hasFeature(PlanFeature.aiFreshness);
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
        title: Text(
          outOfScans ? l10n.noScansRemaining : l10n.aiFreshnessScan,
          style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
        ),
        content: Text(
          outOfScans
              ? subscriptionService.aiScansExhaustedMessage
              : pending
                  ? l10n.yourSubscriptionIsAwaitingAdminApproval3
                  : l10n.aiFreshnessScansAreIncludedIn(SubscriptionPlan.pro.aiScans, SubscriptionPlan.pro.aiScanPeriodText),
          style: context.text.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text(l10n.close, style: TextStyle(color: AppColors.secondaryText)),
          ),
          if (!pending)
            PressScale(child: ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogCtx);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const SellerSubscriptionScreen()),
                );
              },
              child: Text(l10n.viewPlans2),
            )),
        ],
      ),
    );
  }

  Widget _buildFreshnessScanSection() {
    final result = _scanResult;
    final bool hasAiFreshness = subscriptionService.hasFeature(PlanFeature.aiFreshness);
    final int remaining = subscriptionService.aiScansAvailable;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, color: AppColors.primaryGreen, size: 18),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  l10n.aiFreshnessScan,
                  style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText),
                ),
              ),
              if (!hasAiFreshness)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline, size: 12, color: AppColors.primaryGreen),
                      SizedBox(width: AppSpace.xs),
                      Text('Pro', style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700, color: AppColors.primaryGreen)),
                    ],
                  ),
                ),
            ],
          ),
          if (hasAiFreshness) ...[
            const SizedBox(height: AppSpace.xxs),
            Text(
              subscriptionService.aiScanUsageLabel,
              key: const Key('aiScansRemaining'),
              style: TextStyle(
                fontSize: AppTextSize.small,
                fontWeight: FontWeight.w700,
                color: remaining > 0 ? AppColors.primaryGreen : AppColors.error,
              ),
            ),
          ],
          const SizedBox(height: AppSpace.xs),
          Text(
            _pickedImages.isEmpty
                ? l10n.takeOrChooseAPhotoOf
                : l10n.checksTheVisibleFreshnessOfYour,
            style: context.text.bodySmall,
          ),
          if (_isScanningFreshness && _scanningImage != null) ...[
            const SizedBox(height: AppSpace.md),
            Entrance(child: FreshnessScanAnimation(
              imageBytes: _scanningImage!.bytes,
              complete: _pendingScanResult != null,
              onCompleteShown: _onScanCompleteShown,
            )),
          ] else if (_pickedImages.isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            _selectedPhotoPreview(_pickedImages.first),
          ],
          const SizedBox(height: AppSpace.md),
          SizedBox(
            width: double.infinity,
            child: PressScale(child: ElevatedButton(
              key: const Key('scanFreshnessButton'),
              onPressed: (_isScanningFreshness || _isSubmitting) ? null : _scanFreshness,
              style: ElevatedButton.styleFrom(
                disabledBackgroundColor: AppColors.primaryGreen.withAlpha(150),
                disabledForegroundColor: AppColors.onPrimary,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _isScanningFreshness
                          ? Icons.hourglass_top_rounded
                          : (_pickedImages.isEmpty ? Icons.document_scanner_outlined : Icons.center_focus_strong),
                      size: 18,
                    ),
                    const SizedBox(width: AppSpace.sm),
                    Text(
                      _isScanningFreshness
                          ? l10n.scanning
                          : (_pickedImages.isEmpty ? kScanFreshnessLabel : kStartFreshnessScanLabel),
                      style: const TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            )),
          ),
          // The result area, held open while the AI works. Replaced by the
          // real result, the "Product undetected" notice or the error view.
          if (_isScanningFreshness) ...[
            const SizedBox(height: AppSpace.md),
            const SkeletonFreshnessResult(),
          ],
          if (_scanIssue != null && !_isScanningFreshness) ...[
            const SizedBox(height: AppSpace.md),
            Entrance(key: ValueKey(_scanIssue), child: FreshnessIssueView(
              issue: _scanIssue!,
              onNewPhoto: _isSubmitting ? null : _replaceCoverPhoto,
              onRetry: _isSubmitting ? null : _scanFreshness,
            )),
          ],
          if (result != null && !_isScanningFreshness) ...[
            const SizedBox(height: AppSpace.md),
            FreshnessScanResultView(result: result, matchesCoverPhoto: _scanMatchesCover),
          ],
          const SizedBox(height: AppSpace.sm),
          AiDisclaimer(
            showsPercentage: result != null && !_isScanningFreshness && result.freshnessPercentage != null,
            detail: kFreshnessDisclaimer,
          ),
        ],
      ),
    );
  }

  /// "Image selected" state: the cover photo that the scan will check.
  Widget _selectedPhotoPreview(PickedImage image) {
    return Row(
      key: const Key('freshnessSelectedPhoto'),
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Image.memory(
            image.bytes,
            width: 56,
            height: 56,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => Container(
              width: 56,
              height: 56,
              color: AppColors.elevatedSurface,
              child: Icon(Icons.broken_image_outlined, color: AppColors.secondaryText),
            ),
          ),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.coverPhotoSelected,
                style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700, color: AppColors.primaryText),
              ),
              const SizedBox(height: AppSpace.xxs),
              Text(
                _scanMatchesCover ? l10n.alreadyScannedYouCanScanIt : l10n.readyToScan,
                style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _imageUpgradeBanner() {
    if (!FeatureFlags.subscriptions) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
      decoration: BoxDecoration(color: AppColors.elevatedSurface, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: AppColors.primaryGreen, size: 18),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              l10n.freeSellersCanAddUpTo,
              style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const SellerSubscriptionScreen()),
              );
            },
            child: Text(l10n.upgrade, style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700, fontSize: AppTextSize.small)),
          ),
        ],
      ),
    );
  }

  Widget _buildLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.sm),
      child: Text(
        text,
        style: TextStyle(
          fontSize: AppTextSize.small,
          fontWeight: FontWeight.w600,
          color: AppColors.primaryText,
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    String? prefixText,
    int maxLines = 1,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      style: context.text.bodyMedium,
      decoration: InputDecoration(
        hintText: hint,
        prefixText: prefixText,
        hintStyle: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
        filled: true,
        fillColor: AppColors.inputBackground,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpace.lg,
          vertical: AppSpace.lg,
        ),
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
          borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.4),
        ),
      ),
    );
  }

  Widget _buildDropdown({
    required String hint,
    required String? value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    Map<String, String>? specialLabels,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: items.contains(value) ? value : null,
          isExpanded: true,
          hint: Text(
            hint,
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
          ),
          icon: Icon(Icons.keyboard_arrow_down, color: AppColors.secondaryText),
          style: context.text.bodyMedium,
          items: items.map((item) {
            final specialLabel = specialLabels?[item];
            return DropdownMenuItem(
              value: item,
              child: Text(
                specialLabel ?? item,
                style: specialLabel != null
                    ? TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700)
                    : null,
              ),
            );
          }).toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  /// Lets the seller create a new category on the fly while adding a product.
  /// Saves it through the Django API and, on success, selects it immediately.
  Future<void> _showAddCategoryDialog() async {
    final TextEditingController controller = TextEditingController();
    String? errorText;
    bool isSaving = false;

    await showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: AppColors.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
              title: Text(
                l10n.addNewCategory2,
                style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.enterANameForYourNew,
                    style: context.text.bodySmall,
                  ),
                  const SizedBox(height: AppSpace.md),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    enabled: !isSaving,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      hintText: l10n.eGHandmadeAccessories,
                      errorText: errorText,
                      hintStyle: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                      filled: true,
                      fillColor: AppColors.inputBackground,
                      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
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
                        borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.4),
                      ),
                    ),
                    onSubmitted: (_) {},
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
                  child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText)),
                ),
                PressScale(child: ElevatedButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final name = controller.text.trim();
                          if (name.isEmpty) {
                            setDialogState(() => errorText = l10n.categoryNameIsRequired);
                            return;
                          }
                          final alreadyExists = _apiCategories
                              .any((c) => c.name.toLowerCase() == name.toLowerCase());
                          if (alreadyExists) {
                            setDialogState(() => errorText = l10n.thisCategoryAlreadyExists);
                            return;
                          }

                          setDialogState(() {
                            isSaving = true;
                            errorText = null;
                          });

                          try {
                            final created = await productService.createCategory(name);
                            if (!mounted) return;
                            setState(() {
                              _apiCategories = [..._apiCategories, created];
                              _selectedCategory = created.name;
                              _selectedCategoryId = created.id;
                            });
                            if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                          } catch (e) {
                            setDialogState(() {
                              isSaving = false;
                              errorText = friendlyError(
                                  e, l10n.couldNotAddThisCategoryPlease);
                            });
                          }
                        },
                  child: isSaving
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                        )
                      : Text(l10n.addCategory),
                )),
              ],
            );
          },
        );
      },
    );
  }

  /// Lets the seller type a unit of measure that isn't in the common list
  /// (e.g. "crate", "tali"). Stored directly on the product, same as the
  /// preset units.
  Future<void> _showCustomUnitDialog() async {
    final TextEditingController controller = TextEditingController(
      text: (_selectedUnit != null && !_units.contains(_selectedUnit)) ? _selectedUnit : '',
    );
    String? errorText;

    await showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: AppColors.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
              title: Text(
                l10n.customUnit2,
                style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.enterTheUnitOfMeasureFor,
                    style: context.text.bodySmall,
                  ),
                  const SizedBox(height: AppSpace.md),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: l10n.eGCrate,
                      errorText: errorText,
                      hintStyle: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                      filled: true,
                      fillColor: AppColors.inputBackground,
                      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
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
                        borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.4),
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText)),
                ),
                PressScale(child: ElevatedButton(
                  onPressed: () {
                    final unit = controller.text.trim();
                    if (unit.isEmpty) {
                      setDialogState(() => errorText = l10n.unitIsRequired);
                      return;
                    }
                    setState(() => _selectedUnit = unit);
                    Navigator.pop(dialogCtx);
                  },
                  child: Text(l10n.useUnit),
                )),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDatePickerField(BuildContext context) {
    return InkWell(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: _harvestDate ?? DateTime.now(),
          firstDate: DateTime(2020),
          lastDate: DateTime(2100),
        );
        if (picked != null) {
          setState(() {
            _harvestDate = picked;
          });
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
        decoration: BoxDecoration(
          color: AppColors.inputBackground,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                _harvestDate == null
                    ? l10n.chooseTheHarvestDate
                    : '${_monthName(_harvestDate!.month)} ${_harvestDate!.day}, ${_harvestDate!.year}',
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  color: _harvestDate == null ? AppColors.secondaryText : AppColors.primaryText,
                ),
              ),
            ),
            Icon(Icons.keyboard_arrow_down, color: AppColors.secondaryText),
          ],
        ),
      ),
    );
  }

  String _monthName(int month) {
    final months = [
      l10n.january,
      l10n.february,
      l10n.march,
      l10n.april,
      l10n.monthMay,
      l10n.june,
      l10n.july,
      l10n.august,
      l10n.september,
      l10n.october,
      l10n.november,
      l10n.december,
    ];
    return months[month - 1];
  }

  Widget _buildDeliverySwitch() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.availableForDelivery,
                style: TextStyle(
                  fontSize: AppTextSize.small,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primaryText,
                ),
              ),
              SizedBox(height: AppSpace.xs),
              Text(
                l10n.turnOnIfYouCanDeliver,
                style: context.text.bodySmall,
              ),
            ],
          ),
        ),
        Switch(
          value: _availableForDelivery,
          activeThumbColor: AppColors.surface,
          activeTrackColor: AppColors.primaryGreen,
          onChanged: (value) {
            setState(() => _availableForDelivery = value);
          },
        ),
      ],
    );
  }

  Widget _buildProductLocationSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(l10n.productLocationWhereProduceIsAvailable),
        const SizedBox(height: AppSpace.xs),
        Text(
          l10n.usedToNotifyClosestBuyersFirst,
          style: context.text.bodySmall,
        ),
        const SizedBox(height: AppSpace.md),

        // Two primary buttons: [ Use Current Location ] and [ Select Location Manually ]
        Row(
          children: [
            Expanded(
              child: PressScale(child: OutlinedButton.icon(
                onPressed: _useCurrentLocation,
                icon: Icon(
                  _isUsingCurrentLocation ? Icons.my_location : Icons.location_searching,
                  size: 16,
                  color: _isUsingCurrentLocation ? AppColors.primaryGreen : AppColors.primaryText,
                ),
                label: Text(
                  _isUsingCurrentLocation ? l10n.usingGpsLocation : l10n.useCurrentLocation,
                  style: TextStyle(
                    fontSize: AppTextSize.small,
                    fontWeight: FontWeight.w600,
                    color: _isUsingCurrentLocation ? AppColors.primaryGreen : AppColors.primaryText,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: _isUsingCurrentLocation ? AppColors.elevatedSurface : AppColors.surface,
                  side: BorderSide(
                    color: _isUsingCurrentLocation ? AppColors.primaryGreen : AppColors.border,
                    width: _isUsingCurrentLocation ? 1.5 : 1,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.md, horizontal: AppSpace.sm),
                ),
              )),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: PressScale(child: OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    _isManualLocationExpanded = !_isManualLocationExpanded;
                    if (_isManualLocationExpanded) _isUsingCurrentLocation = false;
                  });
                },
                icon: Icon(
                  _isManualLocationExpanded ? Icons.edit_location : Icons.edit_location_alt_outlined,
                  size: 16,
                  color: _isManualLocationExpanded ? AppColors.primaryGreen : AppColors.primaryText,
                ),
                label: Text(
                  _isManualLocationExpanded ? l10n.hideLocationForm : l10n.selectManually,
                  style: TextStyle(
                    fontSize: AppTextSize.small,
                    fontWeight: FontWeight.w600,
                    color: _isManualLocationExpanded ? AppColors.primaryGreen : AppColors.primaryText,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: _isManualLocationExpanded ? AppColors.elevatedSurface : AppColors.surface,
                  side: BorderSide(
                    color: _isManualLocationExpanded ? AppColors.primaryGreen : AppColors.border,
                    width: _isManualLocationExpanded ? 1.5 : 1,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.md, horizontal: AppSpace.sm),
                ),
              )),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.md),

        // Display current active location preview
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
          decoration: BoxDecoration(
            color: AppColors.elevatedSurface,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Icon(Icons.place_outlined, color: AppColors.primaryGreen, size: 18),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      !_hasProductLocation
                          ? l10n.noLocationSetYetUseYour
                          : _locationNameController.text.trim().isNotEmpty
                              ? _locationNameController.text.trim()
                              : (_composedLocationName.isNotEmpty
                                  ? _composedLocationName
                                  : l10n.yourPhoneSCurrentLocation),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: AppTextSize.small,
                        color: _hasProductLocation
                            ? AppColors.primaryGreen
                            : AppColors.secondaryText,
                      ),
                    ),
                    if (_latitude != null && _longitude != null)
                      Text(
                        // Farmers need to know a pin is set, not its numbers.
                        l10n.pinnedOnTheMap,
                        style: context.text.bodySmall,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Manual Location Form
        if (_isManualLocationExpanded) ...[
          const SizedBox(height: AppSpace.md),
          _buildLabel(l10n.locationNameFarmSpot),
          _buildTextField(
            controller: _locationNameController,
            hint: l10n.eGTheNameOfYour,
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildLabel(l10n.barangay),
                    _buildTextField(
                      controller: _barangayController,
                      hint: l10n.yourBarangay,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildLabel(l10n.municipality4thDistrict),
                    Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                      decoration: BoxDecoration(
                        color: AppColors.inputBackground,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _selectedMunicipality,
                          hint: Text(
                            l10n.chooseTown,
                            style: context.text.bodySmall,
                          ),
                          isExpanded: true,
                          icon: Icon(Icons.keyboard_arrow_down, color: AppColors.secondaryText, size: 20),
                          style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText),
                          items: LocationService.district4Municipalities.map((muni) {
                            return DropdownMenuItem<String>(
                              value: muni,
                              child: Text(muni, style: const TextStyle(fontSize: AppTextSize.small)),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedMunicipality = val;
                                _cityController.text = val;
                                // A GPS fix is more exact than the town centre;
                                // keep it when the seller only names the town.
                                final center = LocationService.district4Centers[val];
                                if (center != null && !_isUsingCurrentLocation) {
                                  _latitude = center['latitude'];
                                  _longitude = center['longitude'];
                                }
                              });
                            }
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          _buildLabel(l10n.province),
          _buildTextField(
            controller: _provinceController,
            hint: 'Iloilo',
          ),
          const SizedBox(height: AppSpace.md),
          // Presets row
          Text(l10n.n4thDistrictProduceHubPresets, style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.bold, color: AppColors.secondaryText)),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: LocationService.presetLocations.map((preset) {
              return ActionChip(
                label: Text(preset['name'].toString().split(',')[0], style: const TextStyle(fontSize: AppTextSize.small)),
                backgroundColor: AppColors.surface,
                side: BorderSide(color: AppColors.border),
                onPressed: () {
                  setState(() {
                    _locationNameController.text = preset['name'];
                    _barangayController.text = preset['barangay'];
                    _selectedMunicipality = preset['municipality'] ?? preset['city'];
                    _cityController.text = _selectedMunicipality ?? '';
                    _provinceController.text = preset['province'];
                    _latitude = preset['latitude'];
                    _longitude = preset['longitude'];
                    _isUsingCurrentLocation = false;
                  });
                },
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: AppSpace.lg),
      ],
    );
  }

  Future<void> _useCurrentLocation() async {
    setState(() => _isSubmitting = false);
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(content: Text(l10n.acquiringCurrentGpsLocationIn4th), duration: Duration(seconds: 1)),
    );
    try {
      // A product pin, not the buyer's location: never sync it as BuyerLocation.
      final coords = await locationService.getCurrentLocation(syncToBackend: false);
      // The service falls back to a cached or default point when GPS is off;
      // only a real fix may become the product's location.
      if (coords.source != 'GPS') {
        _showError(
            l10n.couldNotGetYourGpsLocation);
        if (mounted) setState(() => _isManualLocationExpanded = true);
        return;
      }
      if (!mounted) return;
      setState(() {
        _latitude = coords.latitude;
        _longitude = coords.longitude;
        _isUsingCurrentLocation = true;
        // The address of the previous location no longer applies; the
        // seller can name the barangay and town in the form.
        _locationNameController.clear();
        _provinceController.text = 'Iloilo';
      });
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(content: Text(l10n.locationSetFromYourPhoneS)),
      );
    } catch (e) {
      _showError(l10n.couldNotGetYourLocationChoose);
    }
  }

  // PRODUCT OPTIONS / VARIANTS
  Widget _buildVariantsSection() {
    final isFarm = isFarmProduceCategory(_selectedCategory);
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune, size: 18, color: AppColors.primaryGreen),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  isFarm ? l10n.sizeOrGrade : l10n.productOptions,
                  style: TextStyle(
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryGreen,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _isSubmitting
                    ? null
                    : () => setState(() => _variants.add(_VariantDraft())),
                icon: const Icon(Icons.add, size: 16),
                label: Text(l10n.addOption, style: TextStyle(fontSize: AppTextSize.small)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                  minimumSize: const Size(48, 48),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            isFarm
                ? l10n.optionalAddSizeOrGradeChoices
                : l10n.optionalAddColourOrSizeChoices,
            style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText, height: 1.4),
          ),

          if (_variants.isEmpty)
            Padding(
              padding: EdgeInsets.only(top: AppSpace.md),
              child: Text(
                l10n.noOptionsAddedTheProductIs,
                style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText, fontStyle: FontStyle.italic),
              ),
            )
          else
            ...List.generate(_variants.length, (index) {
              final draft = _variants[index];
              return Padding(
                padding: const EdgeInsets.only(top: AppSpace.md),
                child: Container(
                  padding: const EdgeInsets.all(AppSpace.md),
                  decoration: BoxDecoration(
                    color: AppColors.inputBackground,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Text(
                            l10n.option(index + 1),
                            style: TextStyle(
                              fontSize: AppTextSize.small,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryText,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: _isSubmitting
                                ? null
                                : () {
                                    setState(() {
                                      _variants.removeAt(index).dispose();
                                    });
                                  },
                            tooltip: l10n.removeThisOption,
                            icon: Icon(Icons.delete_outline,
                                size: 22, color: AppColors.error),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpace.sm),
                      if (isFarm)
                        _variantField(
                          controller: draft.size,
                          hint: l10n.sizeOrGradeHint,
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: _variantField(
                                controller: draft.color,
                                hint: l10n.colourEGRed,
                              ),
                            ),
                            const SizedBox(width: AppSpace.sm),
                            Expanded(
                              child: _variantField(
                                controller: draft.size,
                                hint: l10n.sizeEG1kg,
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: AppSpace.sm),
                      Row(
                        children: [
                          Expanded(
                            child: _variantField(
                              controller: draft.stock,
                              hint: l10n.stock2,
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          const SizedBox(width: AppSpace.sm),
                          Expanded(
                            child: _variantField(
                              controller: draft.price,
                              hint: l10n.priceOptional,
                              keyboardType: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _variantField({
    required TextEditingController controller,
    required String hint,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      enabled: !_isSubmitting,
      style: TextStyle(fontSize: AppTextSize.small, color: AppColors.primaryText),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: context.text.bodySmall,
        filled: true,
        fillColor: AppColors.inputBackground,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.3),
        ),
      ),
    );
  }

  /// Validates the option rows and returns them ready for the API.
  /// Returns null when a row is invalid (an error is shown to the seller).
  List<Map<String, dynamic>>? _collectVariants() {
    final isFarm = isFarmProduceCategory(_selectedCategory);
    final payload = <Map<String, dynamic>>[];

    for (var i = 0; i < _variants.length; i++) {
      final draft = _variants[i];
      final color = isFarm ? '' : draft.color.text.trim();
      final size = draft.size.text.trim();

      if (color.isEmpty && size.isEmpty) {
        _showError(
          isFarm
              ? l10n.optionNeedsSizeOrGrade(i + 1)
              : l10n.optionNeedsAtLeastAColour(i + 1),
        );
        return null;
      }

      final stock = double.tryParse(draft.stock.text.trim());
      if (stock == null || stock < 0) {
        _showError(l10n.enterAValidStockQuantityFor(i + 1));
        return null;
      }

      double? price;
      if (draft.price.text.trim().isNotEmpty) {
        price = double.tryParse(draft.price.text.trim());
        if (price == null || price <= 0) {
          _showError(l10n.enterAValidPriceForOption(i + 1));
          return null;
        }
      }

      payload.add({
        'color': color,
        'size': size,
        'stock': stock.toStringAsFixed(2),
        if (price != null) 'price': price.toStringAsFixed(2),
        'is_active': true,
      });
    }

    return payload;
  }

  Widget _buildBagsakPresyoSection() {
    return Container(
      decoration: BoxDecoration(
        color: _isBagsakPresyoEnabled ? AppColors.warningSoft : AppColors.inputBackground,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: _isBagsakPresyoEnabled ? AppColors.warning : AppColors.border,
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header toggle row
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.md, AppSpace.md),
            child: Row(
              children: [
                Icon(Icons.local_fire_department_rounded, color: AppColors.warning, size: 26),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bagsak Presyo',
                        style: TextStyle(
                          fontSize: AppTextSize.body,
                          fontWeight: FontWeight.bold,
                          color: AppColors.warning,
                        ),
                      ),
                      SizedBox(height: AppSpace.xxs),
                      Text(
                        l10n.haveOverflowingSupplyOfferItAt,
                        style: context.text.bodySmall,
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _isBagsakPresyoEnabled,
                  activeThumbColor: AppColors.warning,
                  onChanged: (val) => setState(() => _isBagsakPresyoEnabled = val),
                ),
              ],
            ),
          ),
          // Expanded form fields when enabled
          if (_isBagsakPresyoEnabled) ...[
            Divider(height: 1, color: AppColors.warning),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Bagsak Price
                  Text(
                    l10n.bagsakPresyoPrice,
                    style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w600, color: AppColors.primaryText),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  TextField(
                    controller: _bagsakPriceController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      hintText: l10n.mustBeLowerThanYourRegular,
                      hintStyle: context.text.bodySmall,
                      filled: true,
                      fillColor: AppColors.inputBackground,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        borderSide: BorderSide(color: AppColors.warning),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        borderSide: BorderSide(color: AppColors.warning, width: 1.2),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  // Bagsak Quantity
                  Text(
                    l10n.surplusQuantityOptional,
                    style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w600, color: AppColors.primaryText),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  TextField(
                    controller: _bagsakQuantityController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      hintText: l10n.howMuchSurplusSupplyDoYou,
                      hintStyle: context.text.bodySmall,
                      filled: true,
                      fillColor: AppColors.inputBackground,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.sm), borderSide: BorderSide(color: AppColors.border)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.sm), borderSide: BorderSide(color: AppColors.border)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  // Reason
                  Text(
                    l10n.reasonForBagsakPresyo,
                    style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w600, color: AppColors.primaryText),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  TextField(
                    controller: _bagsakReasonController,
                    decoration: InputDecoration(
                      hintText: l10n.eGOverflowingSupplyNearExpiry,
                      hintStyle: context.text.bodySmall,
                      filled: true,
                      fillColor: AppColors.inputBackground,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.sm), borderSide: BorderSide(color: AppColors.border)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.sm), borderSide: BorderSide(color: AppColors.border)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  // Offer Expiry
                  GestureDetector(
                    onTap: () async {
                      final now = DateTime.now();
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: now.add(const Duration(days: 1)),
                        firstDate: now,
                        lastDate: now.add(const Duration(days: 30)),
                      );
                      if (picked != null && mounted) {
                        setState(() => _bagsakExpiresAt = picked);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.calendar_today_outlined, size: 15, color: AppColors.secondaryText),
                          const SizedBox(width: AppSpace.sm),
                          Flexible(
                            child: Text(
                              _bagsakExpiresAt != null
                                  ? l10n.offerEnds(formatDate(_bagsakExpiresAt!))
                                  : l10n.setOfferExpiryDateOptional,
                              style: TextStyle(
                                fontSize: AppTextSize.small,
                                color: _bagsakExpiresAt != null ? AppColors.primaryText : AppColors.secondaryText,
                              ),
                            ),
                          ),
                          if (_bagsakExpiresAt != null) ...[
                            const Spacer(),
                            IconButton(
                              tooltip: l10n.clearEndDate,
                              onPressed: () => setState(() => _bagsakExpiresAt = null),
                              icon: Icon(Icons.close, size: 20, color: AppColors.secondaryText),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Text(
                    l10n.buyersInThe4thDistrictOf,
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPublishButton() {
    return SizedBox(
      width: double.infinity,
      child: PressScale(child: ElevatedButton(
        onPressed: _isSubmitting ? null : _publishProduct,
        child: _isSubmitting
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(color: AppColors.onPrimary, strokeWidth: 2),
              )
            : Text(
                l10n.publishProduct,
                style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700),
              ),
      )),
    );
  }
}

/// Editable row backing one product option in the Add Product form.
class _VariantDraft {
  final TextEditingController color = TextEditingController();
  final TextEditingController size = TextEditingController();
  final TextEditingController stock = TextEditingController();
  final TextEditingController price = TextEditingController();

  void dispose() {
    color.dispose();
    size.dispose();
    stock.dispose();
    price.dispose();
  }
}

class DottedBorderBox extends StatelessWidget {
  const DottedBorderBox({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _DashedBorderPainter(), child: child);
  }
}

class _DashedBorderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.border
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    const double dashWidth = 6;
    const double dashSpace = 4;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(AppRadius.md),
    );

    final path = Path()..addRRect(rrect);
    final metrics = path.computeMetrics();

    for (final metric in metrics) {
      double distance = 0;
      while (distance < metric.length) {
        final next = distance + dashWidth;
        canvas.drawPath(
          metric.extractPath(distance, next.clamp(0, metric.length)),
          paint,
        );
        distance = next + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A numbered part of the Add product form ("1. Photos").
class _StepTitle extends StatelessWidget {
  const _StepTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: TextStyle(
            fontSize: AppTextSize.title,
            fontWeight: FontWeight.w800,
            color: AppColors.primaryGreen,
          ),
        ),
      ),
    );
  }
}
