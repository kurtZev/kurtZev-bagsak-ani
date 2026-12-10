import '../config/feature_flags.dart';
import 'geo_point.dart';
import 'product_image.dart';
import 'product_variant.dart';

import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// One wholesale tier: at least [minQuantity] units cost [unitPrice] each.
class BulkPriceTier {
  final double minQuantity;
  final double unitPrice;

  const BulkPriceTier({required this.minQuantity, required this.unitPrice});

  factory BulkPriceTier.fromJson(Map<String, dynamic> json) => BulkPriceTier(
        minQuantity: double.tryParse(json['min_quantity']?.toString() ?? '') ?? 0,
        unitPrice: double.tryParse(json['unit_price']?.toString() ?? '') ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'min_quantity': minQuantity.toStringAsFixed(2),
        'unit_price': unitPrice.toStringAsFixed(2),
      };
}

/// Non-farm categories where clothing-style Colour + Size still makes sense.
const _nonFarmCategoryKeywords = [
  'cloth',
  'apparel',
  'shirt',
  'dress',
  'shoe',
  'bag',
  'craft',
  'handicraft',
  'woven',
  'tool',
  'equip',
  'merch',
];

/// Returns true for farm produce, fish, livestock, grains and other
/// agricultural categories (the default on BagsakAni).
bool isFarmProduceCategory(String? category) {
  final c = (category ?? '').trim().toLowerCase();
  if (c.isEmpty) return true;
  return !_nonFarmCategoryKeywords.any(c.contains);
}

class Product {
  final int id;
  final String name;
  final String sellerName;
  final int? sellerId;
  final String sellerLocation;
  final String sellerRating;
  final String sellerImage;

  /// Selectable options (colour / size). Empty when the product has none.
  final List<ProductVariant> variants;

  /// The product's photo gallery. Empty for products created before this
  /// feature or when the backend hasn't returned it (see [galleryImageUrls]).
  final List<ProductImage> images;

  /// Whether the owning seller is able to deliver. Drives the checkout
  /// Transaction Method options; the backend enforces it again on order create.
  final bool sellerDeliveryEnabled;
  final String sellerPhone;
  final String sellerAddress;

  /// The owning shop's farm pin, used by the "Farm Location" section. Null
  /// until the seller saves one — the section falls back to the text address.
  final GeoPoint? sellerLocationPoint;

  final String category;
  final int? categoryId;
  final String? image;
  final double price;
  final double quantity;

  /// What a buyer can still order (server: available_quantity), and
  /// in_stock / low / sold_out (owner 2026-12-10: every post says how many are
  /// left; sold-out posts are hidden from buyer lists).
  final double? availableQuantityRaw;
  final String stockStatusRaw;

  double get availableQuantity => availableQuantityRaw ?? quantity;

  String get stockStatus {
    if (stockStatusRaw.isNotEmpty) return stockStatusRaw;
    final q = availableQuantity;
    if (q <= 0) return 'sold_out';
    if (q <= 3) return 'low';
    return 'in_stock';
  }

  bool get isSoldOut => stockStatus == 'sold_out';
  final String? unit;
  final String description;
  final bool isAvailable;
  final DateTime? harvestDate;
  final bool availableForDelivery;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  // Location Fields (where product is available / dispatch location)
  final double? latitude;
  final double? longitude;
  final String barangay;
  final String city;
  final String province;
  final String locationName;
  final String district;
  final String municipality;

  // Newsfeed & Recommendation Computed Fields
  final double? distanceKm;
  final String distanceTier;
  final String relevanceLabel;
  final int viewCount;
  final int orderCount;

  // ── Bagsak Presyo (Overflowing Supply Alert) ──────────────────────────────
  final bool isBagsakPresyo;
  final bool bagsakIsActive;
  final double? originalPrice;
  final double? bagsakPrice;
  final double? bagsakDiscountPercentage;
  final String bagsakReason;
  final double? bagsakQuantity;
  final DateTime? bagsakStartedAt;
  final DateTime? bagsakExpiresAt;
  // Computed fields returned by backend
  final bool isBagsakCurrentlyActive;
  final double? effectivePrice;
  final double? bagsakSavingsAmount;

  // ── AI Visual Freshness Assessment ────────────────────────────────────────
  // Read-only: computed and stored by Django, never sent back in [toJson].
  final String freshnessStatus;
  final bool aiVerified;
  final bool aiVerificationActive;
  final int? freshnessScore;
  final double? aiConfidence;
  final DateTime? aiVerifiedAt;
  final DateTime? aiVerificationExpiresAt;

  // The freshness percentage buyers see ("75% Fresh"), exactly as the
  // backend computed and labelled it from the latest confident scan. Null
  // (and [freshnessScanned] false) for a product without a current scan —
  // never read that as 0%.
  final bool freshnessScanned;

