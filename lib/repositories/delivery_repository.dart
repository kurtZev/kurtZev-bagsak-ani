import '../services/api_service.dart';

/// Who BagsakAni Delivery sends: the farmer (own-vehicle seat), a SmartPath
/// Women group's rider, or a BagsakAni Delivery rider.
class DeliveredBy {
  const DeliveredBy({required this.kind, this.name = ''});
  final String kind; // farmer | group | rider
  final String name;

  static DeliveredBy? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return DeliveredBy(kind: '${raw['kind'] ?? 'rider'}', name: '${raw['name'] ?? ''}');
  }
}

class DeliverySlot {
  const DeliverySlot({required this.from, this.label = ''});
  final String from;
  final String label;
}

/// One farm's ways to reach the buyer (POST /api/market/delivery-options/).
/// Every delivery has a price above zero; only pick up is free.
class FarmDeliveryOptions {
  FarmDeliveryOptions({
    required this.sellerId,
    required this.shopName,
    this.asapFee,
    this.dayFee,
    this.slots = const [],
    this.deliveredBy,
    this.farmerFee,
    this.reason = '',
  });

  final int sellerId;
  final String shopName;

  /// "As soon as possible" price, null when there is no delivery.
  final double? asapFee;

  /// "Delivery day" price (cheaper), null when the area has none open.
  final double? dayFee;
  final List<DeliverySlot> slots;
  final DeliveredBy? deliveredBy;

  /// Only when BagsakAni Delivery is not connected: the farmer's own price.
  final double? farmerFee;
  final String reason;

  bool get canDeliver => asapFee != null || farmerFee != null;

  static double? _money(Object? v) {
    final d = double.tryParse('${v ?? ''}');
    return (d == null || d <= 0) ? null : d;
  }

  factory FarmDeliveryOptions.fromJson(Map<String, dynamic> j) {
    final opts = Map<String, dynamic>.from((j['options'] as Map?) ?? const {});
    final deliver = Map<String, dynamic>.from((opts['deliver'] as Map?) ?? const {});
    final farmer = Map<String, dynamic>.from((opts['farmer'] as Map?) ?? const {});
    final ok = deliver['available'] == true;
    final day = ok && deliver['day'] is Map ? Map<String, dynamic>.from(deliver['day'] as Map) : null;
    return FarmDeliveryOptions(
      sellerId: int.tryParse('${j['seller_id']}') ?? 0,
      shopName: '${j['shop_name'] ?? ''}',
      asapFee: ok ? _money(deliver['fee']) : null,
      dayFee: day == null ? null : _money(day['fee']),
      slots: day == null
          ? const []
          : [
              for (final s in (day['slots'] as List? ?? const []))
                if (s is Map && s['from'] != null) DeliverySlot(from: '${s['from']}', label: '${s['label'] ?? ''}'),
            ],
      deliveredBy: ok ? DeliveredBy.fromJson(deliver['delivered_by']) : null,
      farmerFee: farmer['available'] == true ? _money(farmer['fee']) : null,
      reason: '${deliver['reason'] ?? farmer['reason'] ?? ''}',
    );
  }
}

/// A farm's delivery as the order now has it (OrderSerializer.delivery_farms).
class OrderFarmDelivery {
  OrderFarmDelivery(this.raw);
  final Map<String, dynamic> raw;

  int get sellerId => int.tryParse('${raw['seller_id']}') ?? 0;
  String get shopName => '${raw['shop_name'] ?? ''}';
  String get method => '${raw['method'] ?? 'pickup'}';

  /// booking | waiting | confirmed | released | pickup | legacy
  String get state => '${raw['state'] ?? 'legacy'}';
  double get fee => double.tryParse('${raw['fee'] ?? ''}') ?? 0;
  DeliveredBy? get deliveredBy => DeliveredBy.fromJson(raw['delivered_by']);
  DateTime? get windowFrom => DateTime.tryParse('${raw['window_from'] ?? ''}')?.toLocal();
  DateTime? get windowTo => DateTime.tryParse('${raw['window_to'] ?? ''}')?.toLocal();
  String get riderName => '${raw['rider_name'] ?? ''}';
  String get note => '${raw['note'] ?? ''}';
  bool get wasDelivery => raw['was_method'] != null;

