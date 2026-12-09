import 'package:flutter/material.dart';

import '../models/cart_item.dart';
import '../models/product.dart';
import '../models/product_variant.dart';
import '../services/api_service.dart';
import '../services/cart_service.dart';
import 'responsive_layout.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../theme/app_colors.dart';
import 'skeleton/skeleton.dart';
import 'motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// What the buyer chose to do from the options sheet.
enum ProductSheetAction { addToCart, buyNow }

/// Result handed back to the caller after the sheet closes.
class ProductOptionsResult {
  final ProductSheetAction action;
  final int quantity;
  final ProductVariant? variant;

  /// Ready-to-checkout line, used by Buy Now (never persisted to the cart).
  final CartItem item;

  const ProductOptionsResult({
    required this.action,
    required this.quantity,
    required this.variant,
    required this.item,
  });
}

/// Adds a product to the cart from a compact surface (product cards, shop
/// grids, "buy again"). Products that offer options open the sheet first so the
/// buyer can pick one; everything else is added straight away.
///
/// Always reports the outcome, so a rejected add never looks like a success.
Future<void> quickAddToCart(BuildContext context, Product product) async {
  void notify(String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideAppSnackBar()
      ..showAppSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  if (product.hasVariants) {
    final result = await ProductOptionsSheet.show(context, product);
    if (result != null && result.action == ProductSheetAction.addToCart) {
      notify(l10n.addedToCart);
    }
    return;
  }

  final ok = await cartService.add(product);
  if (!context.mounted) return;

  if (ok) {
    notify(l10n.addedToCart);
  } else {
    notify(cartService.error?.replaceAll('Exception:', '').trim().isNotEmpty == true
        ? cartService.error!.replaceAll('Exception:', '').trim()
        : l10n.couldNotAddToCartPlease);
  }
}

/// Product purchase options sheet — image, price, stock, variant/size pickers,
/// quantity stepper and the Add to Cart / Buy Now actions.
///
/// Variants come from the product data; when a product has none, the option
/// pickers are hidden entirely.
class ProductOptionsSheet extends StatefulWidget {
  final Product product;

  /// Quantity the sheet opens with (e.g. carried over from the detail screen).
  final int initialQuantity;

  const ProductOptionsSheet({
    super.key,
    required this.product,
    this.initialQuantity = 1,
  });

  /// Opens the sheet. Returns null when the buyer dismissed it.
  ///
  /// Add to Cart is handled inside the sheet; Buy Now returns the selection so
  /// the caller can push Checkout with a temporary (non-persisted) selection.
  static Future<ProductOptionsResult?> show(
    BuildContext context,
    Product product, {
    int initialQuantity = 1,
  }) {
    return showModalBottomSheet<ProductOptionsResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ProductOptionsSheet(
        product: product,
        initialQuantity: initialQuantity,
      ),
    );
  }

  @override
  State<ProductOptionsSheet> createState() => _ProductOptionsSheetState();
}

class _ProductOptionsSheetState extends State<ProductOptionsSheet> {
  String? _selectedColor;
  String? _selectedSize;
  int _quantity = 1;
  bool _isSubmitting = false;

  Product get product => widget.product;

  @override
  void initState() {
    super.initState();
    // Preselect the first option that is actually in stock.
    final firstAvailable = product.activeVariants.firstWhere(
      (v) => v.inStock,
      orElse: () => product.activeVariants.isNotEmpty
          ? product.activeVariants.first
          : const ProductVariant(id: 0),
    );
    if (firstAvailable.id != 0) {
      _selectedColor = firstAvailable.color.isNotEmpty ? firstAvailable.color : null;
      _selectedSize = firstAvailable.size.isNotEmpty ? firstAvailable.size : null;
    }

    _quantity = widget.initialQuantity.clamp(1, _maxQuantity);
  }

  bool get _showColorGroup =>
      !product.isFarmCategory && product.availableColors.isNotEmpty;

  /// The variant matching the current colour + size selection.
  ProductVariant? get _selectedVariant {
    if (!product.hasVariants) return null;
    for (final v in product.activeVariants) {
      final colorOk = !_showColorGroup || v.color == _selectedColor;
      final sizeOk = product.availableSizes.isEmpty || v.size == _selectedSize;
      if (colorOk && sizeOk) return v;
    }
    return null;
  }

