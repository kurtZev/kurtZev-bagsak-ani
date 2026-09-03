import '../models/product.dart';
import '../models/category.dart';
import '../models/seller.dart';
import 'api_service.dart';

class ProductService {
  static final ProductService _instance = ProductService._internal();
  factory ProductService() => _instance;
  ProductService._internal();

  final ApiService _api = ApiService();

  /// GET /api/products/
  /// Retrieves products with optional search, category, seller, price, and availability filters.
  Future<List<Product>> getProducts({
    String? search,
    int? categoryId,
    int? sellerId,
    double? minPrice,
    double? maxPrice,
    bool? isAvailable,
    String? ordering,
  }) async {
    final queryParams = <String, dynamic>{};
    if (search != null && search.trim().isNotEmpty) {
      queryParams['search'] = search.trim();
    }
    if (categoryId != null && categoryId > 0) {
      queryParams['category'] = categoryId;
    }
    if (sellerId != null && sellerId > 0) {
      queryParams['seller'] = sellerId;
    }
    if (minPrice != null && minPrice >= 0) {
      queryParams['min_price'] = minPrice;
    }
    if (maxPrice != null && maxPrice > 0) {
      queryParams['max_price'] = maxPrice;
    }
    if (isAvailable != null) {
      queryParams['is_available'] = isAvailable;
    }
    if (ordering != null && ordering.isNotEmpty) {
      queryParams['ordering'] = ordering;
    }

    final response = await _api.get('/api/products/', queryParams: queryParams);

    if (response is List) {
      return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
    } else if (response is Map && response['results'] is List) {
      return (response['results'] as List)
          .map((item) => Product.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// GET /api/products/{id}/
  Future<Product> getProductDetail(int id) async {
    final response = await _api.get('/api/products/$id/');
    return Product.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/categories/
  Future<List<Category>> getCategories() async {
    final response = await _api.get('/api/categories/');
    if (response is List) {
      return response.map((item) => Category.fromJson(item as Map<String, dynamic>)).toList();
    } else if (response is Map && response['results'] is List) {
      return (response['results'] as List)
          .map((item) => Category.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// GET /api/categories/{id}/
  Future<Category> getCategoryDetail(int id) async {
    final response = await _api.get('/api/categories/$id/');
    return Category.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/sellers/{id}/
  Future<Seller> getSellerDetail(int id) async {
    final response = await _api.get('/api/sellers/$id/');
    return Seller.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/sellers/{id}/products/
  Future<List<Product>> getSellerProducts(int sellerId) async {
    final response = await _api.get('/api/sellers/$sellerId/products/');
    if (response is Map && response['products'] is List) {
      return (response['products'] as List)
          .map((item) => Product.fromJson(item as Map<String, dynamic>))
          .toList();
    } else if (response is List) {
      return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  /// POST /api/products/
  /// Creates a new product for the authenticated seller.
  Future<Product> createProduct(Map<String, dynamic> data, {String? imagePath}) async {
    if (imagePath != null && imagePath.isNotEmpty) {
      final stringFields = <String, String>{};
      data.forEach((k, v) {
        if (v != null) stringFields[k] = v.toString();
      });

      final response = await _api.multipartRequest(
        method: 'POST',
        endpoint: '/api/products/',
        fields: stringFields,
        fileField: 'image',
        filePath: imagePath,
      );
      return Product.fromJson(response as Map<String, dynamic>);
    } else {
      final response = await _api.post('/api/products/', body: data);
      return Product.fromJson(response as Map<String, dynamic>);
    }
  }

  /// PUT / PATCH /api/products/{id}/
  Future<Product> updateProduct(int id, Map<String, dynamic> data, {String? imagePath}) async {
    if (imagePath != null && imagePath.isNotEmpty) {
      final stringFields = <String, String>{};
      data.forEach((k, v) {
        if (v != null) stringFields[k] = v.toString();
      });

      final response = await _api.multipartRequest(
        method: 'PATCH',
        endpoint: '/api/products/$id/',
        fields: stringFields,
        fileField: 'image',
        filePath: imagePath,
      );
      return Product.fromJson(response as Map<String, dynamic>);
    } else {
      final response = await _api.patch('/api/products/$id/', body: data);
      return Product.fromJson(response as Map<String, dynamic>);
    }
  }

  /// GET /api/products/mine/
  /// Retrieves products belonging to the logged-in seller.
  Future<List<Product>> getMyProducts() async {
    final response = await _api.get('/api/products/mine/');
    if (response is List) {
      return response.map((item) => Product.fromJson(item as Map<String, dynamic>)).toList();
    } else if (response is Map && response['results'] is List) {
      return (response['results'] as List)
          .map((item) => Product.fromJson(item as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// DELETE /api/products/{id}/
  Future<bool> deleteProduct(int id) async {
    await _api.delete('/api/products/$id/');
    return true;
  }
}

final ProductService productService = ProductService();
