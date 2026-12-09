import '../../utils/subscription_errors.dart';
import 'package:bagsak_ani/utils/seller_agreement_gate.dart';
import '../../widgets/product_selling_options.dart';
import '../../widgets/subscription_widgets.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../utils/image_picking.dart';

import '../../models/category.dart';
import '../../models/product_image.dart';
import '../../services/product_service.dart';
import '../../services/subscription_service.dart';
import 'product_repository_screen.dart';
import 'seller_subscription_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../config/feature_flags.dart';
import '../../widgets/freshness_check_panel.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// SELLER EDIT / ADD PRODUCT SCREEN
class SellerEditProductScreen extends StatefulWidget {
  final Product? product;

  const SellerEditProductScreen({super.key, required this.product});

  @override
  State<SellerEditProductScreen> createState() =>
      _SellerEditProductScreenState();
}

class _SellerEditProductScreenState extends State<SellerEditProductScreen> {
  // FORM
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _priceController;
  late final TextEditingController _stockController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _conditionController;

  // PRODUCT DATA
  String? _category;
  int? _selectedCategoryId;
  String? _unit;

  DateTime? _harvestDate;
  bool _availableForDelivery = true;

  // ── Product photo gallery ───────────────────────────────────────────────
  // Existing (already uploaded) photos, mutable locally for reorder/remove/
  // set-primary; newly picked photos, not yet uploaded, always append after
  // them. Nothing here is ever pre-filled with a placeholder.
  List<ProductImage> _existingImages = [];
  final List<PickedImage> _newImages = [];
  final Set<int> _removedExistingImageIds = {};
  bool _isImageLoading = false;
  bool _isSaving = false;

  int get _totalImageCount => _existingImages.length + _newImages.length;

  // ── AI freshness check ──────────────────────────────────────────────────
  // The backend assesses the *saved* cover photo, so a check is only offered
  // while the gallery on screen matches what is saved.
  int? _savedCoverImageId;
  bool _analyzeFreshnessAfterSave = true;
  bool _isAnalyzingFreshness = false;

  bool get _hasSavedCoverPhoto =>
      (widget.product?.images.isNotEmpty ?? false) || (widget.product?.imageUrl.isNotEmpty ?? false);

  /// The form as it was opened, to tell real edits from none.
  late final String _initialSnapshot;

  /// Set once the product is saved, so leaving afterwards never asks.
  bool _saved = false;

  String get _snapshot => [
        _nameController.text.trim(),
        _priceController.text.trim(),
        _stockController.text.trim(),
        _descriptionController.text.trim(),
        _unit ?? '',
        '${_selectedCategoryId ?? ''}',
      ].join('\u0000');

  bool get _hasUnsavedChanges =>
      !_saved && (_snapshot != _initialSnapshot || _hasUnsavedPhotoChanges);