  bool get _needsSelection => product.hasVariants && _selectedVariant == null;

  double get _availableStock =>
      _selectedVariant != null ? _selectedVariant!.stock : product.quantity;

  double get _unitPrice =>
      _selectedVariant?.effectivePrice ?? product.currentEffectivePrice;

  double get _subtotal => _unitPrice * _quantity;

  int get _maxQuantity {
    final stock = _availableStock.floor();
    return stock > 0 ? stock : 1;
  }

  bool get _isOutOfStock => _availableStock <= 0;

  void _onColorSelected(String color) {
    setState(() {
      _selectedColor = color;
      // Keep the size only if the new colour still offers it.
      final sizesForColor = product.activeVariants
          .where((v) => v.color == color && v.size.isNotEmpty)
          .map((v) => v.size)
          .toList();
      if (sizesForColor.isNotEmpty && !sizesForColor.contains(_selectedSize)) {
        _selectedSize = sizesForColor.first;
      }
      _clampQuantity();
    });
  }

  void _onSizeSelected(String size) {
    setState(() {
      _selectedSize = size;
      _clampQuantity();
    });
  }

  void _clampQuantity() {
    if (_quantity > _maxQuantity) _quantity = _maxQuantity;
    if (_quantity < 1) _quantity = 1;
  }

  void _increase() {
    if (_quantity >= _maxQuantity) {
      _showMessage(l10n.onlyAvailableInStock(_maxQuantity.toString()));
      return;
    }
    setState(() => _quantity++);
  }

  void _decrease() {
    if (_quantity <= 1) return;
    setState(() => _quantity--);
  }

  /// Shared guard for both actions.
  bool _validateSelection() {
    if (_needsSelection) {
      _showMessage(l10n.pleaseSelectAnOptionFirst);
      return false;
    }
    if (_isOutOfStock) {
      _showMessage(l10n.thisOptionIsOutOfStock);
      return false;
    }
    if (_quantity < 1 || _quantity > _maxQuantity) {
      _showMessage(l10n.pleaseChooseAQuantityBetween1(_maxQuantity));
      return false;
    }
    return true;
  }

  CartItem _buildSelectionItem() {
    return CartItem(
      product: product,
      variant: _selectedVariant,
      quantity: _quantity,
      unitPrice: _unitPrice,
      subtotal: _subtotal,
      isSelected: true,
    );
  }

