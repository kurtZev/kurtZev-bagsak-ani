class Product {
  final int id;
  final String name;
  final String sellerName;
  final int? sellerId;
  final String sellerLocation;
  final String sellerRating;
  final String sellerImage;
  final String category;
  final int? categoryId;
  final String? image;
  final double price;
  final double quantity;
  final String? unit;
  final String description;
  final bool isAvailable;
  final DateTime? harvestDate;
  final bool availableForDelivery;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Product({
    dynamic id = 0,
    required this.name,
    String? seller,
    String? sellerName,
    this.sellerId,
    this.sellerLocation = '',
    this.sellerRating = '4.9',
    this.sellerImage = '',
    this.category = 'Vegetables',
    this.categoryId,
    String? image,
    String? imageUrl,
    double? price,
    double? pricePerUnit,
    double? quantity,
    dynamic stockQty,
    this.unit = 'kg',
    this.description = '',
    bool? isAvailable,
    bool? isActive,
    this.harvestDate,
    this.availableForDelivery = true,
    this.createdAt,
    this.updatedAt,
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
  String get stock => '${quantity.toStringAsFixed(0)} ${unit ?? 'kg'} in stock';

  factory Product.fromJson(Map<String, dynamic> json) {
    // Parse seller info if nested object or string
    int? sId;
    String sName = '';
    String sLoc = '';
    String sRating = '4.9';
    String sImg = '';

    if (json['seller'] is Map<String, dynamic>) {
      final sellerMap = json['seller'] as Map<String, dynamic>;
      sId = sellerMap['id'] is int ? sellerMap['id'] : int.tryParse(sellerMap['id']?.toString() ?? '');
      sName = sellerMap['shop_name']?.toString() ?? sellerMap['name']?.toString() ?? '';
      sLoc = sellerMap['address']?.toString() ?? '';
      sImg = sellerMap['shop_image']?.toString() ?? '';
    } else if (json['seller'] != null) {
      sName = json['seller'].toString();
    }

    if (json['seller_id'] != null) {
      sId = json['seller_id'] is int ? json['seller_id'] : int.tryParse(json['seller_id'].toString());
    }

    // Parse category info if nested object or string
    int? cId;
    String cName = 'Vegetables';
    if (json['category'] is Map<String, dynamic>) {
      final catMap = json['category'] as Map<String, dynamic>;
      cId = catMap['id'] is int ? catMap['id'] : int.tryParse(catMap['id']?.toString() ?? '');
      cName = catMap['name']?.toString() ?? 'Vegetables';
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

    return Product(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      name: json['name']?.toString() ?? '',
      sellerName: sName,
      sellerId: sId,
      sellerLocation: sLoc,
      sellerRating: sRating,
      sellerImage: sImg,
      category: cName,
      categoryId: cId,
      image: json['image']?.toString() ?? json['image_url']?.toString(),
      price: parsedPrice,
      quantity: parsedQuantity,
      unit: json['unit']?.toString() ?? 'kg',
      description: json['description']?.toString() ?? '',
      isAvailable: json['is_available'] as bool? ?? json['is_active'] as bool? ?? true,
      createdAt: parsedCreatedAt,
      updatedAt: parsedUpdatedAt,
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
    };

    if (categoryId != null) {
      map['category_id'] = categoryId;
    }
    if (sellerId != null) {
      map['seller_id'] = sellerId;
    }

    return map;
  }

  Product copyWith({
    int? id,
    String? name,
    String? sellerName,
    int? sellerId,
    String? sellerLocation,
    String? sellerRating,
    String? sellerImage,
    String? category,
    int? categoryId,
    String? image,
    double? price,
    double? quantity,
    String? unit,
    String? description,
    bool? isAvailable,
    DateTime? harvestDate,
    bool? availableForDelivery,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Product(
      id: id ?? this.id,
      name: name ?? this.name,
      sellerName: sellerName ?? this.sellerName,
      sellerId: sellerId ?? this.sellerId,
      sellerLocation: sellerLocation ?? this.sellerLocation,
      sellerRating: sellerRating ?? this.sellerRating,
      sellerImage: sellerImage ?? this.sellerImage,
      category: category ?? this.category,
      categoryId: categoryId ?? this.categoryId,
      image: image ?? this.image,
      price: price ?? this.price,
      quantity: quantity ?? this.quantity,
      unit: unit ?? this.unit,
      description: description ?? this.description,
      isAvailable: isAvailable ?? this.isAvailable,
      harvestDate: harvestDate ?? this.harvestDate,
      availableForDelivery: availableForDelivery ?? this.availableForDelivery,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Product copy() => copyWith();
}
