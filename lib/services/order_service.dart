import 'dart:typed_data';
import '../models/cart_item.dart';
import '../models/geo_point.dart';
import '../models/order.dart';
import '../widgets/price_change_dialog.dart';
import 'api_service.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// How the buyer physically receives the goods. Kept separate from the payment
/// method — a COD order can be met up, picked up, or delivered.
class TransactionMethod {
  static const String meetUp = 'MEET_UP';
  static const String pickup = 'PICKUP';
  static const String delivery = 'DELIVERY';

  static String label(String value) {
    switch (value) {
      case meetUp:
        return l10n.meetUpWithSeller;
      case pickup:
        return l10n.storePickup;
      case delivery:
        return l10n.delivery;
      default:
        return value;
    }
  }
}

/// Payment methods at checkout: cash, or pay to account (ONLINE) when the
/// server offers it (GET /api/payments/methods/).
class PaymentMethod {
  static const String cod = 'COD';
  static const String online = 'ONLINE';

  static String label(String value) {
    switch (value) {
      case cod:
        return 'Cash on Delivery';
      case online:
        return 'Pay to account';
      default:
        return value;
    }
  }
}

class OrderService {
  static final OrderService _instance = OrderService._internal();
  factory OrderService() => _instance;
  OrderService._internal();

  final ApiService _api = ApiService();
  final List<Order> _orders = [];

  List<Order> get orders => List.unmodifiable(_orders);

  /// Adds a new order to local memory (and prepends to top).
  void addOrder(Order order) {
    _orders.removeWhere((o) => o.id == order.id);
    _orders.insert(0, order);
  }

  /// Returns the newest order, or null if there are no orders.
  Order? get latestOrder {
    if (_orders.isEmpty) {
      return null;
    }
    return _orders.first;
  }

  /// Finds an order by its ID.
  Order? getOrderById(String id) {
    try {
      return _orders.firstWhere((order) => order.id == id || order.orderNumber == id);
    } catch (_) {
      return null;
    }
  }

  /// Removes all orders in local memory.
  void clearOrders() {
    _orders.clear();
  }

  /// GET /api/orders/
  /// Fetches the buyer's live order history from Django backend.
  /// The error from the last [fetchOrders] that failed, cleared by the next
  /// one that works. Screens use it so a failed load never reads as
  /// "no orders".
  Object? lastFetchError;

  Future<List<Order>> fetchOrders({String? status}) async {
    try {
      final queryParams = <String, dynamic>{};
      if (status != null && status.isNotEmpty) {
        queryParams['status'] = status;
      }

      final response = await _api.get('/api/orders/', queryParams: queryParams);
      if (response is List) {
        final fetched = response
            .map((item) => Order.fromJson(item as Map<String, dynamic>))
            .toList();

        _orders.clear();
        _orders.addAll(fetched);
        lastFetchError = null;
        return _orders;
      } else if (response is Map && response['results'] is List) {
        final fetched = (response['results'] as List)
            .map((item) => Order.fromJson(item as Map<String, dynamic>))
            .toList();

        _orders.clear();
        _orders.addAll(fetched);
        lastFetchError = null;
        return _orders;
      }
    } catch (e) {
      // Return local cache on network failure, and remember why.
      lastFetchError = e;
    }
    return _orders;
  }

  /// POST /api/orders/
  ///
  /// Places the order in the live Django database. Only identifiers and
  /// quantities are sent — prices, sellers and stock are resolved server-side.
  ///
  /// Throws [ApiException] when the backend rejects the order, so the UI never
  /// reports success for an order that was not actually created.
  /// Price drops reported by the server on the most recent [placeOrder] call.
  List<PriceChangeLine> lastPriceSavings = const [];

  /// The `payment` block of the most recent [placeOrder] (pay to account), or null.
  Map<String, dynamic>? lastPayment;