  Future<void> _addToCart() async {
    if (_isSubmitting || !_validateSelection()) return;

    setState(() => _isSubmitting = true);
    try {
      final ok = await cartService.add(
        product,
        quantity: _quantity,
        variant: _selectedVariant,
      );

      if (!mounted) return;

      if (!ok) {
        setState(() => _isSubmitting = false);
        _showMessage(_friendlyError(cartService.error) ??
            l10n.couldNotAddThisItemTo);
        return;
      }

      Navigator.pop(
        context,
        ProductOptionsResult(
          action: ProductSheetAction.addToCart,
          quantity: _quantity,
          variant: _selectedVariant,
          item: _buildSelectionItem(),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _showMessage(friendlyError(e, l10n.couldNotAddThisItemTo));
    }
  }

  void _buyNow() {
    if (_isSubmitting || !_validateSelection()) return;

    Navigator.pop(
      context,
      ProductOptionsResult(
        action: ProductSheetAction.buyNow,
        quantity: _quantity,
        variant: _selectedVariant,
        item: _buildSelectionItem(),
      ),
    );
  }

  String? _friendlyError(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    // Never surface raw exception noise to buyers.
    final cleaned = raw.replaceAll('Exception:', '').trim();
    if (cleaned.toLowerCase().contains('unauthor') ||
        cleaned.toLowerCase().contains('credential')) {
      return l10n.pleaseLogInToContinueShopping;
    }
    return cleaned.isEmpty ? null : cleaned;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideAppSnackBar()
      ..showAppSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        // Keeps the sheet from stretching across a desktop browser window.
        constraints: BoxConstraints(
          maxWidth: Responsive.isMobile(context)
              ? double.infinity
              : ResponsiveBreakpoints.modalMaxWidth,
          maxHeight: maxHeight,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildSummaryHeader(),
                        const SizedBox(height: AppSpace.lg),
                        if (_showColorGroup) ...[
                          Divider(color: AppColors.border, height: 1),
                          const SizedBox(height: AppSpace.md),
                          _buildOptionGroup(
                            title: l10n.color,
                            isColorGroup: true,
                            options: product.availableColors,
                            selected: _selectedColor,
                            onSelected: _onColorSelected,
                          ),
                        ],
                        if (product.availableSizes.isNotEmpty) ...[
                          const SizedBox(height: AppSpace.lg),
                          _buildOptionGroup(
                            title: product.isFarmCategory ? l10n.sizeOrGrade : l10n.size,
                            isColorGroup: false,
                            options: _sizesForSelectedColor(),
                            selected: _selectedSize,
                            onSelected: _onSizeSelected,
                          ),
                        ],
                        const SizedBox(height: AppSpace.lg),
                        Divider(color: AppColors.border, height: 1),
                        const SizedBox(height: AppSpace.sm),
                        _buildQuantityRow(),
                        const SizedBox(height: AppSpace.md),
                        _buildSubtotalRow(),
                      ],
                    ),
                  ),
                ),
                _buildActionBar(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Sizes available for the currently selected colour (falls back to all).
  List<String> _sizesForSelectedColor() {
    if (_selectedColor == null) return product.availableSizes;
    final scoped = product.activeVariants
        .where((v) => v.color == _selectedColor && v.size.isNotEmpty)
        .map((v) => v.size)
        .toSet()
        .toList();
    return scoped.isEmpty ? product.availableSizes : scoped;
  }

  Widget _buildSummaryHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Product image
        Container(
          width: 92,
          height: 92,
          decoration: BoxDecoration(
            color: AppColors.elevatedSurface,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: _buildProductImage(),
        ),

        const SizedBox(width: AppSpace.md),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                product.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.text.titleMedium,
              ),

              const SizedBox(height: AppSpace.xs),

              // Price (with original struck through during Bagsak Presyo)
              Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  Text(
                    formatPeso(_unitPrice),
                    style: TextStyle(
                      fontSize: AppTextSize.title,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryGreen,
                    ),
                  ),
                  if (product.hasActiveBagsakPresyo)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.xs),
                      child: Text(
                        formatPeso((product.originalPrice ?? product.price)),
                        style: TextStyle(
                          fontSize: AppTextSize.caption,
                          color: AppColors.secondaryText,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                    ),
                ],
              ),

              const SizedBox(height: AppSpace.xs),

              Text(
                _isOutOfStock
                    ? l10n.outOfStock
                    : l10n.stock(formatAmount(_availableStock, product.unit)),
                style: TextStyle(
                  fontSize: AppTextSize.small,
                  fontWeight: FontWeight.w600,
                  color: _isOutOfStock ? AppColors.error : AppColors.secondaryText,
                ),
              ),
            ],
          ),
        ),

        // Close
        IconButton(
          onPressed: _isSubmitting ? null : () => Navigator.pop(context),
          tooltip: l10n.close,
          icon: Icon(Icons.close_rounded, size: 26, color: AppColors.primaryText),
        ),
      ],
    );
  }

  Widget _buildProductImage() {
    final source = product.imageUrl.trim();
    if (source.isEmpty) {
      return Icon(Icons.eco_outlined, color: AppColors.primaryGreen, size: 30);
    }

    String url = source;
    if (source.startsWith('/media/') || source.startsWith('media/')) {
      url = source.startsWith('/')
          ? '${ApiService.baseUrl}$source'
          : '${ApiService.baseUrl}/$source';
    }

    if (url.startsWith('http://') || url.startsWith('https://')) {
      return Image.network(
        url,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        frameBuilder: skeletonImageFrameBuilder,
        errorBuilder: (c, e, s) =>
            Icon(Icons.eco_outlined, color: AppColors.primaryGreen, size: 30),
      );
    }

    return Image.asset(
      url,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (c, e, s) =>
          Icon(Icons.eco_outlined, color: AppColors.primaryGreen, size: 30),
    );
  }

  Widget _buildOptionGroup({
    required String title,
    required bool isColorGroup,
    required List<String> options,
    required String? selected,
    required ValueChanged<String> onSelected,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: AppTextSize.small,
            fontWeight: FontWeight.w700,
            color: AppColors.primaryText,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: options.map((option) {
            final isSelected = option == selected;
            final isSoldOut = _isOptionSoldOut(isColorGroup, option);
            final priceSuffix = !isColorGroup ? _sizeOptionPriceSuffix(option) : '';
            final label = isSoldOut
                ? l10n.soldOut(option)
                : (priceSuffix.isNotEmpty ? '$option · $priceSuffix' : option);

            return GestureDetector(
              onTap: isSoldOut || _isSubmitting ? null : () => onSelected(option),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.elevatedSurface : AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(
                    color: isSelected ? AppColors.primaryGreen : AppColors.border,
                    width: isSelected ? 1.5 : 1,
                  ),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: AppTextSize.body,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSoldOut
                        ? AppColors.secondaryText
                        : (isSelected ? AppColors.primaryGreen : AppColors.primaryText),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  /// Shows the option's own price on the chip when it differs or is explicitly
  /// set on a size/grade variant (e.g. "Class A · ₱120").
  String _sizeOptionPriceSuffix(String sizeOption) {
    final matching = product.activeVariants.where((v) =>
        v.size == sizeOption &&
        (!_showColorGroup || _selectedColor == null || v.color == _selectedColor));
    if (matching.length != 1) return '';
    final v = matching.first;
    if (v.price == null) return '';
    return formatPeso(v.effectivePrice);
  }

  /// An option is sold out when every variant offering it has no stock left.
  bool _isOptionSoldOut(bool isColorGroup, String option) {
    final matching = product.activeVariants.where(
      (v) => isColorGroup ? v.color == option : v.size == option,
    );
    if (matching.isEmpty) return false;
    return matching.every((v) => !v.inStock);
  }

  Widget _buildQuantityRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          l10n.quantity,
          style: TextStyle(
            fontSize: AppTextSize.small,
            fontWeight: FontWeight.w700,
            color: AppColors.primaryText,
          ),
        ),
        Container(
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            color: AppColors.elevatedSurface,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              _quantityButton(
                icon: Icons.remove_rounded,
                onTap: _quantity > 1 && !_isSubmitting ? _decrease : null,
              ),
              Container(
                width: 48,
                alignment: Alignment.center,
                child: Text(
                  '$_quantity',
                  style: context.text.titleMedium,
                ),
              ),
              _quantityButton(
                icon: Icons.add_rounded,
                onTap: _quantity < _maxQuantity && !_isSubmitting ? _increase : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _quantityButton({required IconData icon, required VoidCallback? onTap}) {
    final isEnabled = onTap != null;
    return Semantics(
      button: true,
      enabled: isEnabled,
      label: icon == Icons.add_rounded ? l10n.increaseQuantity : l10n.decreaseQuantity,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Icon(
            icon,
            size: 24,
            color: isEnabled ? AppColors.primaryGreen : AppColors.secondaryText,
          ),
        ),
      ),
    );
  }

  Widget _buildSubtotalRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          l10n.subtotal,
          style: context.text.bodyMedium,
        ),
        const SizedBox(width: AppSpace.md),
        // A large amount shrinks to fit rather than running off the sheet.
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              formatPeso(_subtotal),
              maxLines: 1,
              style: TextStyle(
                fontSize: AppTextSize.title,
                fontWeight: FontWeight.w800,
                color: AppColors.primaryGreen,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActionBar() {
    final canSubmit = !_isOutOfStock && !_needsSelection && !_isSubmitting;

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              child: PressScale(child: OutlinedButton(
                onPressed: canSubmit ? _addToCart : null,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                    color: canSubmit ? AppColors.primaryGreen : AppColors.border,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                  ),
                ),
                child: _isSubmitting
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primaryGreen,
                        ),
                      )
                    : Text(
                        l10n.addToCart3,
                        style: TextStyle(
                          color: canSubmit ? AppColors.primaryGreen : AppColors.secondaryText,
                          fontSize: AppTextSize.bodyLarge,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              )),
            ),
          ),

          const SizedBox(width: AppSpace.md),

          Expanded(
            child: SizedBox(
              child: PressScale(child: ElevatedButton(
                onPressed: canSubmit ? _buyNow : null,
                style: ElevatedButton.styleFrom(
                  disabledBackgroundColor: AppColors.border,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                  ),
                ),
                child: Text(
                  _isOutOfStock ? l10n.outOfStock2 : l10n.buyNow,
                  style: const TextStyle(
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )),
            ),
          ),
        ],
      ),
    );
  }
}