  /// The farmer's own words about the goods (size, small marks, ripeness).
  final String conditionNote;

  /// "Market price PHP 100 per kg. You save PHP 34." from the DA price for
  /// this listing's area; null when there is no recent price or no saving.
  final double? marketPrice;
  final double? marketSave;
  final String? marketUnit;
  final int? freshnessPercentage;
  final String? freshnessLabel;

  /// `very_fresh`, `fresh`, `moderately_fresh`, `less_fresh` or `not_fresh`.
  final String? freshnessLevel;
  final DateTime? freshnessScannedAt;
  final DateTime? freshnessScanExpiresAt;

  // ── Subscription-era marketplace fields (all computed by the server) ─────
  final bool isNewHarvest;
  final bool isPreorder;
  final DateTime? expectedHarvestDate;
  final double? preorderQuantity;
  final List<BulkPriceTier> bulkPrices;
  final bool isFeatured;
  final bool isPromoted;
  final bool sellerIsVerified;
  /// The farm's delivery days line ("Delivers: Tue, Fri · ..."); '' = hidden.
  final String sellerDeliverySchedule;
  /// Owner-only: hidden from buyers because the plan's product limit is exceeded.
  final bool isOverPlanLimit;
  final Map<String, dynamic>? scheduledSale;
  final String pricingRule;

  /// Standard catalogue code (e.g. "tomato"); null for older listings.
  final String? commodityCode;

  /// HARVEST_DATE, CATCH_TIME, LIVE_ANIMAL or PRODUCED_DATE (from the catalogue).
  final String? freshnessFact;

  /// When it was harvested / caught, to the hour when the seller gave it.
  final DateTime? harvestedAt;
  final DateTime? caughtAt;

  Product({
    dynamic id = 0,
    required this.name,
    String? seller,
    String? sellerName,
    this.sellerId,
    this.sellerLocation = '',
    // Empty until the backend reports a real average; never a stand-in score.
    this.sellerRating = '',
    this.sellerImage = '',
    this.variants = const [],
    this.images = const [],
    this.sellerDeliveryEnabled = false,
    this.sellerPhone = '',
    this.sellerAddress = '',
    this.sellerLocationPoint,
    this.category = '',
    this.categoryId,
    String? image,
    String? imageUrl,
    double? price,
    double? pricePerUnit,
    double? quantity,
    dynamic stockQty,
    this.unit = 'kg',
    this.description = '',
    this.availableQuantityRaw,
    this.stockStatusRaw = '',
    bool? isAvailable,
    bool? isActive,
    this.harvestDate,
    this.availableForDelivery = true,
    this.createdAt,
    this.updatedAt,
    this.latitude,
    this.longitude,
    this.barangay = '',
    this.city = '',
    this.province = '',
    this.locationName = '',
    // Blank when unknown: a product is never placed in a town nobody chose.
    this.district = '',
    this.municipality = '',
    this.distanceKm,
    this.distanceTier = '',
    this.relevanceLabel = '',
    this.viewCount = 0,
    this.orderCount = 0,
    // Bagsak Presyo
    this.isBagsakPresyo = false,
    this.bagsakIsActive = false,
    this.originalPrice,
    this.bagsakPrice,
    this.bagsakDiscountPercentage,
    this.bagsakReason = '',
    this.bagsakQuantity,
    this.bagsakStartedAt,
    this.bagsakExpiresAt,
    this.isBagsakCurrentlyActive = false,
    this.effectivePrice,
    this.bagsakSavingsAmount,
    this.freshnessStatus = 'PENDING',
    this.aiVerified = false,
    this.aiVerificationActive = false,
    this.freshnessScore,
    this.aiConfidence,
    this.aiVerifiedAt,
    this.aiVerificationExpiresAt,
    this.freshnessScanned = false,
    this.conditionNote = '',
    this.marketPrice,
    this.marketSave,
    this.marketUnit,
    this.freshnessPercentage,
    this.freshnessLabel,
    this.freshnessLevel,
    this.freshnessScannedAt,
    this.freshnessScanExpiresAt,
    this.isNewHarvest = false,
    this.isPreorder = false,
    this.expectedHarvestDate,
    this.preorderQuantity,
    this.bulkPrices = const [],
    this.isFeatured = false,
    this.isPromoted = false,
    this.sellerIsVerified = false,
    this.sellerDeliverySchedule = '',
    this.isOverPlanLimit = false,
    this.scheduledSale,
    this.pricingRule = 'STANDARD',
    this.commodityCode,
    this.freshnessFact,
    this.harvestedAt,
    this.caughtAt,
  })  : id = id is int
            ? id
            : (id != null ? int.tryParse(id.toString()) ?? 0 : 0),
        sellerName = sellerName ?? seller ?? '',
        image = image ?? imageUrl,
        price = price ?? pricePerUnit ?? 0.0,
        quantity = quantity ??
            (stockQty is num
                ? stockQty.toDouble()
                : (stockQty != null ? double.tryParse(stockQty.toString()) ?? 0.0 : 0.0)),
        isAvailable = isAvailable ?? isActive ?? true;

