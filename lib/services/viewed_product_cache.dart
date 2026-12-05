import 'dart:convert';

import 'package:flutter/foundation.dart' hide Category;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/product.dart';

/// The last few product listings a buyer opened, kept on the device so the
/// web app (PWA) can show them again while offline.
///
/// Web only: Android keeps its existing behaviour. Only the public listing
/// that any buyer sees is stored -- never orders, messages, payments, tokens,
/// AI scanner results or Anita AI conversations -- and the seller's phone
/// number is removed first. Prices shown from here are a preview: the cart
/// and checkout always price on the server. Cleared on sign-out ([clear]) and
/// ignored after [maxAge].
class ViewedProductCache {
  ViewedProductCache._();

  static const String _key = 'viewed_products_cache_v1';
  static const int maxEntries = 30;
  static const Duration maxAge = Duration(days: 7);

  /// Overridable in tests; true only on Flutter Web.
  static bool enabled = kIsWeb;

  static Future<void> save(int id, Map<String, dynamic> json, {DateTime? now}) async {
    if (!enabled) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final entries = _read(prefs)..removeWhere((e) => e['id'] == id);
      entries.insert(0, {
        'id': id,
        'saved_at': (now ?? DateTime.now()).millisecondsSinceEpoch,
        'product': _publicOnly(json),
      });
      if (entries.length > maxEntries) entries.removeRange(maxEntries, entries.length);
      await prefs.setString(_key, jsonEncode(entries));
    } catch (e) {
      // A cache is optional: failing to write it never affects the screen.
      debugPrint('[ViewedProductCache] Could not save: $e');
    }
  }

  /// The saved listing, or null when there is none or it is too old.
  static Future<Product?> load(int id, {DateTime? now}) async {
    if (!enabled) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final entry in _read(prefs)) {
        if (entry['id'] != id) continue;
        final savedAt = DateTime.fromMillisecondsSinceEpoch(entry['saved_at'] as int);
        if ((now ?? DateTime.now()).difference(savedAt) > maxAge) return null;
        return Product.fromJson(Map<String, dynamic>.from(entry['product'] as Map));
      }
    } catch (e) {
      debugPrint('[ViewedProductCache] Discarding unreadable cache: $e');
      await clear();
    }
    return null;
  }

  /// Removes every saved listing (sign-out, so the next account starts clean).
  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  static List<Map<String, dynamic>> _read(SharedPreferences prefs) {
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// A copy without the seller's phone number: contacting the seller needs
  /// the connection anyway, and it should not sit in browser storage.
  static Map<String, dynamic> _publicOnly(Map<String, dynamic> json) {
    final copy = Map<String, dynamic>.from(json)..remove('seller_phone');
    final seller = copy['seller'];
    if (seller is Map) {
      copy['seller'] = Map<String, dynamic>.from(seller)..remove('phone');
    }
    return copy;
  }
}
