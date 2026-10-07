import 'package:flutter/foundation.dart';

import '../models/product.dart';
import '../models/cart_item.dart';
import '../models/product_variant.dart';
import 'api_service.dart';

import 'package:bagsak_ani/utils/error_text.dart';
class CartService extends ChangeNotifier {
  final Map<String, CartItem> _items = {};
  bool _isLoading = false;
  String? _error;
  double _serverSubtotal = 0.0;

  bool get isLoading => _isLoading;
  String? get error => _error;
  double get serverSubtotal => _serverSubtotal;

  /// The same product in two different options is two separate cart lines,
  /// so the key combines both.
  String _itemKey(Product product, [ProductVariant? variant]) {
    final base = product.id > 0 ? product.id.toString() : product.name;
    return variant != null ? '${base}_v${variant.id}' : base;
  }

  CartItem? _findItem(Product product, [ProductVariant? variant]) {
    final key = _itemKey(product, variant);
    if (_items.containsKey(key)) {
      return _items[key];
    }
    if (variant != null) {
      // Only ever match the exact option when one was requested.
      for (final item in _items.values) {
        if (item.product.id == product.id && item.variant?.id == variant.id) {
          return item;
        }
      }
      return null;
    }
    if (_items.containsKey(product.name)) {
      return _items[product.name];
    }
    for (final item in _items.values) {
      if ((product.id > 0 && item.product.id == product.id) ||
          item.product.name == product.name) {
        return item;
      }
    }
    return null;
  }

  /// Looks up the stored line for an existing cart item (used by the UI, which
  /// always holds a concrete [CartItem]).
  CartItem? _findByItem(CartItem item) {
    for (final entry in _items.values) {
      if (item.id > 0 && entry.id == item.id) return entry;
    }
    return _findItem(item.product, item.variant);
  }

  // ============================================================
  // FETCH CART FROM BACKEND (GET /api/cart/)
  // ============================================================

  Future<void> fetchCart() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final isAuth = await apiService.isAuthenticated();
      if (!isAuth) {
        _isLoading = false;
        notifyListeners();
        return;
      }