  // Compatibility getters with existing Flutter screens
  String get seller => sellerName;
  double get pricePerUnit => price;
  int get stockQty => quantity.toInt();
  bool get isActive => isAvailable;
  String get imageUrl => image ?? '';
  String get stock => l10n.inStock(formatAmount(quantity, unit));

  /// All gallery photo URLs, primary first then by display order. Falls back
  /// to the single legacy [image] for products with no gallery entries yet,
  /// so every existing call site keeps rendering exactly one photo.
  List<String> get galleryImageUrls {
    if (images.isNotEmpty) {
      final sorted = [...images]..sort((a, b) {
          if (a.isPrimary != b.isPrimary) return a.isPrimary ? -1 : 1;
          return a.displayOrder.compareTo(b.displayOrder);
        });
      return sorted.map((img) => img.image).where((url) => url.isNotEmpty).toList();
    }
    return imageUrl.isNotEmpty ? [imageUrl] : [];
  }

  /// True when the buyer must pick an option before adding to cart.
  bool get hasVariants => activeVariants.isNotEmpty;

  /// True for farm produce, fish, livestock, grains, etc. — where variant
  /// options are "Size or grade" (e.g. Small/Medium/Large, Class A/B) rather
  /// than clothing colour + size.
  bool get isFarmCategory => isFarmProduceCategory(category);

  List<ProductVariant> get activeVariants =>
      variants.where((v) => v.isActive).toList();

  /// Distinct colours offered, preserving the seller's ordering.
  List<String> get availableColors {
    final seen = <String>[];
    for (final v in activeVariants) {
      if (v.color.isNotEmpty && !seen.contains(v.color)) seen.add(v.color);
    }
    return seen;
  }

  /// Distinct sizes offered, preserving the seller's ordering.
  List<String> get availableSizes {
    final seen = <String>[];
    for (final v in activeVariants) {
      if (v.size.isNotEmpty && !seen.contains(v.size)) seen.add(v.size);
    }
    return seen;
  }

  // Display location helper: returns formatted location of the product
  String get formattedLocation {
    if (locationName.isNotEmpty) return locationName;
    final mun = municipality.isNotEmpty ? municipality : city;
    final parts = [barangay, mun, province].where((p) => p.isNotEmpty).toList();
    if (parts.isNotEmpty) return parts.join(', ');
    return sellerLocation;
  }

  /// Whether buyers may see the "Fresh & Verified" badge right now.
  ///
  /// Every condition must hold: verified, FRESH, and the 24-hour window still
  /// open by this device's clock -- so a product list loaded before the
  /// expiry instant stops showing the badge without a refresh.
  bool get hasActiveFreshVerification {
    final expires = aiVerificationExpiresAt;
    return aiVerified &&
        freshnessStatus == 'FRESH' &&
        expires != null &&
        DateTime.now().isBefore(expires);
  }

  /// Whether the freshness badge ("75% Fresh") may be shown right now: the
  /// backend reported a current scan, and its window is still open by this
  /// device's clock so a list loaded earlier stops showing it on time.
  bool get hasFreshnessBadge {
    if (!FeatureFlags.aiFreshness) return false;
    final expires = freshnessScanExpiresAt;
    return freshnessScanned &&
        freshnessPercentage != null &&
        (freshnessLabel ?? '').isNotEmpty &&
        (expires == null || DateTime.now().isBefore(expires));
  }

  // Formatted distance helper (e.g. "1.2 km away")
  String? get formattedDistance {
    if (distanceKm == null) return null;
    return l10n.kmAway(distanceKm!.toStringAsFixed(1));
  }

  // ── Bagsak Presyo computed getters ────────────────────────────────────────

  /// True when this product currently has an active Bagsak Presyo offer.
  bool get hasActiveBagsakPresyo => isBagsakCurrentlyActive;

  /// The price the buyer pays right now (Bagsak Presyo or normal price).
  double get currentEffectivePrice {
    if (isBagsakCurrentlyActive && bagsakPrice != null) return bagsakPrice!;
    if (effectivePrice != null) return effectivePrice!;
    return price;
  }

