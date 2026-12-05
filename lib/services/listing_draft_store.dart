import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The text a seller typed into "Add product", saved on this device so it
/// survives going offline or closing the tab.
///
/// A draft is never sent anywhere by itself: restoring it only refills the
/// form, and the seller still taps Publish, which runs the screen's checks and
/// the server's own validation and authorization like any new product.
/// Photos are not kept (browser storage is small and photos are personal
/// files); the seller adds them again. One draft per signed-in account.
class ListingDraft {
  final String name;
  final String price;
  final String stock;
  final String description;
  final String? category;
  final String? unit;
  final bool availableForDelivery;
  final DateTime savedAt;

  const ListingDraft({
    required this.name,
    required this.price,
    required this.stock,
    required this.description,
    required this.category,
    required this.unit,
    required this.availableForDelivery,
    required this.savedAt,
  });

  bool get isEmpty =>
      name.trim().isEmpty && price.trim().isEmpty && stock.trim().isEmpty && description.trim().isEmpty;

  Map<String, dynamic> toJson() => {
        'name': name,
        'price': price,
        'stock': stock,
        'description': description,
        'category': category,
        'unit': unit,
        'available_for_delivery': availableForDelivery,
        'saved_at': savedAt.millisecondsSinceEpoch,
      };

  static String _text(dynamic value, int maxLength) {
    final text = value is String ? value : '';
    return text.length > maxLength ? text.substring(0, maxLength) : text;
  }

  /// Reads only the known fields, as plain bounded text.
  factory ListingDraft.fromJson(Map<String, dynamic> json) => ListingDraft(
        name: _text(json['name'], 200),
        price: _text(json['price'], 20),
        stock: _text(json['stock'], 20),
        description: _text(json['description'], 5000),
        category: json['category'] is String ? _text(json['category'], 100) : null,
        unit: json['unit'] is String ? _text(json['unit'], 40) : null,
        availableForDelivery: json['available_for_delivery'] != false,
        savedAt: DateTime.fromMillisecondsSinceEpoch(json['saved_at'] as int),
      );
}

class ListingDraftStore {
  ListingDraftStore._();

  static const String _prefix = 'listing_draft_v1_';

  /// Drafts are part of the web app's offline support; Android keeps its
  /// existing behaviour. Overridable in tests.
  static bool enabled = kIsWeb;

  static String _key(int userId) => '$_prefix$userId';

  static Future<bool> save(int userId, ListingDraft draft) async {
    if (!enabled) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(_key(userId), jsonEncode(draft.toJson()));
    } catch (e) {
      debugPrint('[ListingDraftStore] Could not save: $e');
      return false;
    }
  }

  /// The draft saved by this account, or null.
  static Future<ListingDraft?> load(int userId) async {
    if (!enabled) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(userId));
      if (raw == null) return null;
      final draft = ListingDraft.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      return draft.isEmpty ? null : draft;
    } catch (e) {
      debugPrint('[ListingDraftStore] Discarding unreadable draft: $e');
      await clear(userId);
      return null;
    }
  }

  static Future<void> clear(int userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key(userId));
    } catch (_) {}
  }
}
