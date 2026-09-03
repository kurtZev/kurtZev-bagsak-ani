class Address {
  final String id;
  final String fullName;
  final String phone;
  final String province;
  final String city;
  final String barangay;
  final String street;
  final String postalCode;
  bool isDefault;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  Address({
    required this.id,
    required this.fullName,
    required this.phone,
    String? province,
    String? region,
    required this.city,
    required this.barangay,
    required this.street,
    required this.postalCode,
    this.isDefault = false,
    this.createdAt,
    this.updatedAt,
  }) : province = province ?? region ?? '';

  // Compatibility getter with existing Flutter screens using `region`
  String get region => province;

  String get formattedAddress =>
      '$street, $barangay, $city, $province $postalCode'.trim();

  factory Address.fromJson(Map<String, dynamic> json) {
    return Address(
      id: json['id'] != null ? json['id'].toString() : '',
      fullName: json['full_name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      province: json['province']?.toString() ?? json['region']?.toString() ?? '',
      city: json['city']?.toString() ?? '',
      barangay: json['barangay']?.toString() ?? '',
      street: json['street']?.toString() ?? '',
      postalCode: json['postal_code']?.toString() ?? '',
      isDefault: json['is_default'] == true,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'full_name': fullName,
      'phone': phone,
      'province': province,
      'city': city,
      'barangay': barangay,
      'street': street,
      'postal_code': postalCode,
      'is_default': isDefault,
    };
  }

  Address copyWith({
    String? id,
    String? fullName,
    String? phone,
    String? province,
    String? city,
    String? barangay,
    String? street,
    String? postalCode,
    bool? isDefault,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Address(
      id: id ?? this.id,
      fullName: fullName ?? this.fullName,
      phone: phone ?? this.phone,
      province: province ?? this.province,
      city: city ?? this.city,
      barangay: barangay ?? this.barangay,
      street: street ?? this.street,
      postalCode: postalCode ?? this.postalCode,
      isDefault: isDefault ?? this.isDefault,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
