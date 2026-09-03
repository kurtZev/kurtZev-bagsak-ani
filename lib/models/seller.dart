class Seller {
  final int id;
  final String shopName;
  final String description;
  final String phone;
  final String address;
  final String? shopImage;
  final String rating;

  Seller({
    required this.id,
    required this.shopName,
    this.description = '',
    this.phone = '',
    this.address = '',
    this.shopImage,
    this.rating = '4.9',
  });

  factory Seller.fromJson(Map<String, dynamic> json) {
    return Seller(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id'].toString()) ?? 0,
      shopName: json['shop_name']?.toString() ?? json['name']?.toString() ?? 'Seller Shop',
      description: json['description']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      shopImage: json['shop_image']?.toString() ?? json['image']?.toString(),
      rating: json['rating']?.toString() ?? '4.9',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'shop_name': shopName,
      'description': description,
      'phone': phone,
      'address': address,
      'shop_image': shopImage,
    };
  }
}
