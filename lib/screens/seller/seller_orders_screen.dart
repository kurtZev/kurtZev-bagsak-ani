import '../../models/geo_point.dart';
import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../widgets/safe_network_image.dart';
import 'seller_order_detail_screen.dart' as detail;
import 'package:bagsak_ani/widgets/app_snackbar.dart';

/// -----------------------------------------------------------------------
/// MODEL
/// -----------------------------------------------------------------------
enum OrderStatus { pending, preparing, completed }

class SellerOrder {
  final int? rawId;
  final String id;
  final String productName;
  final String buyerName;
  final double price;
  final int quantity;
  final DateTime? date;
  final OrderStatus status;
  final String? imageUrl;

  /// The order's own figures from the backend.
  final double total;
  final double shippingFee;
  final String paymentMethod;
  final String unit;

  /// The buyer's drop-off point and instructions, when this is a delivery
  /// order that was pinned on the map. Null otherwise.
  final GeoPoint? deliveryLocation;
  final String deliveryAddress;
  final String deliveryInstructions;
  final double? distanceKm;

  SellerOrder({
    this.rawId,
    required this.id,
    required this.productName,
    required this.buyerName,
    required this.price,
    required this.quantity,
    required this.date,
    required this.status,
    this.imageUrl,
    this.deliveryLocation,
    this.deliveryAddress = '',
    this.deliveryInstructions = '',
    this.distanceKm,
    this.total = 0,
    this.shippingFee = 0,
    this.paymentMethod = '',
    this.unit = '',
  });
}

/// -----------------------------------------------------------------------
/// SCREEN
/// -----------------------------------------------------------------------
class SellerOrdersScreen extends StatefulWidget {
  const SellerOrdersScreen({super.key});

  @override
  State<SellerOrdersScreen> createState() => _SellerOrdersScreenState();
}