  Future<Order> placeOrder({
    required List<CartItem> items,
    required String transactionMethod,
    String paymentMethod = PaymentMethod.cod,
    String recipientName = '',
    String recipientPhone = '',
    String deliveryAddress = '',
    String deliveryNotes = '',
    String meetupDetails = '',
    ResolvedLocation? deliveryLocation,
    Map<String, String>? seenUnitPrices,
    bool reviewed = false,
    Map<String, String>? farmDelivery,
    Map<String, String>? farmSlot,
  }) async {
    if (items.isEmpty) {
      throw ApiException(l10n.yourOrderMustContainAtLeast);
    }

    final body = <String, dynamic>{
      'payment_method': paymentMethod,
      'transaction_method': transactionMethod,
      'reviewed': reviewed,
      'items': items.map((item) {
        final key = '${item.product.id}:${item.variant?.id ?? ''}';
        final seen = seenUnitPrices?[key];
        return {
          'product_id': item.product.id,
          if (item.variant != null) 'variant_id': item.variant!.id,
          'quantity': item.quantity,
          'seen_unit_price': ?seen,
        };
      }).toList(),
    };

    // Per farm: pick up (free) or deliver at BagsakAni Delivery's price.
    if (farmDelivery != null && farmDelivery.isNotEmpty) {
      body['farm_delivery'] = farmDelivery;
      if (farmSlot != null && farmSlot.isNotEmpty) body['farm_slot'] = farmSlot;
    }

    // Delivery details are only meaningful for delivery orders.
    if (transactionMethod == TransactionMethod.delivery) {
      body['recipient_name'] = recipientName;
      body['recipient_phone'] = recipientPhone;
      body['delivery_address'] = deliveryAddress;
      body['delivery_notes'] = deliveryNotes;

      // The exact drop-off pin. The backend rejects a delivery order without
      // it, so the checkout screen blocks before we ever get here.
      if (deliveryLocation != null) {
        body['delivery_latitude'] =
            deliveryLocation.latitude.toStringAsFixed(6);
        body['delivery_longitude'] =
            deliveryLocation.longitude.toStringAsFixed(6);
      }
    } else if (transactionMethod == TransactionMethod.meetUp &&
        meetupDetails.trim().isNotEmpty) {
      body['meetup_details'] = meetupDetails.trim();
    }

    final response = await _api.post('/api/orders/', body: body);

    if (response is Map<String, dynamic> && response['order'] != null) {
      lastPriceSavings = PriceChangeLine.fromJsonList(response['price_savings']);
      lastPayment = response['payment'] is Map ? Map<String, dynamic>.from(response['payment'] as Map) : null;
      final savedOrder = Order.fromJson(response['order'] as Map<String, dynamic>);
      addOrder(savedOrder);
      return savedOrder;
    }

    throw ApiException(l10n.theServerDidNotConfirmYour);
  }

  /// GET /api/orders/{id}/delivery-location/
  ///
  /// Readable by the buyer and by the sellers fulfilling the order. Returns
  /// null when the order has no pin — orders placed before this feature, and
  /// meet-up / pickup orders, legitimately have none.
  Future<OrderDeliveryLocation?> fetchDeliveryLocation(String orderId) async {
    final response = await _api.get('/api/orders/$orderId/delivery-location/');
    if (response is Map<String, dynamic>) {
      return OrderDeliveryLocation.fromJson(response);
    }
    return null;
  }

  /// PATCH /api/orders/{id}/delivery-location/
  ///
  /// Only the buyer who placed the order may move their own pin, and only
  /// while the order has not been completed or cancelled.
  Future<OrderDeliveryLocation> updateDeliveryLocation({
    required String orderId,
    required ResolvedLocation location,
    String? instructions,
  }) async {
    final body = <String, dynamic>{
      'delivery_address': location.displayLabel,
      'delivery_latitude': location.latitude.toStringAsFixed(6),
      'delivery_longitude': location.longitude.toStringAsFixed(6),
    };
    // Omitted entirely when the caller is not changing the instructions.
    if (instructions != null) {
      body['delivery_instructions'] = instructions;
    }

    final response = await _api.patch(
      '/api/orders/$orderId/delivery-location/',
      body: body,
    );

    if (response is Map<String, dynamic> &&
        response['delivery_location'] is Map<String, dynamic>) {
      return OrderDeliveryLocation.fromJson(
        response['delivery_location'] as Map<String, dynamic>,
      );
    }

    throw ApiException(
      l10n.theServerDidNotConfirmYour2,
    );
  }

  /// GET /api/orders/{id}/ — the order as stored right now.
  Future<Order> fetchOrder(String orderId) async {
    final response = await _api.get('/api/orders/$orderId/');
    if (response is Map<String, dynamic>) {
      final order = Order.fromJson(response);
      _replaceCached(order);
      return order;
    }
    throw ApiException(l10n.couldNotLoadThisOrderPlease);
  }

  /// POST /api/orders/{id}/cancel/
  ///
  /// The server re-checks the status: if the seller already shipped, it
  /// refuses and this throws an [OrderActionException] carrying the order as
  /// it now is.
  Future<Order> cancelOrder(String orderId) =>
      _orderAction('/api/orders/$orderId/cancel/');

  /// POST /api/orders/{id}/receive/ — the buyer confirms a shipped order
  /// arrived, which completes it.
  Future<Order> receiveOrder(String orderId) =>
      _orderAction('/api/orders/$orderId/receive/');

  /// PATCH /api/orders/{id}/meetup/ — the agreed meeting place of a meet-up
  /// order. Allowed for the buyer and the sellers fulfilling the order.
  Future<String> updateMeetupDetails(String orderId, String meetupDetails) async {
    try {
      final response = await _api.patch(
        '/api/orders/$orderId/meetup/',
        body: {'meetup_details': meetupDetails.trim()},
      );
      if (response is Map<String, dynamic> && response['order'] is Map<String, dynamic>) {
        final order = Order.fromJson(response['order'] as Map<String, dynamic>);
        _replaceCached(order);
        return order.meetupDetails;
      }
    } on ApiException catch (e) {
      throw ApiException(_errorText(e), statusCode: e.statusCode, data: e.data);
    }
    throw ApiException(l10n.theServerDidNotConfirmThe);
  }

