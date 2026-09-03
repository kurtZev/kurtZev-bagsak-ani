import '../models/order.dart';
import 'api_service.dart';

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
        return _orders;
      } else if (response is Map && response['results'] is List) {
        final fetched = (response['results'] as List)
            .map((item) => Order.fromJson(item as Map<String, dynamic>))
            .toList();

        _orders.clear();
        _orders.addAll(fetched);
        return _orders;
      }
    } catch (_) {
      // Return local cache on network failure
    }
    return _orders;
  }

  /// POST /api/orders/
  /// Places an order in the live Django database.
  Future<Order> createOrder(Order order) async {
    addOrder(order);

    try {
      final response = await _api.post('/api/orders/', body: order.toJson());
      if (response is Map<String, dynamic> && response['order'] != null) {
        final savedOrder = Order.fromJson(response['order'] as Map<String, dynamic>);
        addOrder(savedOrder);
        return savedOrder;
      }
    } catch (_) {
      // Return locally queued order if backend unreachable
    }
    return order;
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
}

/// Shared order service used throughout the app.
final OrderService orderService = OrderService();