  /// Formatted discount, e.g. "25% OFF"
  String get discountPercentString {
    if (bagsakDiscountPercentage == null) return '';
    return l10n.off2(bagsakDiscountPercentage!.toStringAsFixed(0));
  }

  /// Amount saved, formatted as ₱XX.XX
  String get savingsAmountString {
    if (!isBagsakCurrentlyActive) return '';
    final savings = bagsakSavingsAmount;
    if (savings == null || savings <= 0) return '';
    return l10n.savings(formatPeso(savings));
  }

  /// Formatted expiry for display, e.g. "Ends Sep 6, 2:00 PM"
  String? get bagsakExpiresFormatted {
    if (bagsakExpiresAt == null) return null;
    final dt = bagsakExpiresAt!.toLocal();
    final months = [l10n.monthJan,l10n.monthFeb,l10n.monthMar,l10n.monthApr,l10n.monthMay,l10n.monthJun,l10n.monthJul,l10n.monthAug,l10n.monthSep,l10n.monthOct,l10n.monthNov,l10n.monthDec];
    final hour = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
    final ampm = dt.hour >= 12 ? l10n.timePm : l10n.timeAm;
    final min = dt.minute.toString().padLeft(2, '0');
    return l10n.ends(months[dt.month - 1], dt.day, hour, min, ampm);
  }

  /// The running or upcoming scheduled sale, if the seller has one.
  double? get scheduledSalePrice => double.tryParse(scheduledSale?['sale_price']?.toString() ?? '');
  bool get hasRunningScheduledSale => scheduledSale?['phase'] == 'ACTIVE';