  Future<Order> _orderAction(String endpoint) async {
    try {
      final response = await _api.post(endpoint);
      if (response is Map<String, dynamic> && response['order'] is Map<String, dynamic>) {
        final order = Order.fromJson(response['order'] as Map<String, dynamic>);
        _replaceCached(order);
        return order;
      }
    } on ApiException catch (e) {
      final data = e.data;
      final current = data is Map<String, dynamic> && data['order'] is Map<String, dynamic>
          ? Order.fromJson(data['order'] as Map<String, dynamic>)
          : null;
      if (current != null) _replaceCached(current);
      throw OrderActionException(_errorText(e), current);
    }
    throw ApiException(l10n.theServerDidNotConfirmThis);
  }

  /// The backend's own sentence from an `{"error": ...}` body.
  static String _errorText(ApiException e) {
    final data = e.data;
    if (data is Map && data['error'] != null) return data['error'].toString();
    if (data is Map && data['meetup_details'] is List &&
        (data['meetup_details'] as List).isNotEmpty) {
      return (data['meetup_details'] as List).first.toString();
    }
    return e.message;
  }

  void _replaceCached(Order order) {
    final index = _orders.indexWhere((o) => o.id == order.id);
    if (index >= 0) _orders[index] = order;
  }

  /// GET /api/orders/seller/
  /// Fetches orders received by the logged-in seller.
  Future<List<Order>> fetchSellerOrders({String? status}) async {
    try {
      final queryParams = <String, dynamic>{};
      if (status != null && status.isNotEmpty) {
        queryParams['status'] = status;
      }

      final response = await _api.get('/api/orders/seller/', queryParams: queryParams);
      if (response is List) {
        return response
            .map((item) => Order.fromJson(item as Map<String, dynamic>))
            .toList();
      } else if (response is Map && response['results'] is List) {
        return (response['results'] as List)
            .map((item) => Order.fromJson(item as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  /// PATCH /api/orders/seller/{id}/status/
  /// Allows a seller to update the status of an order.
  Future<bool> updateSellerOrderStatus(String orderId, String status) async {
    try {
      await _api.patch(
        '/api/orders/seller/$orderId/status/',
        body: {'status': status},
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// POST /api/orders/seller/{orderId}/items/{itemId}/weigh/
  /// Farmer enters actual scale weight + scale photo before pickup.
  Future<Order> weighOrderItem({
    required String orderId,
    required int itemId,
    required double actualWeight,
    required Uint8List scalePhotoBytes,
    String fileName = 'scale.jpg',
  }) async {
    final response = await _api.multipartRequest(
      method: 'POST',
      endpoint: '/api/orders/seller/$orderId/items/$itemId/weigh/',
      fields: {'actual_weight': actualWeight.toStringAsFixed(2)},
      fileField: 'scale_photo',
      fileBytes: scalePhotoBytes,
      fileName: fileName,
    );
    if (response is Map<String, dynamic> && response['order'] is Map<String, dynamic>) {
      final order = Order.fromJson(response['order'] as Map<String, dynamic>);
      _replaceCached(order);
      return order;
    }
    throw ApiException(l10n.theServerDidNotConfirmYour);
  }

  /// POST /api/orders/{orderId}/items/{itemId}/weight-response/
  /// Buyer approves or declines a higher actual scale weight.
  Future<Order> respondToWeightAdjustment({
    required String orderId,
    required int itemId,
    required bool approve,
  }) async {
    final response = await _api.post(
      '/api/orders/$orderId/items/$itemId/weight-response/',
      body: {'approve': approve},
    );
    if (response is Map<String, dynamic> && response['order'] is Map<String, dynamic>) {
      final order = Order.fromJson(response['order'] as Map<String, dynamic>);
      _replaceCached(order);
      return order;
    }
    throw ApiException(l10n.theServerDidNotConfirmYour);
  }
}

/// A buyer order action (cancel / receive) the server refused. [current] is
/// the order as the server has it now — e.g. already shipped — when known.
class OrderActionException implements Exception {
  final String message;
  final Order? current;

  OrderActionException(this.message, this.current);

  @override
  String toString() => message;
}

/// The drop-off point saved on one order, as returned by
/// `/api/orders/{id}/delivery-location/`.
class OrderDeliveryLocation {
  final ResolvedLocation? location;
  final String instructions;

  /// Straight-line farm-to-drop-off distance in km — never driving distance.
  final double? estimatedDistanceKm;

  const OrderDeliveryLocation({
    this.location,
    this.instructions = '',
    this.estimatedDistanceKm,
  });

  bool get hasLocation => location != null;

  factory OrderDeliveryLocation.fromJson(Map<String, dynamic> json) {
    return OrderDeliveryLocation(
      location: ResolvedLocation.tryParse(
        json['delivery_latitude'],
        json['delivery_longitude'],
        address: json['delivery_address']?.toString() ?? '',
      ),
      instructions: json['delivery_instructions']?.toString() ?? '',
      estimatedDistanceKm:
          GeoPoint.parseCoordinate(json['estimated_distance_km']),
    );
  }
}

/// Shared order service used throughout the app.
final OrderService orderService = OrderService();
