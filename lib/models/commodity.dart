/// One entry of the standard catalogue (GET /api/catalog/commodities/).
/// Listings, buyer needs and DA prices all point at a commodity [code], so
/// "kamatis", "Tomato" and "tomatoes" are the same thing everywhere.
class Commodity {
  final String code;

  /// CROPS, FISHERIES or LIVESTOCK.
  final String sector;

  /// e.g. vegetables, fruits, fish, poultry; picks the placeholder picture.
  final String group;
  final String nameEn;
  final String nameFil;

  /// Blank until a native speaker confirms it.
  final String nameHil;
  final String defaultUnit;
  final List<String> units;

  /// kg in one unit, e.g. {"sako": 50}.
  final Map<String, double> unitKg;
  final int shelfLifeHours;

  /// HARVEST_DATE, CATCH_TIME, LIVE_ANIMAL or PRODUCED_DATE.
  final String freshnessFact;

  /// OPEN, LIVE_ONLY or ACCREDITED_ONLY.
  final String saleRule;
  final bool needsColdChain;
  final List<String> substitutes;

  /// Asset key; the app looks for assets/commodities/<code>.png.
  final String picture;

  const Commodity({
    required this.code,
    required this.sector,
    required this.group,
    required this.nameEn,
    this.nameFil = '',
    this.nameHil = '',
    this.defaultUnit = 'kg',
    this.units = const ['kg'],
    this.unitKg = const {},
    this.shelfLifeHours = 72,
    this.freshnessFact = 'HARVEST_DATE',
    this.saleRule = 'OPEN',
    this.needsColdChain = false,
    this.substitutes = const [],
    this.picture = '',
  });

  static const String crops = 'CROPS';
  static const String fisheries = 'FISHERIES';
  static const String livestock = 'LIVESTOCK';

  factory Commodity.fromJson(Map<String, dynamic> json) {
    List<String> strings(dynamic v) => v is List ? v.map((e) => e.toString()).toList() : const [];
    final unitKg = <String, double>{};
    final rawKg = json['unit_kg'];
    if (rawKg is Map) {
      rawKg.forEach((k, v) {
        final d = double.tryParse(v.toString());
        if (d != null) unitKg[k.toString()] = d;
      });
    }
    final defaultUnit = (json['default_unit'] ?? 'kg').toString();
    final units = strings(json['units']);
    return Commodity(
      code: json['code'].toString(),
      sector: (json['sector'] ?? '').toString(),
      group: (json['group'] ?? '').toString(),
      nameEn: (json['name_en'] ?? json['code']).toString(),
      nameFil: (json['name_fil'] ?? '').toString(),
      nameHil: (json['name_hil'] ?? '').toString(),
      defaultUnit: defaultUnit,
      units: units.isEmpty ? [defaultUnit] : units,
      unitKg: unitKg,
      shelfLifeHours: int.tryParse('${json['shelf_life_hours']}') ?? 72,
      freshnessFact: (json['freshness_fact'] ?? 'HARVEST_DATE').toString(),
      saleRule: (json['sale_rule'] ?? 'OPEN').toString(),
      needsColdChain: json['needs_cold_chain'] == true,
      substitutes: strings(json['substitutes']),
      picture: (json['picture'] ?? '').toString(),
    );
  }

  /// The name in the app language: Hiligaynon falls back to Filipino, then
  /// English, when no confirmed name exists.
  String displayName(String languageCode) {
    if (languageCode == 'hil' && nameHil.isNotEmpty) return nameHil;
    if ((languageCode == 'fil' || languageCode == 'hil') && nameFil.isNotEmpty) return nameFil;
    return nameEn;
  }

  String get assetPath => 'assets/commodities/${picture.isNotEmpty ? picture : code}.png';
}
