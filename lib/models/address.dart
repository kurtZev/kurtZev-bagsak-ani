import 'geo_point.dart';

class Address {
  final String id;
  final String fullName;
  final String phone;
  final String province;
  final String city;
  final String barangay;
  final String street;
  final String postalCode;

  /// Map pin saved with this address, when the buyer picked one. Null for
  /// addresses created before the map feature.
  final GeoPoint? location;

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
    this.location,
    this.isDefault = false,
    this.createdAt,
    this.updatedAt,
  }) : province = province ?? region ?? '';

  // Compatibility getter with existing Flutter screens using `region`
  String get region => province;

  /// The address saved on an order at checkout. Same parts as
  /// [displayAddress], so an empty part is never stored as ", , ,".
  String get formattedAddress => displayAddress;

  /// Address for display: only the parts that are filled in, so an order that
  /// carries just a street never reads "Purok 5, , , ,".
  String get displayAddress => [
        street,
        barangay,
        city,
        '$province $postalCode'.trim(),
      ].map((part) => part.trim()).where((part) => part.isNotEmpty).join(', ');

  /// Drops the empty segments from an address string already stored on an
  /// order, so older orders saved as ", , , ," show as empty instead.
  static String cleanText(String? text) => (text ?? '')
      .split(',')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .join(', ');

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
      location: GeoPoint.tryParse(json['latitude'], json['longitude']),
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
      if (location != null) 'latitude': location!.latitude.toStringAsFixed(6),
      if (location != null) 'longitude': location!.longitude.toStringAsFixed(6),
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
    GeoPoint? location,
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
      location: location ?? this.location,
      isDefault: isDefault ?? this.isDefault,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
