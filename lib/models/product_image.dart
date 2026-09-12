/// One photo in a product's gallery, mirroring the Django `ProductImage` model.
class ProductImage {
  final int id;
  final String image;
  final bool isPrimary;
  final int displayOrder;
  final DateTime? createdAt;

  const ProductImage({
    required this.id,
    required this.image,
    this.isPrimary = false,
    this.displayOrder = 0,
    this.createdAt,
  });

  factory ProductImage.fromJson(Map<String, dynamic> json) {
    return ProductImage(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      image: json['image']?.toString() ?? '',
      isPrimary: json['is_primary'] as bool? ?? false,
      displayOrder: json['display_order'] is int
          ? json['display_order']
          : int.tryParse(json['display_order']?.toString() ?? '') ?? 0,
      createdAt: json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null,
    );
  }
}