  factory Product.fromJson(Map<String, dynamic> json) {
    // Parse seller info if nested object or string
    int? sId;
    String sName = '';
    String sLoc = '';
    String sRating = '';
    String sImg = '';
    bool sDelivery = false;
    String sPhone = '';
    String sAddress = '';
    GeoPoint? sPoint;

    if (json['seller'] is Map<String, dynamic>) {
      final sellerMap = json['seller'] as Map<String, dynamic>;
      sId = sellerMap['id'] is int ? sellerMap['id'] : int.tryParse(sellerMap['id']?.toString() ?? '');
      sName = sellerMap['shop_name']?.toString() ?? sellerMap['name']?.toString() ?? '';
      sLoc = (sellerMap['address'] ?? sellerMap['pickup_area'])?.toString() ?? '';
      sImg = sellerMap['shop_image']?.toString() ?? '';
      sDelivery = sellerMap['delivery_enabled'] as bool? ?? false;
      sPhone = sellerMap['phone']?.toString() ?? '';
      // The pickup area for buyers; the full address comes with an order.
      sAddress = (sellerMap['address'] ?? sellerMap['pickup_area'])?.toString() ?? '';
      sPoint = GeoPoint.tryParse(sellerMap['latitude'], sellerMap['longitude']);
      // Only a rating backed by at least one real review.
      final avg = double.tryParse(sellerMap['average_rating']?.toString() ?? '');
      final reviews = int.tryParse(sellerMap['review_count']?.toString() ?? '') ?? 0;
      if (avg != null && avg > 0 && reviews > 0) sRating = avg.toStringAsFixed(1);
    } else if (json['seller'] != null) {
      sName = json['seller'].toString();
    }

    // Flat seller fields, used by payloads that embed products without the
    // full nested seller object (cart items, order items).
    if (json['seller_name'] != null && sName.isEmpty) {
      sName = json['seller_name'].toString();
    }
    if (json['seller_delivery_enabled'] != null) {
      sDelivery = json['seller_delivery_enabled'] as bool? ?? sDelivery;
    }
    final flatAddress = json['seller_address'] ?? json['seller_pickup_area'];
    if (flatAddress != null && sAddress.isEmpty) {
      sAddress = flatAddress.toString();
      if (sLoc.isEmpty) sLoc = sAddress;
    }
    if (json['seller_phone'] != null && sPhone.isEmpty) {
      sPhone = json['seller_phone'].toString();
    }
    sPoint ??= GeoPoint.tryParse(
      json['seller_latitude'],
      json['seller_longitude'],
    );

    final parsedVariants = <ProductVariant>[];
    if (json['variants'] is List) {
      for (final raw in json['variants'] as List) {
        if (raw is Map<String, dynamic>) {
          parsedVariants.add(ProductVariant.fromJson(raw));
        }
      }
    }

    final parsedImages = <ProductImage>[];
    if (json['images'] is List) {
      for (final raw in json['images'] as List) {
        if (raw is Map<String, dynamic>) {
          parsedImages.add(ProductImage.fromJson(raw));
        }
      }
    }

    if (json['seller_id'] != null) {
      sId = json['seller_id'] is int ? json['seller_id'] : int.tryParse(json['seller_id'].toString());
    }

    // Parse category info if nested object or string
    int? cId;
    String cName = '';
    if (json['category'] is Map<String, dynamic>) {
      final catMap = json['category'] as Map<String, dynamic>;
      cId = catMap['id'] is int ? catMap['id'] : int.tryParse(catMap['id']?.toString() ?? '');
      cName = catMap['name']?.toString() ?? '';
    } else if (json['category'] != null) {
      cName = json['category'].toString();
    }

    if (json['category_id'] != null) {
      cId = json['category_id'] is int ? json['category_id'] : int.tryParse(json['category_id'].toString());
    }

    double parsedPrice = 0.0;
    if (json['price'] != null) {
      parsedPrice = double.tryParse(json['price'].toString()) ?? 0.0;
    } else if (json['price_per_unit'] != null || json['pricePerUnit'] != null) {
      parsedPrice = double.tryParse((json['price_per_unit'] ?? json['pricePerUnit']).toString()) ?? 0.0;
    }

    double parsedQuantity = 0.0;
    if (json['quantity'] != null) {
      parsedQuantity = double.tryParse(json['quantity'].toString()) ?? 0.0;
    } else if (json['stock_qty'] != null || json['stockQty'] != null) {
      parsedQuantity = double.tryParse((json['stock_qty'] ?? json['stockQty']).toString()) ?? 0.0;
    }

    DateTime? parsedCreatedAt;
    if (json['created_at'] != null) {
      parsedCreatedAt = DateTime.tryParse(json['created_at'].toString());
    }

    DateTime? parsedUpdatedAt;
    if (json['updated_at'] != null) {
      parsedUpdatedAt = DateTime.tryParse(json['updated_at'].toString());
    }

    // Location coordinates
    double? lat;
    if (json['latitude'] != null) {
      lat = double.tryParse(json['latitude'].toString());
    }
    double? lon;
    if (json['longitude'] != null) {
      lon = double.tryParse(json['longitude'].toString());
    }

    // Distance and relevance
    double? dist;
    if (json['distance_km'] != null) {
      dist = double.tryParse(json['distance_km'].toString());
    }

    return Product(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      name: json['name']?.toString() ?? '',
      sellerName: sName,
      sellerId: sId,
      sellerLocation: sLoc,
      sellerRating: sRating,
      sellerImage: sImg,
      variants: parsedVariants,
      sellerDeliveryEnabled: sDelivery,
      sellerPhone: sPhone,
      sellerAddress: sAddress,
      sellerLocationPoint: sPoint,
      category: cName,
      categoryId: cId,
      images: parsedImages,
      image: json['image']?.toString() ?? json['image_url']?.toString(),
      price: parsedPrice,
      quantity: parsedQuantity,
      availableQuantityRaw: double.tryParse('${json['available_quantity'] ?? ''}'),
      stockStatusRaw: '${json['stock_status'] ?? ''}',
      // Null when the seller never set one; screens then leave the unit
      // off instead of guessing "kg".
      unit: (json['unit']?.toString().trim().isNotEmpty ?? false)
          ? json['unit'].toString().trim()
          : null,
      description: json['description']?.toString() ?? '',
      isAvailable: json['is_available'] as bool? ?? json['is_active'] as bool? ?? true,
      harvestDate: json['harvest_date'] != null
          ? DateTime.tryParse(json['harvest_date'].toString())
          : null,
      availableForDelivery: json['available_for_delivery'] as bool? ?? true,
      createdAt: parsedCreatedAt,
      updatedAt: parsedUpdatedAt,
      latitude: lat,
      longitude: lon,
      barangay: json['barangay']?.toString() ?? '',
      city: json['city']?.toString() ?? '',
      province: json['province']?.toString() ?? '',
      locationName: json['location_name']?.toString() ?? '',
      district: json['district']?.toString() ?? '',
      municipality: json['municipality']?.toString() ?? json['city']?.toString() ?? '',
      distanceKm: dist,
      distanceTier: json['distance_tier']?.toString() ?? '',
      relevanceLabel: json['relevance_label']?.toString() ?? '',
      viewCount: json['view_count'] is int ? json['view_count'] : int.tryParse(json['view_count']?.toString() ?? '0') ?? 0,
      orderCount: json['order_count'] is int ? json['order_count'] : int.tryParse(json['order_count']?.toString() ?? '0') ?? 0,
      // Bagsak Presyo fields
      isBagsakPresyo: json['is_bagsak_presyo'] as bool? ?? false,
      bagsakIsActive: json['bagsak_is_active'] as bool? ?? false,
      isBagsakCurrentlyActive: json['is_bagsak_currently_active'] as bool? ?? false,
      originalPrice: json['original_price'] != null ? double.tryParse(json['original_price'].toString()) : null,
      bagsakPrice: json['bagsak_price'] != null ? double.tryParse(json['bagsak_price'].toString()) : null,
      bagsakDiscountPercentage: json['bagsak_discount_percentage'] != null ? double.tryParse(json['bagsak_discount_percentage'].toString()) : null,
      bagsakReason: json['bagsak_reason']?.toString() ?? '',
      bagsakQuantity: json['bagsak_quantity'] != null ? double.tryParse(json['bagsak_quantity'].toString()) : null,
      bagsakStartedAt: json['bagsak_started_at'] != null ? DateTime.tryParse(json['bagsak_started_at'].toString()) : null,
      bagsakExpiresAt: json['bagsak_expires_at'] != null ? DateTime.tryParse(json['bagsak_expires_at'].toString()) : null,
      effectivePrice: json['effective_price'] != null ? double.tryParse(json['effective_price'].toString()) : null,
      bagsakSavingsAmount: json['bagsak_savings_amount'] != null ? double.tryParse(json['bagsak_savings_amount'].toString()) : null,
      // AI freshness verification
      freshnessStatus: json['freshness_status']?.toString() ?? 'PENDING',
      aiVerified: json['ai_verified'] as bool? ?? false,
      aiVerificationActive: json['ai_verification_active'] as bool? ?? false,
      freshnessScore: json['freshness_score'] != null ? int.tryParse(json['freshness_score'].toString()) : null,
      aiConfidence: json['ai_confidence'] != null ? double.tryParse(json['ai_confidence'].toString()) : null,
      aiVerifiedAt: json['ai_verified_at'] != null ? DateTime.tryParse(json['ai_verified_at'].toString()) : null,
      aiVerificationExpiresAt: json['ai_verification_expires_at'] != null
          ? DateTime.tryParse(json['ai_verification_expires_at'].toString())
          : null,
      freshnessScanned: json['freshness_scanned'] as bool? ?? false,
      conditionNote: (json['condition_note'] ?? '').toString(),
      marketPrice: json['market_compare'] is Map
          ? double.tryParse('${(json['market_compare'] as Map)['market_price']}')
          : null,
      marketSave: json['market_compare'] is Map
          ? double.tryParse('${(json['market_compare'] as Map)['you_save']}')
          : null,
      marketUnit: json['market_compare'] is Map ? (json['market_compare'] as Map)['unit']?.toString() : null,
      freshnessPercentage: json['freshness_percentage'] != null
          ? num.tryParse(json['freshness_percentage'].toString())?.round()
          : null,
      freshnessLabel: json['freshness_label']?.toString(),
      freshnessLevel: json['freshness_level']?.toString(),
      freshnessScannedAt: json['freshness_scanned_at'] != null
          ? DateTime.tryParse(json['freshness_scanned_at'].toString())
          : null,
      freshnessScanExpiresAt: json['freshness_scan_expires_at'] != null
          ? DateTime.tryParse(json['freshness_scan_expires_at'].toString())
          : null,
      isNewHarvest: json['is_new_harvest'] as bool? ?? false,
      isPreorder: json['is_preorder'] as bool? ?? false,
      expectedHarvestDate: json['expected_harvest_date'] != null
          ? DateTime.tryParse(json['expected_harvest_date'].toString())
          : null,
      preorderQuantity: json['preorder_quantity'] != null
          ? double.tryParse(json['preorder_quantity'].toString())
          : null,
      bulkPrices: json['bulk_prices'] is List
          ? (json['bulk_prices'] as List).whereType<Map<String, dynamic>>().map(BulkPriceTier.fromJson).toList()
          : const [],
      isFeatured: json['is_featured'] as bool? ?? false,
      isPromoted: json['is_promoted'] as bool? ?? false,
      sellerIsVerified: json['seller_is_verified'] as bool? ??
          (json['seller'] is Map ? (json['seller']['is_verified'] as bool? ?? false) : false),
      sellerDeliverySchedule: json['seller_delivery_schedule']?.toString().trim() ?? '',
      isOverPlanLimit: json['is_over_plan_limit'] as bool? ?? false,
      scheduledSale: json['scheduled_sale'] is Map<String, dynamic> ? json['scheduled_sale'] as Map<String, dynamic> : null,
      pricingRule: json['pricing_rule']?.toString() ?? 'STANDARD',
      commodityCode: _commodityCode(json['commodity']) ?? json['commodity_code']?.toString(),
      freshnessFact: json['freshness_fact']?.toString() ??
          (json['commodity'] is Map ? json['commodity']['freshness_fact']?.toString() : null),
      harvestedAt: json['harvested_at'] != null ? DateTime.tryParse(json['harvested_at'].toString()) : null,
      caughtAt: json['caught_at'] != null ? DateTime.tryParse(json['caught_at'].toString()) : null,
    );
  }

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'name': name,
      'description': description,
      'price': price.toStringAsFixed(2),
      'quantity': quantity.toStringAsFixed(2),
      'unit': unit ?? 'kg',
      'is_available': isAvailable,
      'available_for_delivery': availableForDelivery,
    };
    map['condition_note'] = conditionNote;
    if (harvestDate != null) {
      map['harvest_date'] = _isoDate(harvestDate!);
    }

    if (categoryId != null) {
      map['category_id'] = categoryId;
    }
    if (sellerId != null) {
      map['seller_id'] = sellerId;
    }

    if (latitude != null) {
      map['latitude'] = latitude!.toStringAsFixed(6);
    }
    if (longitude != null) {
      map['longitude'] = longitude!.toStringAsFixed(6);
    }
    if (barangay.isNotEmpty) map['barangay'] = barangay;
    if (city.isNotEmpty) map['city'] = city;
    if (province.isNotEmpty) map['province'] = province;
    if (locationName.isNotEmpty) map['location_name'] = locationName;
    // Sent only when the seller actually set a town; the server derives it
    // from the coordinates otherwise.
    if (district.isNotEmpty) map['district'] = district;
    if (municipality.isNotEmpty) map['municipality'] = municipality;

    // Bagsak Presyo — only included when feature is enabled
    if (isBagsakPresyo) {
      map['is_bagsak_presyo'] = isBagsakPresyo;
      map['bagsak_is_active'] = bagsakIsActive;
      if (originalPrice != null) map['original_price'] = originalPrice!.toStringAsFixed(2);
      if (bagsakPrice != null) map['bagsak_price'] = bagsakPrice!.toStringAsFixed(2);
      if (bagsakQuantity != null) map['bagsak_quantity'] = bagsakQuantity!.toStringAsFixed(2);
      if (bagsakReason.isNotEmpty) map['bagsak_reason'] = bagsakReason;
      if (bagsakExpiresAt != null) map['bagsak_expires_at'] = bagsakExpiresAt!.toUtc().toIso8601String();
    }

    return map;
  }

  /// A calendar date as the API's DateField expects it (yyyy-mm-dd).
  static String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Product copyWith({
    int? id,
    String? name,
    String? sellerName,
    int? sellerId,
    String? sellerLocation,
    String? sellerRating,
    String? sellerImage,
    List<ProductVariant>? variants,
    List<ProductImage>? images,
    bool? sellerDeliveryEnabled,
    String? sellerPhone,
    String? sellerAddress,
    GeoPoint? sellerLocationPoint,
    String? category,
    int? categoryId,
    String? image,
    double? price,
    double? quantity,
    String? unit,
    String? description,
    bool? isAvailable,
    DateTime? harvestDate,
    String? conditionNote,
    bool? availableForDelivery,
    DateTime? createdAt,
    DateTime? updatedAt,
    double? latitude,
    double? longitude,
    String? barangay,
    String? city,
    String? province,
    String? locationName,
    String? district,
    String? municipality,
    double? distanceKm,
    String? distanceTier,
    String? relevanceLabel,
    int? viewCount,
    int? orderCount,
    // Bagsak Presyo
    bool? isBagsakPresyo,
    bool? bagsakIsActive,
    double? originalPrice,
    double? bagsakPrice,
    double? bagsakDiscountPercentage,
    String? bagsakReason,
    double? bagsakQuantity,
    DateTime? bagsakStartedAt,
    DateTime? bagsakExpiresAt,
    bool? isBagsakCurrentlyActive,
    double? effectivePrice,
    double? bagsakSavingsAmount,
    String? freshnessStatus,
    bool? aiVerified,
    bool? aiVerificationActive,
    int? freshnessScore,
    double? aiConfidence,
    DateTime? aiVerifiedAt,
    DateTime? aiVerificationExpiresAt,
    bool? freshnessScanned,
    int? freshnessPercentage,
    String? freshnessLabel,
    String? freshnessLevel,
    DateTime? freshnessScannedAt,
    DateTime? freshnessScanExpiresAt,
  }) {
    return Product(
      id: id ?? this.id,
      name: name ?? this.name,
      sellerName: sellerName ?? this.sellerName,
      sellerId: sellerId ?? this.sellerId,
      sellerLocation: sellerLocation ?? this.sellerLocation,
      sellerRating: sellerRating ?? this.sellerRating,
      sellerImage: sellerImage ?? this.sellerImage,
      variants: variants ?? this.variants,
      images: images ?? this.images,
      sellerDeliveryEnabled: sellerDeliveryEnabled ?? this.sellerDeliveryEnabled,
      sellerPhone: sellerPhone ?? this.sellerPhone,
      sellerAddress: sellerAddress ?? this.sellerAddress,
      sellerLocationPoint: sellerLocationPoint ?? this.sellerLocationPoint,
      category: category ?? this.category,
      categoryId: categoryId ?? this.categoryId,
      image: image ?? this.image,
      price: price ?? this.price,
      quantity: quantity ?? this.quantity,
      unit: unit ?? this.unit,
      description: description ?? this.description,
      isAvailable: isAvailable ?? this.isAvailable,
      harvestDate: harvestDate ?? this.harvestDate,
      conditionNote: conditionNote ?? this.conditionNote,
      availableForDelivery: availableForDelivery ?? this.availableForDelivery,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      barangay: barangay ?? this.barangay,
      city: city ?? this.city,
      province: province ?? this.province,
      locationName: locationName ?? this.locationName,
      district: district ?? this.district,
      municipality: municipality ?? this.municipality,
      distanceKm: distanceKm ?? this.distanceKm,
      distanceTier: distanceTier ?? this.distanceTier,
      relevanceLabel: relevanceLabel ?? this.relevanceLabel,
      viewCount: viewCount ?? this.viewCount,
      orderCount: orderCount ?? this.orderCount,
      // Bagsak Presyo
      isBagsakPresyo: isBagsakPresyo ?? this.isBagsakPresyo,
      bagsakIsActive: bagsakIsActive ?? this.bagsakIsActive,
      originalPrice: originalPrice ?? this.originalPrice,
      bagsakPrice: bagsakPrice ?? this.bagsakPrice,
      bagsakDiscountPercentage: bagsakDiscountPercentage ?? this.bagsakDiscountPercentage,
      bagsakReason: bagsakReason ?? this.bagsakReason,
      bagsakQuantity: bagsakQuantity ?? this.bagsakQuantity,
      bagsakStartedAt: bagsakStartedAt ?? this.bagsakStartedAt,
      bagsakExpiresAt: bagsakExpiresAt ?? this.bagsakExpiresAt,
      isBagsakCurrentlyActive: isBagsakCurrentlyActive ?? this.isBagsakCurrentlyActive,
      effectivePrice: effectivePrice ?? this.effectivePrice,
      bagsakSavingsAmount: bagsakSavingsAmount ?? this.bagsakSavingsAmount,
      freshnessStatus: freshnessStatus ?? this.freshnessStatus,
      aiVerified: aiVerified ?? this.aiVerified,
      aiVerificationActive: aiVerificationActive ?? this.aiVerificationActive,
      freshnessScore: freshnessScore ?? this.freshnessScore,
      aiConfidence: aiConfidence ?? this.aiConfidence,
      aiVerifiedAt: aiVerifiedAt ?? this.aiVerifiedAt,
      aiVerificationExpiresAt: aiVerificationExpiresAt ?? this.aiVerificationExpiresAt,
      freshnessScanned: freshnessScanned ?? this.freshnessScanned,
      freshnessPercentage: freshnessPercentage ?? this.freshnessPercentage,
      freshnessLabel: freshnessLabel ?? this.freshnessLabel,
      freshnessLevel: freshnessLevel ?? this.freshnessLevel,
      freshnessScannedAt: freshnessScannedAt ?? this.freshnessScannedAt,
      freshnessScanExpiresAt: freshnessScanExpiresAt ?? this.freshnessScanExpiresAt,
      isNewHarvest: isNewHarvest,
      isPreorder: isPreorder,
      expectedHarvestDate: expectedHarvestDate,
      preorderQuantity: preorderQuantity,
      bulkPrices: bulkPrices,
      isFeatured: isFeatured,
      isPromoted: isPromoted,
      sellerIsVerified: sellerIsVerified,
      sellerDeliverySchedule: sellerDeliverySchedule,
      isOverPlanLimit: isOverPlanLimit,
      scheduledSale: scheduledSale,
      pricingRule: pricingRule,
      commodityCode: commodityCode,
      freshnessFact: freshnessFact,
      harvestedAt: harvestedAt,
      caughtAt: caughtAt,
    );
  }

  /// `commodity` may arrive as a code string or as {code: ...}.
  static String? _commodityCode(dynamic value) {
    if (value == null) return null;
    if (value is Map) return value['code']?.toString();
    // A bare number is the row id, not the catalogue code.
    if (value is num) return null;
    final text = value.toString();
    return text.isEmpty || int.tryParse(text) != null ? null : text;
  }

  Product copy() => copyWith();
}