class _SellerOrdersScreenState extends State<SellerOrdersScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  // Filled only from GET /api/orders/seller/.
  List<SellerOrder> _orders = [];

  bool _isLoading = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() => setState(() {}));
    _loadOrders();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final response = await apiService.get('/api/orders/seller/');
      if (response is List) {
        final List<SellerOrder> loaded = [];
        for (var item in response) {
          final itemsList = item['items'] as List?;
          String prodName = '';
          String? img;
          int qty = 0;
          String unit = '';
          double price = 0.0;
          final total = double.tryParse(item['total_amount']?.toString() ?? '') ?? 0.0;

          if (itemsList != null && itemsList.isNotEmpty) {
            final firstItem = itemsList.first;
            prodName = (firstItem['product_name'] ?? firstItem['name'] ?? '').toString();
            if (itemsList.length > 1) {
              prodName = '$prodName (+${itemsList.length - 1} more)';
            }
            unit = firstItem['unit']?.toString() ?? '';
            // `image_url` is what OrderItemSerializer emits; the other two are
            // only ever present on legacy payloads.
            img = (firstItem['image_url'] ??
                    firstItem['product_image'] ??
                    firstItem['image'])
                ?.toString();
            qty = (double.tryParse(firstItem['quantity']?.toString() ?? '') ?? 0).toInt();
            price = double.tryParse(firstItem['price']?.toString() ?? '') ?? 0.0;
          }

          final statusStr = item['status']?.toString().toUpperCase() ?? '';
          OrderStatus orderStatus = OrderStatus.pending;
          if (statusStr == 'PREPARING' || statusStr == 'TO_SHIP' || statusStr == 'TO_RECEIVE') {
            orderStatus = OrderStatus.preparing;
          } else if (statusStr == 'COMPLETED') {
            orderStatus = OrderStatus.completed;
          }

          // The buyer is the order's `user`; the recipient name is the
          // person the buyer entered at checkout.
          final userObj = item['user'];
          final buyerName = (userObj is Map
                  ? (userObj['name'] ?? userObj['email'])
                  : null) ??
              item['recipient_name'] ??
              '';
          final orderDate = DateTime.tryParse(item['created_at']?.toString() ?? '');

          loaded.add(SellerOrder(
            rawId: item['id'] is int ? item['id'] as int : int.tryParse(item['id']?.toString() ?? ''),
            id: (item['order_number'] ?? item['id'] ?? '').toString(),
            productName: prodName,
            buyerName: buyerName.toString(),
            total: total,
            shippingFee: double.tryParse(item['shipping_fee']?.toString() ?? '') ?? 0.0,
            paymentMethod: (item['payment_method_display'] ?? item['payment_method'] ?? '').toString(),
            unit: unit,
            price: price,
            quantity: qty,
            date: orderDate,
            status: orderStatus,
            imageUrl: img,
            deliveryLocation: GeoPoint.tryParse(
              item['delivery_latitude'],
              item['delivery_longitude'],
            ),
            deliveryAddress: item['delivery_address']?.toString() ?? '',
            deliveryInstructions:
                (item['delivery_instructions'] ?? item['delivery_notes'])
                        ?.toString() ??
                    '',
            distanceKm: GeoPoint.parseCoordinate(item['estimated_distance_km']),
          ));
        }

        if (mounted) {
          setState(() {
            _orders = loaded;
            _isLoading = false;
          });
        }
        return;
      }
    } catch (e) {
      debugPrint('Error loading seller orders: $e');
    }

    // Reached only when the request failed: say so, never keep stale rows.
    if (mounted) {
      setState(() {
        _isLoading = false;
        _loadError = 'Could not load orders.';
      });
    }
  }

  List<SellerOrder> get _filteredOrders {
    Iterable<SellerOrder> list = _orders;

    switch (_tabController.index) {
      case 1:
        list = list.where((o) => o.status == OrderStatus.pending);
        break;
      case 2:
        list = list.where((o) => o.status == OrderStatus.preparing);
        break;
      case 3:
        list = list.where((o) => o.status == OrderStatus.completed);
        break;
      case 0:
      default:
        break; // All
    }

    if (_searchQuery.trim().isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      list = list.where(
        (o) =>
            o.id.toLowerCase().contains(q) ||
            o.productName.toLowerCase().contains(q) ||
            o.buyerName.toLowerCase().contains(q),
      );
    }

    return list.toList();
  }

  Future<void> _acceptOrder(SellerOrder order, {bool closeDetail = false}) =>
      _updateStatus(order, 'TO_SHIP', 'Order accepted', closeDetail: closeDetail);

  Future<void> _shipOrder(SellerOrder order, {bool closeDetail = false}) =>
      _updateStatus(order, 'COMPLETED', 'Order completed', closeDetail: closeDetail);

  /// Saves the new status on the server, then reloads the list from it. The
  /// screen only changes after the server confirms — a failed request never
  /// shows the order as updated.
  Future<void> _updateStatus(
    SellerOrder order,
    String status,
    String doneMessage, {
    bool closeDetail = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    if (order.rawId == null) {
      messenger.showAppSnackBar(const SnackBar(
        content: Text('Could not update this order.'),
        backgroundColor: Color(0xFFC62828),
      ));
      return;
    }
    try {
      await apiService.patch(
        '/api/orders/seller/${order.rawId}/status/',
        body: {'status': status},
      );
    } catch (e) {
      debugPrint('Failed to patch order on server: $e');
      messenger.showAppSnackBar(const SnackBar(
        content: Text('Could not update the order. Please try again.'),
        backgroundColor: Color(0xFFC62828),
      ));
      return;
    }

    if (closeDetail && navigator.canPop()) navigator.pop();
    messenger.showAppSnackBar(SnackBar(content: Text(doneMessage)));
    await _loadOrders();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F7F5),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F7F5),
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF175B2A), size: 26),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Orders',
          style: TextStyle(
            color: Colors.black87,
            fontWeight: FontWeight.bold,
            fontSize: 20,
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _loadOrders,
        child: Column(
          children: [
            _buildTabBar(),
            const Divider(height: 1),
            _buildSearchBar(),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _loadError != null
                  ? _buildErrorState()
                  : _filteredOrders.isEmpty
                  ? _buildEmptyState()
                  : _buildOrdersList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBar() {
    const labels = ['All', 'Pending', 'Preparing', 'Completed'];
    return TabBar(
      controller: _tabController,
      isScrollable: false,
      indicatorColor: const Color(0xFF2E7D32),
      indicatorWeight: 3,
      labelColor: const Color(0xFF2E7D32),
      unselectedLabelColor: Colors.grey[600],
      labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
      unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15),
      tabs: labels.map((l) => Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text(l)))).toList(),
    );
  }

  Widget _buildErrorState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 40),
        const Icon(Icons.wifi_off_rounded, size: 56, color: Colors.orange),
        const SizedBox(height: 12),
        Text(
          _loadError!,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        Center(
          child: ElevatedButton.icon(
            onPressed: _loadOrders,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _searchQuery = value),
        style: const TextStyle(fontSize: 16),
        decoration: InputDecoration(
          hintText: 'Search orders',
          prefixIcon: const Icon(Icons.search, color: Color(0xFF175B2A), size: 26),
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide: BorderSide(color: Colors.grey.shade200),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide: BorderSide(color: Colors.grey.shade200),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final tabLabel = [
      'orders',
      'pending orders',
      'preparing orders',
      'completed orders',
    ][_tabController.index];

    return ListView(
      // ListView so pull-to-refresh still works with empty content
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.12),
        Icon(Icons.receipt_long_outlined, size: 80, color: Colors.grey[350]),
        const SizedBox(height: 20),
        Text(
          _searchQuery.isNotEmpty ? 'No results found' : 'No $tabLabel yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: Colors.grey[700],
          ),
        ),
      ],
    );
  }

  void _openOrderDetail(SellerOrder order) {
    detail.OrderStatus status = detail.OrderStatus.pending;
    if (order.status == OrderStatus.preparing) {
      status = detail.OrderStatus.preparing;
    } else if (order.status == OrderStatus.completed) {
      status = detail.OrderStatus.delivered;
    }

    final detailOrder = detail.SellerOrder(
      orderId: order.id,
      date: order.date,
      status: status,
      buyerName: order.buyerName,
      buyerAddress: order.deliveryAddress,
      deliveryLocation: order.deliveryLocation,
      deliveryAddress: order.deliveryAddress,
      deliveryInstructions: order.deliveryInstructions,
      sellerLocation: authProvider.sellerLocation,
      sellerAddress: authProvider.sellerAddress,
      distanceKm: order.distanceKm,
      items: [
        detail.OrderItem(
          name: order.productName,
          sellerName: authProvider.shopName,
          location: authProvider.sellerAddress,
          pricePerUnit: order.price,
          unit: order.unit,
          qty: order.quantity,
          imageUrl: order.imageUrl ?? '',
        ),
      ],
      // The order's real fee and payment method, as stored.
      deliveryFee: order.shippingFee,
      paymentMethod: order.paymentMethod,
      totalOverride: order.total,
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => detail.SellerOrderDetailScreen(
          order: detailOrder,
          onAccept: () => _acceptOrder(order, closeDetail: true),
          onShipOut: () => _shipOrder(order, closeDetail: true),
        ),
      ),
    );
  }

  Widget _buildOrdersList() {
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      itemCount: _filteredOrders.length,
      itemBuilder: (context, index) {
        final order = _filteredOrders[index];
        return _OrderCard(
          order: order,
          onTap: () => _openOrderDetail(order),
          onAccept: () => _acceptOrder(order),
          onShip: () => _shipOrder(order),
        );
      },
    );
  }
}