  /// After release: the job's status in Delivery (accepted, at_pickup, picked_up, delivered...).
  String get bookingStatus => '${raw['booking_status'] ?? ''}';

  /// The hand-over code the rider asks for (buyer only), or a ready text
  /// to send it to the person who receives an order made for someone else.
  String get pin => '${raw['pin'] ?? ''}';
  String get pinFor => '${raw['pin_for'] ?? ''}';
  String get pinSmsLink => '${raw['pin_sms_link'] ?? ''}';
  String get recipientName => '${raw['recipient_name'] ?? ''}';

  bool get isDelivery => method == 'farmer' || method == 'rider';

  /// She may still choose "I'll pick it up" (before she pays).
  bool get canSwitchToPickup => isDelivery && const ['booking', 'waiting', 'confirmed'].contains(state);
}

class DeliveryRepository {
  DeliveryRepository({ApiService? api}) : _api = api;
  final ApiService? _api;
  ApiService get _a => _api ?? ApiService();

  /// Each farm's options for these lines and this pin. Null when it cannot be read.
  Future<List<FarmDeliveryOptions>?> options(List<Map<String, dynamic>> items, double lat, double lng) async {
    try {
      final r = await _a.post('/api/market/delivery-options/', body: {
        'items': items,
        'lat': lat.toStringAsFixed(6),
        'lng': lng.toStringAsFixed(6),
      });
      if (r is! Map || r['farms'] is! List) return null;
      return [
        for (final f in r['farms'] as List)
          if (f is Map) FarmDeliveryOptions.fromJson(Map<String, dynamic>.from(f)),
      ];
    } catch (_) {
      return null;
    }
  }

  /// GET /api/orders/`id`/ as raw JSON (for the confirm-first fields).
  Future<Map<String, dynamic>?> order(String orderId) async {
    try {
      final r = await _a.get('/api/orders/$orderId/');
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } catch (_) {
      return null;
    }
  }

  /// "I'll pick it up at the farm instead" (before she pays).
  Future<void> pickupInstead(String orderId, int sellerId) async {
    await _a.post('/api/delivery/orders/$orderId/pickup-instead/', body: {'seller_id': sellerId});
  }

  /// Opens (or reopens) the payment of an order that may be paid now.
  Future<Map<String, dynamic>> checkout(String orderId) async {
    final r = await _a.post('/api/payments/orders/$orderId/checkout/', body: const {});
    return Map<String, dynamic>.from((r as Map)['payment'] as Map);
  }

  /// GET /api/delivery/my-deliveries-link/ -> {available, has_seat, to_accept}
  Future<Map<String, dynamic>?> myDeliveries() async {
    try {
      final r = await _a.get('/api/delivery/my-deliveries-link/');
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } catch (_) {
      return null;
    }
  }

  /// The farmer's invite code for the BagsakAni Rider app (own-vehicle seat only).
  Future<String?> riderCode() async {
    try {
      final r = await _a.post('/api/delivery/rider-invite/', body: const {});
      final code = r is Map ? '${r['code'] ?? ''}' : '';
      return code.isEmpty ? null : code;
    } catch (_) {
      return null;
    }
  }

  /// A one-time sign-in link to the BagsakAni Delivery website.
  Future<String?> myDeliveriesLink() async {
    try {
      final r = await _a.post('/api/delivery/my-deliveries-link/', body: const {});
      final url = r is Map ? '${r['url'] ?? ''}' : '';
      return url.startsWith('http') ? url : null;
    } catch (_) {
      return null;
    }
  }
}

final DeliveryRepository deliveryRepository = DeliveryRepository();
