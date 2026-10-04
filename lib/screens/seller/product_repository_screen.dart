import 'package:flutter/foundation.dart';
import '../../models/product.dart';
import '../../services/product_service.dart';
import '../../utils/image_picking.dart';

import 'package:bagsak_ani/utils/error_text.dart';
export '../../models/product.dart';

/// ============================================================================
/// PRODUCT REPOSITORY
/// ============================================================================
///
/// Shared product storage for seller management screens connected to REST API.
///
class ProductRepository extends ChangeNotifier {
  ProductRepository._internal();

  static final ProductRepository instance = ProductRepository._internal();

  final List<Product> _products = [];
  bool _isLoading = false;
  String? _error;

  List<Product> get products => List.unmodifiable(_products);
  int get count => _products.length;
  int get activeCount => _products.where((product) => product.isActive).length;
  bool get isLoading => _isLoading;
  String? get error => _error;

  /// Fetches products from Django REST API (loads logged-in seller's products by default)
  Future<void> fetchProducts({int? sellerId}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final List<Product> list;
      if (sellerId != null && sellerId > 0) {
        list = await productService.getSellerProducts(sellerId);
      } else {
        list = await productService.getMyProducts();
      }
      _products.clear();
      _products.addAll(list);
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _error = friendlyError(e, 'Could not load your products. Check your connection and try again.');
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Adds a product to API and local cache
  Future<Product?> addProduct(
    Product product, {
    List<PickedImage> images = const [],
    Map<String, dynamic> extraFields = const {},
  }) async {
    try {
      final created = await productService.createProduct(
        {...product.toJson(), ...extraFields},
        images: images,
      );
      _products.insert(0, created);
      notifyListeners();
      return created;
    } catch (e) {
      _error = friendlyError(e, 'Could not load your products. Check your connection and try again.');
      notifyListeners();
      rethrow;
    }
  }

  /// Updates a product in API and local cache.
  ///
  /// Gallery changes are only applied when explicitly provided; omitting all
  /// four leaves the product's photos exactly as they were.
  Future<Product?> updateProduct(
    Product product, {
    List<PickedImage> newImages = const [],
    List<int>? removeImageIds,
    List<int>? imageOrder,
    int? primaryImageId,
    Map<String, dynamic> extraFields = const {},
  }) async {
    try {
      final updated = await productService.updateProduct(
        product.id,
        {...product.toJson(), ...extraFields},
        newImages: newImages,
        removeImageIds: removeImageIds,
        imageOrder: imageOrder,
        primaryImageId: primaryImageId,
      );
      final index = _products.indexWhere((p) => p.id == product.id);
      if (index != -1) {
        _products[index] = updated;
      }
      notifyListeners();
      return updated;
    } catch (e) {
      _error = friendlyError(e, 'Could not load your products. Check your connection and try again.');
      notifyListeners();
      rethrow;
    }
  }

  /// Deletes a product from API and local cache
  Future<bool> removeProduct(int id) async {
    try {
      await productService.deleteProduct(id);
      _products.removeWhere((p) => p.id == id);
      notifyListeners();
      return true;
    } catch (e) {
      _error = friendlyError(e, 'Could not load your products. Check your connection and try again.');
      notifyListeners();
      rethrow;
    }
  }

  /// Swaps in a product the server already returned (e.g. after a freshness
  /// check) without another API call.
  void replaceLocal(Product product) {
    final index = _products.indexWhere((p) => p.id == product.id);
    if (index == -1) return;
    _products[index] = product;
    notifyListeners();
  }

  Product? getProductById(int id) {
    try {
      return _products.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    }
  }

  void clearProducts() {
    _products.clear();
    notifyListeners();
  }
}