  /// Back from this screen: blocked while saving, and asks before throwing
  /// away changes the seller made.
  Future<void> _handleBack() async {
    if (_isSaving) return;
    if (!_hasUnsavedChanges) {
      Navigator.pop(context);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.discardYourChanges),
        content: Text(l10n.theChangesYouMadeToThis),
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

  bool get _hasUnsavedPhotoChanges =>
      _newImages.isNotEmpty ||
      _removedExistingImageIds.isNotEmpty ||
      (_existingImages.isNotEmpty ? _existingImages.first.id : null) != _savedCoverImageId;
  int get _maxImages => subscriptionService.getMaxImages();

  Future<void> _pickImages(ImageSource source) async {
    final remaining = _maxImages - _totalImageCount;
    if (remaining <= 0) {
      _showError(l10n.youHaveReachedYourPhotoLimit);
      return;
    }

    setState(() => _isImageLoading = true);

    if (source == ImageSource.camera) {
      final picked = await AppImagePicker.pick(source: ImageSource.camera, onError: _showError);
      if (!mounted) return;
      setState(() {
        if (picked != null) _newImages.add(picked);
        _isImageLoading = false;
      });
      return;
    }

    final picked = await AppImagePicker.pickMulti(remainingSlots: remaining, onError: _showError);
    if (!mounted) return;
    setState(() {
      _newImages.addAll(picked);
      _isImageLoading = false;
    });
  }

  void _removeExistingImage(ProductImage image) {
    setState(() {
      _existingImages.removeWhere((img) => img.id == image.id);
      _removedExistingImageIds.add(image.id);
    });
  }

  void _removeNewImage(PickedImage image) {
    setState(() => _newImages.remove(image));
  }

  void _setPrimaryImage(ProductImage image) {
    setState(() {
      _existingImages.removeWhere((img) => img.id == image.id);
      _existingImages.insert(0, image);
    });
  }

  void _moveExistingImage(int index, int delta) {
    final newIndex = index + delta;
    if (newIndex < 0 || newIndex >= _existingImages.length) return;
    setState(() {
      final image = _existingImages.removeAt(index);
      _existingImages.insert(newIndex, image);
    });
  }

  // ── Bagsak Presyo State ────────────────────────────────────────────────────
  bool _isBagsakPresyoEnabled = false;
  bool _bagsakCurrentlyActive = false;
  final TextEditingController _bagsakPriceController = TextEditingController();
  final TextEditingController _bagsakQuantityController = TextEditingController();
  final TextEditingController _bagsakReasonController = TextEditingController();
  DateTime? _bagsakExpiresAt;
  bool _isBagsakSubmitting = false;

  // Only real categories from the API: a name without an id would save the
  // product with no category, hiding it from that category's page.
  List<Category> _apiCategories = [];

  List<String> get _categories {
    return _apiCategories.map((c) => c.name).toList();
  }

  // The units farmers and buyers here use, local terms first. Products
  // saved earlier with another unit ("sack", "bundle") keep it: the
  // dropdown adds any unit that is not in this list.
  static const List<String> _units = [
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

  // GETTERS
  bool get _isEditing {
    return widget.product != null;
  }

  // INIT
  late final SellingOptionsController _sellingOptions;

  @override
  void initState() {
    super.initState();

    final Product? product = widget.product;
    _sellingOptions = SellingOptionsController.fromProduct(product);

    _nameController = TextEditingController(text: product?.name ?? '');

    _priceController = TextEditingController(
      text: product != null ? product.pricePerUnit.toStringAsFixed(2) : '',
    );

    _stockController = TextEditingController(
      // Stock is a decimal on the backend ("2.5 kg"); keep the fraction so
      // saving an untouched form never silently rounds the stock down.
      text: product != null ? formatQuantity(product.quantity) : '',
    );

    _descriptionController = TextEditingController(
      text: product?.description ?? '',
    );
    _conditionController = TextEditingController(text: product?.conditionNote ?? '');

    // Preload with the product's saved values right away; once categories
    // load from the API below, the category is re-matched by id (name alone
    // isn't a reliable match if the category was renamed).
    _category = product?.category;
    _selectedCategoryId = product?.categoryId;

    // Preload the saved unit as-is, even when it isn't one of the common
    // presets, so editing an existing product shows its real custom unit.
    _unit = product?.unit;

    _harvestDate = product?.harvestDate;

    _availableForDelivery = product?.availableForDelivery ?? true;

    _existingImages = product != null ? [...product.images] : [];
    _existingImages.sort((a, b) {
      if (a.isPrimary != b.isPrimary) return a.isPrimary ? -1 : 1;
      return a.displayOrder.compareTo(b.displayOrder);
    });
    _savedCoverImageId = _existingImages.isNotEmpty ? _existingImages.first.id : null;
    _initialSnapshot = _snapshot;

    _loadCategories();

    // Pre-populate Bagsak Presyo state
    if (product != null) {
      _isBagsakPresyoEnabled = product.isBagsakPresyo || product.hasActiveBagsakPresyo;
      _bagsakCurrentlyActive = product.hasActiveBagsakPresyo;
      if (product.bagsakPrice != null) {
        _bagsakPriceController.text = product.bagsakPrice!.toStringAsFixed(2);
      }
      if (product.bagsakQuantity != null) {
        _bagsakQuantityController.text = product.bagsakQuantity!.toStringAsFixed(2);
      }
      if (product.bagsakReason.isNotEmpty) {
        _bagsakReasonController.text = product.bagsakReason;
      }
      _bagsakExpiresAt = product.bagsakExpiresAt;
    }
  }

  Future<void> _loadCategories() async {
    try {
      final categories = await productService.getCategories();
      if (!mounted) return;
      setState(() {
        _apiCategories = categories;
        // Re-match by id now that real categories are loaded, in case the
        // product's category was renamed since it was saved.
        if (widget.product?.categoryId != null) {
          final match = categories.where((c) => c.id == widget.product!.categoryId).firstOrNull;
          if (match != null) {
            _category = match.name;
            _selectedCategoryId = match.id;
          }
        } else if (_category != null && _category!.isNotEmpty) {
          final match = categories.where((c) => c.name.toLowerCase() == _category!.toLowerCase()).firstOrNull;
          if (match != null) {
            _category = match.name;
            _selectedCategoryId = match.id;
          }
        }
      });
    } catch (e) {
      // The saved category is already preloaded, so the form stays usable;
      // only the list of other categories is missing.
      debugPrint('Edit product: could not load categories: $e');
    }
  }

  // DISPOSE
  @override
  void dispose() {
    _sellingOptions.dispose();
    _nameController.dispose();
    _priceController.dispose();
    _stockController.dispose();
    _descriptionController.dispose();
    _conditionController.dispose();
    _bagsakPriceController.dispose();
    _bagsakQuantityController.dispose();
    _bagsakReasonController.dispose();

    super.dispose();
  }

  // ==========================================================================
  // HARVEST DATE
  // ==========================================================================

  Future<void> _pickHarvestDate() async {
    final DateTime now = DateTime.now();
    final DateTime firstDate = DateTime(now.year - 1);
    final DateTime lastDate = DateTime(now.year + 1);
    // A product saved with an older harvest date must still open the picker:
    // showDatePicker throws when initialDate is outside [firstDate, lastDate].
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: clampDate(_harvestDate ?? now, firstDate, lastDate),
      firstDate: firstDate,
      lastDate: lastDate,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(
              context,
            ).colorScheme.copyWith(primary: AppColors.primaryGreen),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _harvestDate = picked;
      });
    }
  }

  // ==========================================================================
  // PHOTO SHEET
  // ==========================================================================

  Future<void> _changePhoto() async {
    if (_totalImageCount >= _maxImages) {
      _showError(
        l10n.youHaveReachedYourPhotoLimit3(_maxImages),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.only(top: AppSpace.lg, bottom: AppSpace.xs),
                child: Text(
                  l10n.addProductPhoto,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.body),
                ),
              ),

              ListTile(
                leading: Icon(
                  Icons.photo_camera_outlined,
                  color: AppColors.primaryGreen,
                ),
                title: Text(l10n.takePhoto),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImages(ImageSource.camera);
                },
              ),

              ListTile(
                leading: Icon(
                  Icons.photo_library_outlined,
                  color: AppColors.primaryGreen,
                ),
                title: Text(l10n.chooseFromGallery2),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImages(ImageSource.gallery);
                },
              ),

              const SizedBox(height: AppSpace.sm),
            ],
          ),
        );
      },
    );
  }

  // ==========================================================================
  // FORMAT DATE
  // ==========================================================================

  String _formatDate(DateTime date) {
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

    return '${months[date.month - 1]} '
        '${date.day}, '
        '${date.year}';
  }

  // ==========================================================================
  // ADD NEW CATEGORY
  // ==========================================================================

  /// Lets the seller create a new category on the fly while adding/editing a
  /// product. Saves it through the Django API and selects it immediately.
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
                    decoration: _decoration(hint: l10n.eGHandmadeAccessories, errorText: errorText),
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
                              _category = created.name;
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

  // ==========================================================================
  // CUSTOM UNIT
  // ==========================================================================

  /// Lets the seller type a unit of measure that isn't in the common list.
  Future<void> _showCustomUnitDialog() async {
    final TextEditingController controller = TextEditingController(
      text: (_unit != null && !_units.contains(_unit)) ? _unit : '',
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
                    decoration: _decoration(hint: l10n.eGCrate, errorText: errorText),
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
                    setState(() => _unit = unit);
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

  // SAVE
  Future<void> _save() async {
    if (_isSaving) return;

    if (!_isEditing) {
      final int currentCount = ProductRepository.instance.activeCount;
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
    }

    final bool isValid = _formKey.currentState?.validate() ?? false;

    if (!isValid) {
      return;
    }

    if (_category == null || _selectedCategoryId == null) {
      _showError(l10n.pleaseSelectACategory);

      return;
    }

    if (_unit == null) {
      _showError(l10n.pleaseSelectAUnit);

      return;
    }

    final double? price = double.tryParse(_priceController.text.trim());

    final double? stock = double.tryParse(_stockController.text.trim());

    if (price == null || price < 0) {
      _showError(l10n.pleaseEnterAValidPrice);

      return;
    }

    if (stock == null || stock < 0) {
      _showError(l10n.pleaseEnterAValidStockQuantity);

      return;
    }

    final sellingPayload = _sellingOptions.toPayload(standardPrice: price, onError: _showError);
    if (sellingPayload == null) return;

    final Product product = Product(
      id: widget.product?.id ?? 0,
      name: _nameController.text.trim(),
      category: _category!,
      categoryId: _selectedCategoryId,
      pricePerUnit: price,
      unit: _unit!,
      stockQty: stock,
      description: _descriptionController.text.trim(),
      conditionNote: _conditionController.text.trim(),
      harvestDate: _harvestDate,
      availableForDelivery: _availableForDelivery,
      isActive: widget.product?.isActive ?? true,
      latitude: widget.product?.latitude,
      longitude: widget.product?.longitude,
      barangay: widget.product?.barangay ?? '',
      city: widget.product?.city ?? '',
      province: widget.product?.province ?? '',
      locationName: widget.product?.locationName ?? '',
      isBagsakPresyo: _isBagsakPresyoEnabled,
      bagsakIsActive: _bagsakCurrentlyActive,
      bagsakPrice: double.tryParse(_bagsakPriceController.text.trim()),
      bagsakQuantity: double.tryParse(_bagsakQuantityController.text.trim()),
      bagsakReason: _bagsakReasonController.text.trim().isNotEmpty
          ? _bagsakReasonController.text.trim()
          : '',
      bagsakExpiresAt: _bagsakExpiresAt,
    );

    setState(() => _isSaving = true);

    try {
      Product? saved;
      if (_isEditing && widget.product != null) {
        saved = await ProductRepository.instance.updateProduct(
          product,
          newImages: _newImages,
          removeImageIds: _removedExistingImageIds.toList(),
          imageOrder: _existingImages.map((img) => img.id).toList(),
          primaryImageId: _existingImages.isNotEmpty ? _existingImages.first.id : null,
          extraFields: sellingPayload,
        );
      } else {
        saved = await ProductRepository.instance.addProduct(
          product,
          images: _newImages,
          extraFields: sellingPayload,
        );
        if (saved != null && FeatureFlags.aiFreshness && _analyzeFreshnessAfterSave && _canScan && _newImages.isNotEmpty && mounted) {
          setState(() => _isAnalyzingFreshness = true);
          final refreshed = await runFreshnessCheckWithDialog(context, saved.id);
          if (refreshed != null) {
            ProductRepository.instance.replaceLocal(refreshed);
            saved = refreshed;
          }
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(content: Text(_isEditing ? l10n.productUpdatedSuccessfully : l10n.productAddedSuccessfully)),
      );
      _saved = true;
      Navigator.pop(context, saved ?? product);
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        if (SellerAgreementGate.isRequiredError(e)) {
          await SellerAgreementGate.prompt(context);
        } else if (SubscriptionErrors.isSubscriptionError(e)) {
          await showSubscriptionErrorDialog(context, e, title: _isEditing ? l10n.cannotUpdateProduct : l10n.cannotAddProduct);
        } else {
          _showError(SubscriptionErrors.describe(e,
              fallback: _isEditing ? l10n.failedToUpdateProduct : l10n.failedToAddProduct));
        }
      }
    }
  }

  // ==========================================================================
  // ERROR
  // ==========================================================================

  void _showError(String message) {
    ScaffoldMessenger.of(
      context,
    ).showAppSnackBar(SnackBar(content: Text(message)));
  }

  // ==========================================================================
  // BUILD
  // ==========================================================================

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

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: Form(
              key: _formKey,
              child: Column(
                children: [
                  _buildAppBar(),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, 100),
                  children: [
                    _buildImageGallerySection(),

                    if (FeatureFlags.aiFreshness && _isEditing) ...[
                      const SizedBox(height: AppSpace.lg),
                      FreshnessCheckPanel(
                        product: widget.product!,
                        hasSavedCoverPhoto: _hasSavedCoverPhoto,
                        hasUnsavedPhotoChanges: _hasUnsavedPhotoChanges,
                        onProductUpdated: ProductRepository.instance.replaceLocal,
                      ),
                    ] else if (FeatureFlags.aiFreshness && _newImages.isNotEmpty) ...[
                      const SizedBox(height: AppSpace.md),
                      _buildFreshnessAfterSaveOption(),
                    ],

                    const SizedBox(height: AppSpace.md),
                    ProductSellingOptions(controller: _sellingOptions, unit: _unit ?? 'unit'),
                    const SizedBox(height: AppSpace.xl),

                    _fieldLabel(l10n.productName),

                    _textField(
                      controller: _nameController,
                      hint: l10n.eGOrganicTomatoes,
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return l10n.productNameIsRequired;
                        }

                        return null;
                      },
                    ),

                    const SizedBox(height: AppSpace.lg),

                    _fieldLabel(l10n.category),

                    _dropdownField(
                      value: _category,
                      hint: l10n.selectCategory,
                      items: [
                        if (_category != null && !_categories.contains(_category)) _category!,
                        ..._categories,
                        _addCategorySentinel,
                      ],
                      specialLabels: {
                        _addCategorySentinel: l10n.addNewCategory,
                      },
                      onChanged: (value) {
                        if (value == _addCategorySentinel) {
                          _showAddCategoryDialog();
                          return;
                        }
                        setState(() {
                          _category = value;
                          final match = _apiCategories.where((c) => c.name == value).firstOrNull;
                          _selectedCategoryId = match?.id;
                        });
                      },
                    ),

                    const SizedBox(height: AppSpace.lg),

                    _fieldLabel(l10n.pricePerUnit),

                    _textField(
                      controller: _priceController,
                      hint: '0.00',
                      prefixText: '₱ ',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return l10n.priceIsRequired;
                        }

                        final double? number = double.tryParse(value.trim());

                        if (number == null || number < 0) {
                          return l10n.enterAValidPrice;
                        }

                        return null;
                      },
                    ),

                    const SizedBox(height: AppSpace.lg),

                    _fieldLabel(l10n.unit),

                    _dropdownField(
                      value: _unit,
                      hint: l10n.selectUnit,
                      items: [
                        ..._units,
                        if (_unit != null && !_units.contains(_unit)) _unit!,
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
                        setState(() {
                          _unit = value;
                        });
                      },
                    ),

                    const SizedBox(height: AppSpace.lg),

                    _fieldLabel(l10n.stockQuantity),

                    _textField(
                      controller: _stockController,
                      hint: '0',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return l10n.stockQuantityIsRequired;
                        }

                        final double? number = double.tryParse(value.trim());

                        if (number == null || number < 0) {
                          return l10n.enterAValidStockQuantity;
                        }

                        return null;
                      },
                    ),

                    const SizedBox(height: AppSpace.lg),

                    _fieldLabel(l10n.description),

                    _textField(
                      controller: _descriptionController,
                      hint: l10n.describeYourProduct,
                      maxLines: 3,
                    ),

                    const SizedBox(height: AppSpace.lg),

                    _fieldLabel(l10n.productConditionLabel),
                    _textField(
                      controller: _conditionController,
                      hint: l10n.productConditionHint,
                      maxLines: 2,
                    ),

                    const SizedBox(height: AppSpace.lg),

                    _fieldLabel(l10n.harvestDate),

                    _datePickerField(),

                    const SizedBox(height: AppSpace.lg),

                    _buildDeliverySwitch(),

                    const SizedBox(height: AppSpace.lg),

                    _buildBagsakPresyoSection(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  ),

  bottomNavigationBar: _buildSaveButton(),
);
}

  // ==========================================================================
  // APP BAR
  // ==========================================================================

  Widget _buildAppBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.xs, AppSpace.lg, AppSpace.xs),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen),
            tooltip: l10n.back,
            onPressed: _handleBack,
          ),

          // Flexible so the title shrinks/ellipsizes on narrow phones and with
          // large accessibility text instead of overflowing the header row.
          Flexible(
            child: Text(
              _isEditing ? l10n.editProduct : l10n.addProduct,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================================
  // PHOTO GALLERY
  // ==========================================================================

  Widget _buildImageGallerySection() {
    final bool atLimit = _totalImageCount >= _maxImages;
    final plan = subscriptionService.currentPlan;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                l10n.productPhotos,
                style: context.text.titleSmall,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Flexible(
              child: Text(
                l10n.imagesSeller(_totalImageCount, _maxImages, plan.name),
                style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText, fontWeight: FontWeight.w600),
                textAlign: TextAlign.end,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          height: 84,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (int i = 0; i < _existingImages.length; i++) _existingImageTile(i),
              for (final img in _newImages) _newImageTile(img),
              _addImageTile(atLimit),
            ],
          ),
        ),
        if (atLimit && plan.id == 'free') ...[
          const SizedBox(height: AppSpace.md),
          _upgradeHintBanner(),
        ],
      ],
    );
  }

  /// A photo tile. Too small for separate 48dp buttons, so tapping it opens
  /// a sheet with full-size actions instead of tiny icons on the photo.
  Widget _photoTile({
    required Key key,
    required Widget image,
    required bool isCover,
    required String label,
    required VoidCallback onTap,
  }) {
    return Container(
      key: key,
      width: 84,
      margin: const EdgeInsets.only(right: AppSpace.sm),
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: image,
              ),
              if (isCover) Positioned(top: 4, left: 4, child: _pillBadge(l10n.cover)),
              Positioned(top: 4, right: 4, child: _iconBadge(Icons.more_horiz)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _existingImageTile(int index) {
    final image = _existingImages[index];
    final bool isPrimary = index == 0;
    return _photoTile(
      key: ValueKey('existing-${image.id}'),
      isCover: isPrimary,
      label: isPrimary
          ? l10n.photoCoverPhotoTapForOptions(index + 1)
          : l10n.photoTapForOptions(index + 1),
      onTap: () => _showExistingPhotoActions(index),
      image: Image.network(
        image.image,
        frameBuilder: skeletonImageFrameBuilder,
        width: 84,
        height: 84,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => _photoPlaceholder(),
      ),
    );
  }

  Widget _newImageTile(PickedImage image) {
    final bool isCover = _existingImages.isEmpty && _newImages.isNotEmpty && _newImages.first == image;
    return _photoTile(
      key: ValueKey('new-${image.filename}-${image.bytes.length}'),
      isCover: isCover,
      label: isCover ? l10n.newPhotoCoverPhotoTapFor : l10n.newPhotoTapForOptions,
      onTap: () => _showActionsSheet([
        _SheetAction(
          Icons.delete_outline_rounded,
          l10n.removePhoto,
          () => _removeNewImage(image),
          destructive: true,
        ),
      ]),
      image: Image.memory(image.bytes, width: 84, height: 84, fit: BoxFit.cover),
    );
  }

  Future<void> _showExistingPhotoActions(int index) {
    final image = _existingImages[index];
    final last = _existingImages.length - 1;
    return _showActionsSheet([
      if (index != 0)
        _SheetAction(Icons.star_outline_rounded, l10n.makeThisTheCoverPhoto,
            () => _setPrimaryImage(image)),
      if (index > 0)
        _SheetAction(Icons.chevron_left_rounded, l10n.moveLeft,
            () => _moveExistingImage(index, -1)),
      if (index < last)
        _SheetAction(Icons.chevron_right_rounded, l10n.moveRight,
            () => _moveExistingImage(index, 1)),
      _SheetAction(Icons.delete_outline_rounded, l10n.removePhoto,
          () => _removeExistingImage(image),
          destructive: true),
    ]);
  }

  Future<void> _showActionsSheet(List<_SheetAction> actions) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions)
              ListTile(
                leading: Icon(action.icon,
                    color: action.destructive ? AppColors.error : null),
                title: Text(
                  action.label,
                  style: action.destructive ? TextStyle(color: AppColors.error) : null,
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  action.onTap();
                },
              ),
            const SizedBox(height: AppSpace.sm),
          ],
        ),
      ),
    );
  }

  Widget _addImageTile(bool atLimit) {
    return GestureDetector(
      onTap: (atLimit || _isImageLoading) ? null : _changePhoto,
      child: Container(
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: _isImageLoading
            ? Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen),
                ),
              )
            : Icon(
                Icons.add_a_photo_outlined,
                color: atLimit ? AppColors.secondaryText : AppColors.primaryGreen,
              ),
      ),
    );
  }

  /// AI freshness is on the plan and scans remain (the server counts them).
  bool get _canScan =>
      subscriptionService.hasFeature(PlanFeature.aiFreshness) && subscriptionService.aiScansAvailable > 0;

  Widget _buildFreshnessAfterSaveOption() {
    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.xs, AppSpace.sm),
      decoration: BoxDecoration(color: AppColors.elevatedSurface, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Row(
        children: [
          Icon(Icons.auto_awesome, color: AppColors.primaryGreen, size: 18),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              _canScan
                  ? l10n.analyzeFreshnessAfterSaving(subscriptionService.aiScanUsageLabel)
                  : subscriptionService.hasFeature(PlanFeature.aiFreshness)
                      ? subscriptionService.aiScansExhaustedMessage
                      : l10n.aiFreshnessScansAreNotAvailable2,
              style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w600, color: AppColors.primaryText),
            ),
          ),
          Switch(
            value: _analyzeFreshnessAfterSave && _canScan,
            activeThumbColor: AppColors.surface,
            activeTrackColor: AppColors.primaryGreen,
            onChanged: _isSaving || !_canScan
                ? null
                : (value) => setState(() => _analyzeFreshnessAfterSave = value),
          ),
        ],
      ),
    );
  }

  Widget _pillBadge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
        decoration: BoxDecoration(color: AppColors.primaryGreen, borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: Text(text, style: TextStyle(color: AppColors.onPrimary, fontSize: AppTextSize.small, fontWeight: FontWeight.w700)),
      );

  Widget _iconBadge(IconData icon) => Container(
        padding: const EdgeInsets.all(AppSpace.xs),
        decoration: BoxDecoration(color: AppColors.shadow.withValues(alpha: 0.45), shape: BoxShape.circle),
        child: Icon(icon, color: AppColors.onPrimary, size: 14),
      );

  Widget _upgradeHintBanner() {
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
              style: context.text.bodySmall,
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

  Widget _photoPlaceholder() {
    return Container(
      color: AppColors.border,
      child: Icon(Icons.image_outlined, size: 40, color: AppColors.secondaryText),
    );
  }

  // ==========================================================================
  // FIELD LABEL
  // ==========================================================================

  Widget _fieldLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.sm),
      child: Text(
        text,
        style: context.text.titleSmall,
      ),
    );
  }

  // ==========================================================================
  // TEXT FIELD
  // ==========================================================================

  Widget _textField({
    required TextEditingController controller,
    String? hint,
    String? prefixText,
    TextInputType? keyboardType,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      maxLines: maxLines,
      validator: validator,
      decoration: _decoration(hint: hint, prefixText: prefixText),
    );
  }

  // ==========================================================================
  // DROPDOWN
  // ==========================================================================

  Widget _dropdownField({
    required String? value,
    required String hint,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    Map<String, String>? specialLabels,
  }) {
    return DropdownButtonFormField<String>(
      key: ValueKey('dropdown__'),
      initialValue: items.contains(value) ? value : null,
      decoration: _decoration(hint: hint),
      icon: const Icon(Icons.keyboard_arrow_down),
      items: items.map((item) {
        final specialLabel = specialLabels?[item];
        return DropdownMenuItem<String>(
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
    );
  }

  // ==========================================================================
  // DECORATION
  // ==========================================================================

  InputDecoration _decoration({String? hint, String? prefixText, String? errorText}) {
    return InputDecoration(
      hintText: hint,
      prefixText: prefixText,
      errorText: errorText,
      filled: true,
      fillColor: AppColors.inputBackground,
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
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
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: AppColors.error),
      ),
    );
  }

  // ==========================================================================
  // DATE PICKER
  // ==========================================================================

  Widget _datePickerField() {
    return InkWell(
      onTap: _pickHarvestDate,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InputDecorator(
        decoration: _decoration(hint: l10n.selectHarvestDate),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _harvestDate != null
                  ? _formatDate(_harvestDate!)
                  : l10n.selectHarvestDate,
              style: TextStyle(
                color: _harvestDate != null
                    ? AppColors.primaryText
                    : AppColors.secondaryText,
              ),
            ),

            Icon(Icons.keyboard_arrow_down, color: AppColors.secondaryText),
          ],
        ),
      ),
    );
  }

  // ==========================================================================
  // DELIVERY SWITCH
  // ==========================================================================

  Widget _buildDeliverySwitch() {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.availableForDelivery,
                style: context.text.titleSmall,
              ),

              const SizedBox(height: AppSpace.xxs),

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
            setState(() {
              _availableForDelivery = value;
            });
          },
        ),
      ],
    );
  }

  // ==========================================================================
  // BAGSAK PRESYO SECTION
  // ==========================================================================

  Widget _buildBagsakPresyoSection() {
    return Container(
      decoration: BoxDecoration(
        color: _isBagsakPresyoEnabled ? AppColors.warningSoft : AppColors.surface,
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
                      Row(
                        children: [
                          Text(
                            'Bagsak Presyo',
                            style: TextStyle(
                              fontSize: AppTextSize.body,
                              fontWeight: FontWeight.bold,
                              color: AppColors.warning,
                            ),
                          ),
                          if (_bagsakCurrentlyActive) ...[
                            const SizedBox(width: AppSpace.sm),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
                              decoration: BoxDecoration(
                                color: AppColors.warning,
                                borderRadius: BorderRadius.circular(AppRadius.sm),
                              ),
                              child: Text(
                                l10n.active,
                                style: TextStyle(
                                  color: AppColors.onStatus,
                                  fontSize: AppTextSize.small,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        l10n.offerExcessSupplyAtADiscount,
                        style: context.text.bodySmall,
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _isBagsakPresyoEnabled,
                  activeThumbColor: AppColors.warning,
                  onChanged: (val) {
                    setState(() => _isBagsakPresyoEnabled = val);
                  },
                ),
              ],
            ),
          ),

          // Active Offer status bar & End button
          if (_bagsakCurrentlyActive)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: BoxDecoration(
                color: AppColors.warningSoft,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Row(
                children: [
                  Icon(Icons.check_circle, size: 16, color: AppColors.warning),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Text(
                      l10n.bagsakPresyoIsLiveForThis,
                      style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w600, color: AppColors.warning),
                    ),
                  ),
                  TextButton(
                    onPressed: _isBagsakSubmitting ? null : _endBagsakPresyo,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.error,
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                      minimumSize: const Size(48, 48),
                    ),
                    child: Text(l10n.endOffer, style: TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.small)),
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
                    l10n.bagsakPresyoPrice2,
                    style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w600, color: AppColors.primaryText),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  TextField(
                    controller: _bagsakPriceController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      hintText: l10n.mustBeLowerThanRegularPrice,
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
                      hintText: 'e.g. 50',
                      hintStyle: context.text.bodySmall,
                      filled: true,
                      fillColor: AppColors.inputBackground,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        borderSide: BorderSide(color: AppColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        borderSide: BorderSide(color: AppColors.border),
                      ),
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
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        borderSide: BorderSide(color: AppColors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        borderSide: BorderSide(color: AppColors.border),
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),

                  // Expiry date picker
                  GestureDetector(
                    onTap: () async {
                      final now = DateTime.now();
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: clampDate(
                          _bagsakExpiresAt ?? now.add(const Duration(days: 1)),
                          now,
                          now.add(const Duration(days: 30)),
                        ),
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
                          Text(
                            _bagsakExpiresAt != null
                                ? l10n.offerEnds(formatDate(_bagsakExpiresAt!))
                                : l10n.setOfferExpiryDateOptional,
                            style: TextStyle(
                              fontSize: AppTextSize.small,
                              color: _bagsakExpiresAt != null ? AppColors.primaryText : AppColors.secondaryText,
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
                  const SizedBox(height: AppSpace.md),

                  // Dedicated Activate / Update button for existing products
                  if (_isEditing && widget.product != null) ...[
                    SizedBox(
                      width: double.infinity,
                      child: PressScale(child: ElevatedButton.icon(
                        icon: _isBagsakSubmitting
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                              )
                            : const Icon(Icons.local_fire_department, size: 18),
                        label: Text(
                          _bagsakCurrentlyActive ? l10n.updateBagsakPresyoOffer : l10n.activateBagsakPresyoNow,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.body),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.warning,
                          foregroundColor: AppColors.onStatus,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
                          padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
                        ),
                        onPressed: _isBagsakSubmitting ? null : _activateBagsakPresyo,
                      )),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _activateBagsakPresyo() async {
    if (widget.product == null) return;
    final bagsakPrice = double.tryParse(_bagsakPriceController.text.trim());
    final regularPrice = double.tryParse(_priceController.text.trim()) ?? widget.product!.price;

    if (bagsakPrice == null || bagsakPrice <= 0) {
      _showError(l10n.pleaseEnterAValidBagsakPresyo);
      return;
    }
    if (bagsakPrice >= regularPrice) {
      _showError(l10n.bagsakPresyoPriceMustBeStrictly(formatPeso(regularPrice)));
      return;
    }

    setState(() => _isBagsakSubmitting = true);
    try {
      await productService.activateBagsakPresyo(
        widget.product!.id,
        bagsakPrice: bagsakPrice,
        originalPrice: regularPrice,
        bagsakQuantity: double.tryParse(_bagsakQuantityController.text.trim()),
        bagsakReason: _bagsakReasonController.text.trim().isNotEmpty
            ? _bagsakReasonController.text.trim()
            : '',
        bagsakExpiresAt: _bagsakExpiresAt,
        reNotify: true,
      );

      await ProductRepository.instance.fetchProducts();

      if (mounted) {
        setState(() {
          _isBagsakSubmitting = false;
          _bagsakCurrentlyActive = true;
          _isBagsakPresyoEnabled = true;
        });
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text(l10n.bagsakPresyoIsOnNearbyBuyers),
            backgroundColor: AppColors.warning,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isBagsakSubmitting = false);
        _showError(friendlyError(
            e, l10n.couldNotTurnOnBagsakPresyo));
      }
    }
  }

  Future<void> _endBagsakPresyo() async {
    if (widget.product == null) return;
    setState(() => _isBagsakSubmitting = true);
    try {
      await productService.endBagsakPresyo(widget.product!.id);
      await ProductRepository.instance.fetchProducts();

      if (mounted) {
        setState(() {
          _isBagsakSubmitting = false;
          _bagsakCurrentlyActive = false;
          _isBagsakPresyoEnabled = false;
        });
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(content: Text(l10n.bagsakPresyoOfferEndedProductReverted)),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isBagsakSubmitting = false);
        _showError(friendlyError(
            e, l10n.couldNotEndBagsakPresyoCheck));
      }
    }
  }

  // ==========================================================================
  // SAVE BUTTON
  // ==========================================================================

  Widget _buildSaveButton() {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.lg),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: SizedBox(
            width: double.infinity,
            child: PressScale(child: ElevatedButton(
              onPressed: _isSaving ? null : _save,
              child: _isAnalyzingFreshness
                  ? Text(
                      l10n.analyzingFreshness,
                      style: TextStyle(color: AppColors.onPrimary, fontWeight: FontWeight.w600, fontSize: AppTextSize.body),
                    )
                  : _isSaving
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(color: AppColors.onPrimary, strokeWidth: 2),
                    )
                  : Text(
                      _isEditing ? l10n.saveChanges : l10n.addProduct,
                      style: TextStyle(
                        color: AppColors.onPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: AppTextSize.body,
                      ),
                    ),
            )),
          ),
        ),
      ),
    );
  }
}

/// One row in the photo actions sheet.
class _SheetAction {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  const _SheetAction(this.icon, this.label, this.onTap, {this.destructive = false});
}