      final response = await apiService.get('/api/cart/');
      if (response is Map<String, dynamic>) {
        final List<dynamic> rawItems = response['items'] as List<dynamic>? ?? [];
        final Map<String, bool> selectedMap = {
          for (var item in _items.values)
            _itemKey(item.product, item.variant): item.isSelected
        };

        _items.clear();
        for (final itemData in rawItems) {
          if (itemData is Map<String, dynamic>) {
            final cartItem = CartItem.fromJson(itemData);
            final key = _itemKey(cartItem.product, cartItem.variant);
            // Restore previous selection; a line this phone has not seen
            // yet starts selected, like a freshly added one.
            cartItem.isSelected = selectedMap[key] ?? true;
            _items[key] = cartItem;
          }
        }

        if (response['subtotal'] != null) {
          _serverSubtotal = double.tryParse(response['subtotal'].toString()) ?? 0.0;
        }
      }
    } catch (e) {
      _error = friendlyError(e, 'Could not update your cart. Check your connection and try again.');
      debugPrint('Error fetching cart from backend: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ============================================================
  // ADD PRODUCT TO CART (POST /api/cart/items/)
  // ============================================================

  /// Adds [quantity] of [product] (optionally a specific [variant]) to the cart.
  ///
  /// Returns true when the backend accepted the line. When it rejects the add
  /// (out of stock, unavailable, option required) the optimistic update is
  /// rolled back and [error] holds a message suitable for the user.
  Future<bool> add(
    Product product, {
    int quantity = 1,
    ProductVariant? variant,
  }) async {
    final existingItem = _findItem(product, variant);
    final key = _itemKey(product, variant);
    _error = null;

    // Optimistic local update
    if (existingItem != null) {
      existingItem.quantity += quantity;
    } else {
      _items[key] = CartItem(
        product: product,
        variant: variant,
        quantity: quantity,
        // Selected by default so the cart opens ready to check out with
        // what the buyer just added, never at a confusing ₱0.00 total.
        isSelected: true,
      );
    }
    notifyListeners();

    // Synchronize with API if authenticated and product.id > 0
    try {
      final isAuth = await apiService.isAuthenticated();
      if (isAuth && product.id > 0) {
        final response = await apiService.post(
          '/api/cart/items/',
          body: {
            'product_id': product.id,
            if (variant != null) 'variant_id': variant.id,
            'quantity': quantity,
          },
        );

        if (response is Map<String, dynamic>) {
          final isSelected = _items[key]?.isSelected ?? true;
          final updatedItem = CartItem.fromJson(response, isSelected: isSelected);
          _items.remove(key);
          _items[_itemKey(updatedItem.product, updatedItem.variant)] = updatedItem;
          notifyListeners();
        }
      }
      return true;
    } catch (e) {
      debugPrint('Error adding product to backend cart: $e');
      _error = friendlyError(e, 'Could not update your cart. Check your connection and try again.');
      // If server rejected, revert optimistic update by re-fetching
      await fetchCart();
      return false;
    }
  }

  // ============================================================
  // REMOVE PRODUCT COMPLETELY (DELETE /api/cart/items/{id}/)
  // ============================================================

  /// Removes one specific cart line (product + selected option).
  Future<bool> removeItem(CartItem item) async {
    final stored = _findByItem(item);
    if (stored == null) return false;
    return remove(stored.product, variant: stored.variant);
  }

  /// Increases the quantity of one specific cart line.
  Future<bool> increaseItem(CartItem item) async {
    final stored = _findByItem(item);
    if (stored == null) return false;
    return increase(stored.product, variant: stored.variant);
  }

  /// Decreases the quantity of one specific cart line (removes it at zero).
  Future<bool> decreaseItem(CartItem item) async {
    final stored = _findByItem(item);
    if (stored == null) return false;
    return decrease(stored.product, variant: stored.variant);
  }

  /// Toggles selection of one specific cart line.
  void toggleSelectedItem(CartItem item) {
    final stored = _findByItem(item);
    if (stored == null) return;
    stored.isSelected = !stored.isSelected;
    notifyListeners();
  }

  Future<bool> remove(Product product, {ProductVariant? variant}) async {
    final item = _findItem(product, variant);
    final key = item != null
        ? _itemKey(item.product, item.variant)
        : _itemKey(product, variant);
    final cartItemId = item?.id ?? 0;

    _items.remove(key);
    if (variant == null) {
      _items.remove(product.name);
    }
    notifyListeners();

    try {
      final isAuth = await apiService.isAuthenticated();
      if (isAuth && cartItemId > 0) {
        await apiService.delete('/api/cart/items/$cartItemId/');
      }
      return true;
    } catch (e) {
      debugPrint('Error removing item from backend cart: $e');
      await fetchCart();
      return false;
    }
  }

  // ============================================================
  // INCREASE QUANTITY (PATCH /api/cart/items/{id}/)
  // ============================================================

  Future<bool> increase(Product product, {ProductVariant? variant}) async {
    final item = _findItem(product, variant);
    if (item == null) return false;

    _error = null;
    item.quantity++;
    notifyListeners();

    try {
      final isAuth = await apiService.isAuthenticated();
      if (isAuth && item.id > 0) {
        final response = await apiService.patch(
          '/api/cart/items/${item.id}/',
          body: {'quantity': item.quantity},
        );
        if (response is Map<String, dynamic>) {
          final updatedItem = CartItem.fromJson(response, isSelected: item.isSelected);
          _items[_itemKey(updatedItem.product, updatedItem.variant)] = updatedItem;
          notifyListeners();
        }
      }
      return true;
    } catch (e) {
      debugPrint('Error increasing item quantity on backend: $e');
      _error = friendlyError(e, 'Could not update your cart. Check your connection and try again.');
      await fetchCart();
      return false;
    }
  }

  // ============================================================
  // DECREASE QUANTITY (PATCH /api/cart/items/{id}/ or DELETE)
  // ============================================================

  Future<bool> decrease(Product product, {ProductVariant? variant}) async {
    final item = _findItem(product, variant);
    if (item == null) return false;

    if (item.quantity > 1) {
      _error = null;
      item.quantity--;
      notifyListeners();

      try {
        final isAuth = await apiService.isAuthenticated();
        if (isAuth && item.id > 0) {
          final response = await apiService.patch(
            '/api/cart/items/${item.id}/',
            body: {'quantity': item.quantity},
          );
          if (response is Map<String, dynamic>) {
            final updatedItem = CartItem.fromJson(response, isSelected: item.isSelected);
            _items[_itemKey(updatedItem.product, updatedItem.variant)] = updatedItem;
            notifyListeners();
          }
        }
        return true;
      } catch (e) {
        debugPrint('Error decreasing item quantity on backend: $e');
        _error = friendlyError(e, 'Could not update your cart. Check your connection and try again.');
        await fetchCart();
        return false;
      }
    } else {
      return await remove(product, variant: variant);
    }
  }

  // ============================================================
  // CHANGE SELECTION
  // ============================================================

  void toggleSelected(String identifier) {
    CartItem? targetItem;

    if (_items.containsKey(identifier)) {
      targetItem = _items[identifier];
    } else {
      for (final item in _items.values) {
        if (item.product.name == identifier ||
            item.product.id.toString() == identifier ||
            item.id.toString() == identifier) {
          targetItem = item;
          break;
        }
      }
    }

    if (targetItem != null) {
      targetItem.isSelected = !targetItem.isSelected;
      notifyListeners();
    }
  }

  // ============================================================
  // SELECT / UNSELECT ALL
  // ============================================================

  void selectAll(bool value) {
    for (final item in _items.values) {
      item.isSelected = value;
    }
    notifyListeners();
  }

  /// Forgets the signed-out account's cart in memory only (the server cart is
  /// untouched), so the next account never sees it, even briefly.
  void resetForSignOut() {
    _items.clear();
    _serverSubtotal = 0.0;
    _error = null;
    _isLoading = false;
    notifyListeners();
  }

  // ============================================================
  // CLEAR ENTIRE CART (DELETE /api/cart/clear/)
  // ============================================================

  Future<void> clear() async {
    if (_items.isEmpty) return;

    _items.clear();
    notifyListeners();

    try {
      final isAuth = await apiService.isAuthenticated();
      if (isAuth) {
        await apiService.delete('/api/cart/clear/');
      }
    } catch (e) {
      debugPrint('Error clearing backend cart: $e');
      await fetchCart();
    }
  }

  // ============================================================
  // CLEAR SELECTED ITEMS
  // ============================================================

  Future<void> clearSelected() async {
    final selectedList = _items.values.where((item) => item.isSelected).toList();
    if (selectedList.isEmpty) return;

    final isAuth = await apiService.isAuthenticated();

    // If all items selected, call clear()
    if (selectedList.length == _items.length) {
      await clear();
      return;
    }

    for (final item in selectedList) {
      _items.remove(_itemKey(item.product, item.variant));
    }
    notifyListeners();

    if (isAuth) {
      for (final item in selectedList) {
        if (item.id > 0) {
          try {
            await apiService.delete('/api/cart/items/${item.id}/');
          } catch (e) {
            debugPrint('Error deleting selected cart item ${item.id}: $e');
          }
        }
      }
    }
  }

  // ============================================================
  // GETTERS & TOTALS (Calculated from database prices)
  // ============================================================

  List<CartItem> get items {
    return List.unmodifiable(_items.values);
  }

  List<CartItem> get selectedItems {
    return List.unmodifiable(_items.values.where((item) => item.isSelected));
  }

  int get count {
    return _items.values.fold<int>(0, (total, item) => total + item.quantity);
  }

  int get selectedCount {
    return selectedItems.fold<int>(0, (total, item) => total + item.quantity);
  }

  double get subtotal {
    if (_items.isEmpty) return 0.0;
    return _items.values.fold<double>(
      0.0,
      (total, item) => total + (item.unitPrice * item.quantity),
    );
  }

  double get selectedSubtotal {
    return selectedItems.fold<double>(
      0.0,
      (total, item) => total + (item.unitPrice * item.quantity),
    );
  }

  bool get allSelected {
    if (_items.isEmpty) return false;
    return _items.values.every((item) => item.isSelected);
  }

  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
}

final CartService cartService = CartService();