/// -----------------------------------------------------------------------
/// ORDER CARD (used once orders exist)
/// -----------------------------------------------------------------------
class _OrderCard extends StatelessWidget {
  final SellerOrder order;
  final VoidCallback onTap;
  final VoidCallback onAccept;
  final VoidCallback onShip;

  const _OrderCard({
    required this.order,
    required this.onTap,
    required this.onAccept,
    required this.onShip,
  });

  Color get _statusColor {
    switch (order.status) {
      case OrderStatus.pending:
        return const Color(0xFFFFF3CD);
      case OrderStatus.preparing:
        return const Color(0xFFD6EAFB);
      case OrderStatus.completed:
        return const Color(0xFFD9F2DD);
    }
  }

  Color get _statusTextColor {
    switch (order.status) {
      case OrderStatus.pending:
        return const Color(0xFF8A6D1D);
      case OrderStatus.preparing:
        return const Color(0xFF1E6FA8);
      case OrderStatus.completed:
        return const Color(0xFF2E7D32);
    }
  }

  String get _statusLabel {
    switch (order.status) {
      case OrderStatus.pending:
        return 'Pending';
      case OrderStatus.preparing:
        return 'Preparing';
      case OrderStatus.completed:
        return 'Completed';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  '#${order.id}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              if (order.date != null)
                Text(
                  '${order.date!.month}/${order.date!.day}/${order.date!.year}',
                  style: const TextStyle(color: Color(0xFF5C665F), fontSize: 14),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SafeNetworkImage(
                source: order.imageUrl,
                width: 56,
                height: 56,
                borderRadius: BorderRadius.circular(10),
                placeholderIconSize: 26,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (order.productName.isNotEmpty)
                      Text(
                        order.productName,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    if (order.buyerName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        order.buyerName,
                        style: const TextStyle(color: Color(0xFF5C665F), fontSize: 14),
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _statusColor,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  _statusLabel,
                  style: TextStyle(
                    color: _statusTextColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // The order's stored total, not a figure rebuilt from one line.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Total ₱${order.total.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
              ),
              if (order.status != OrderStatus.completed)
                ElevatedButton(
                  onPressed: order.status == OrderStatus.pending ? onAccept : onShip,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    minimumSize: const Size(48, 48),
                  ),
                  child: Text(
                    order.status == OrderStatus.pending ? 'Accept Order' : 'Ship Out',
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  ),
),
);
  }
}
