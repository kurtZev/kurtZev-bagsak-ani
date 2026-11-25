import 'dart:convert';

// `Category` here is this app's model, not foundation's diagnostics annotation.
import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/category.dart';
import '../models/paginated.dart';
import '../models/product.dart';

/// What the home screen last showed, read back from the device.
class HomeFeedSnapshot {
  final PaginatedResult<Product> products;
  final List<Category> categories;
  final List<Product> featured;
  final DateTime savedAt;

  const HomeFeedSnapshot({
    required this.products,
    required this.categories,
    required this.featured,
    required this.savedAt,
  });
}

/// Keeps the last unfiltered home feed on the device, so the home screen can
/// show it the moment the app opens -- even while the server is waking up or
/// the connection is weak -- and replace it once fresh data arrives.
///
/// Only public marketplace listings are stored (product cards, categories and
/// the featured row): never orders, messages, payments or tokens. Prices shown
/// from here are a preview; the cart and checkout always price on the server.
/// The cache is cleared on sign-out ([clear]) and ignored after [maxAge].
class HomeFeedCache {
  HomeFeedCache._();

  static const String _productsKey = 'home_cache_products_v1';
  static const String _categoriesKey = 'home_cache_categories_v1';
  static const String _featuredKey = 'home_cache_featured_v1';
  static const String _savedAtKey = 'home_cache_saved_at_v1';

  /// Older snapshots are not shown: the listings may have changed too much.
  static const Duration maxAge = Duration(days: 3);

  /// Stores the raw first page of the unfiltered feed (the API's JSON).
  static Future<void> saveProducts(dynamic response) => _save(_productsKey, response, stamp: true);

  static Future<void> saveCategories(dynamic response) => _save(_categoriesKey, response);

  static Future<void> saveFeatured(dynamic response) => _save(_featuredKey, response);

  static Future<void> _save(String key, dynamic response, {bool stamp = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(response));
      if (stamp) {
        await prefs.setInt(_savedAtKey, DateTime.now().millisecondsSinceEpoch);
      }
    } catch (e) {
      // A cache is optional: failing to write it never affects the screen.
      debugPrint('[HomeFeedCache] Could not save $key: $e');
    }
  }

  /// The saved home feed, or null when there is none, it is older than
  /// [maxAge], or it cannot be read (it is then discarded).
  static Future<HomeFeedSnapshot?> load({DateTime? now}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedAtMs = prefs.getInt(_savedAtKey);
      final productsJson = prefs.getString(_productsKey);
      if (savedAtMs == null || productsJson == null) return null;

      final savedAt = DateTime.fromMillisecondsSinceEpoch(savedAtMs);
      if ((now ?? DateTime.now()).difference(savedAt) > maxAge) return null;

      final products = PaginatedResult.fromResponse(jsonDecode(productsJson), Product.fromJson);
      if (products.items.isEmpty) return null;

      return HomeFeedSnapshot(
        products: products,
        categories: _list(prefs.getString(_categoriesKey), Category.fromJson),
        featured: _list(prefs.getString(_featuredKey), Product.fromJson),
        savedAt: savedAt,
      );
    } catch (e) {
      debugPrint('[HomeFeedCache] Discarding unreadable cache: $e');
      await clear();
      return null;
    }
  }

  static List<T> _list<T>(String? raw, T Function(Map<String, dynamic>) parse) {
    if (raw == null) return const [];
    final decoded = jsonDecode(raw);
    final rows = decoded is Map && decoded['results'] is List ? decoded['results'] as List : decoded;
    if (rows is! List) return const [];
    return rows.whereType<Map<String, dynamic>>().map(parse).toList(growable: false);
  }

  /// Removes the saved feed (sign-out, so the next account starts clean).
  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in const [_productsKey, _categoriesKey, _featuredKey, _savedAtKey]) {
        await prefs.remove(key);
      }
    } catch (_) {}
  }
}
