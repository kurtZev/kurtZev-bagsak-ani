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
  final DateTime date;
  final OrderStatus status;
  final String? imageUrl;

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
  });

  double get totalPayout => price * quantity;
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

  // Starts empty. Replace with a real data source (API / Firestore / etc).
  List<SellerOrder> _orders = [];

  bool _isLoading = false;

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
    setState(() => _isLoading = true);

    try {
      final response = await apiService.get('/api/orders/seller/');
      if (response is List) {
        final List<SellerOrder> loaded = [];
        for (var item in response) {
          final itemsList = item['items'] as List?;
          String prodName = 'Farm Produce';
          String? img;
          int qty = 1;
          double price = double.tryParse(item['total_amount']?.toString() ?? '0') ?? 0.0;

          if (itemsList != null && itemsList.isNotEmpty) {
            final firstItem = itemsList.first;
            prodName = firstItem['product_name'] ?? firstItem['name'] ?? 'Farm Produce';
            if (itemsList.length > 1) {
              prodName = '$prodName (+${itemsList.length - 1} more)';
            }
            // `image_url` is what OrderItemSerializer emits; the other two are
            // only ever present on legacy payloads.
            img = (firstItem['image_url'] ??
                    firstItem['product_image'] ??
                    firstItem['image'])
                ?.toString();
            qty = int.tryParse(firstItem['quantity']?.toString() ?? '1') ?? 1;
            price = double.tryParse(firstItem['price']?.toString() ?? price.toString()) ?? price;
          }

          final statusStr = item['status']?.toString().toUpperCase() ?? 'PENDING';
          OrderStatus orderStatus = OrderStatus.pending;
          if (statusStr == 'PREPARING' || statusStr == 'TO_SHIP' || statusStr == 'TO_RECEIVE') {
            orderStatus = OrderStatus.preparing;
          } else if (statusStr == 'COMPLETED') {
            orderStatus = OrderStatus.completed;
          }

          final buyerObj = item['buyer'];
          final buyerName = item['buyer_name'] ?? (buyerObj is Map ? buyerObj['name'] : 'Customer');
          final orderDate = DateTime.tryParse(item['created_at']?.toString() ?? '') ?? DateTime.now();

          loaded.add(SellerOrder(
            rawId: item['id'] is int ? item['id'] as int : int.tryParse(item['id']?.toString() ?? ''),
            id: item['order_number'] ?? '#${item['id']}',
            productName: prodName,
            buyerName: buyerName?.toString() ?? 'Buyer',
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

    if (mounted) {
      setState(() => _isLoading = false);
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

  Future<void> _acceptOrder(SellerOrder order) async {
    if (order.rawId != null) {
      try {
        await apiService.patch(
          '/api/orders/seller/${order.rawId}/status/',
          body: {'status': 'TO_SHIP'},
        );
      } catch (e) {
        debugPrint('Failed to patch order on server: $e');
      }
    }

    setState(() {
      final index = _orders.indexWhere((o) => o.id == order.id);
      if (index != -1) {
        _orders[index] = SellerOrder(
          rawId: order.rawId,
          id: order.id,
          productName: order.productName,
          buyerName: order.buyerName,
          price: order.price,
          quantity: order.quantity,
          date: order.date,
          status: OrderStatus.preparing,
          imageUrl: order.imageUrl,
        );
      }
    });

    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showAppSnackBar(SnackBar(content: Text('Order ${order.id} accepted for preparation')));
  }

  Future<void> _shipOrder(SellerOrder order) async {
    if (order.rawId != null) {
      try {
        await apiService.patch(
          '/api/orders/seller/${order.rawId}/status/',
          body: {'status': 'COMPLETED'},
        );
      } catch (e) {
        debugPrint('Failed to patch order on server: $e');
      }
    }

    setState(() {
      final index = _orders.indexWhere((o) => o.id == order.id);
      if (index != -1) {
        _orders[index] = SellerOrder(
          rawId: order.rawId,
          id: order.id,
          productName: order.productName,
          buyerName: order.buyerName,
          price: order.price,
          quantity: order.quantity,
          date: order.date,
          status: OrderStatus.completed,
          imageUrl: order.imageUrl,
        );
      }
    });

    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showAppSnackBar(SnackBar(content: Text('Order ${order.id} marked as completed')));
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
          icon: const Icon(Icons.arrow_back_ios_new, color: Colors.black87),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Seller Orders',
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
      labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      tabs: labels.map((l) => Tab(text: l)).toList(),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _searchQuery = value),
        decoration: InputDecoration(
          hintText: 'Search orders...',
          hintStyle: TextStyle(color: Colors.grey[500]),
          prefixIcon: Icon(Icons.search, color: Colors.grey[500]),
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(vertical: 0),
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
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            _searchQuery.isNotEmpty
                ? 'Try a different search term.'
                : 'New orders from buyers will show up here.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: Colors.grey[500]),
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
      orderId: '#${order.id}',
      date: order.date,
      status: status,
      buyerName: order.buyerName,
      buyerAddress: order.deliveryAddress.isNotEmpty
          ? order.deliveryAddress
          : 'Customer Delivery Address',
      deliveryLocation: order.deliveryLocation,
      deliveryAddress: order.deliveryAddress,
      deliveryInstructions: order.deliveryInstructions,
      sellerLocation: authProvider.sellerLocation,
      sellerAddress: authProvider.sellerAddress,
      distanceKm: order.distanceKm,
      items: [
        detail.OrderItem(
          name: order.productName,
          sellerName: authProvider.shopName.isNotEmpty ? authProvider.shopName : 'My Farm Store',
          location: authProvider.sellerAddress,
          pricePerUnit: order.price,
          unit: 'unit',
          qty: order.quantity,
          imageUrl: order.imageUrl ?? '',
        ),
      ],
      deliveryFee: 50.0,
      paymentMethod: 'Cash on Delivery',
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => detail.SellerOrderDetailScreen(
          order: detailOrder,
          onAccept: () => _acceptOrder(order),
          onShipOut: () => _shipOrder(order),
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
              Text(
                '#${order.id}',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              Text(
                '${order.date.month}/${order.date.day}/${order.date.year}',
                style: TextStyle(color: Colors.grey[500], fontSize: 12),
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
                    Text(
                      order.productName,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Buyer: ${order.buyerName}',
                      style: TextStyle(color: Colors.grey[600], fontSize: 13),
                    ),
                    Text(
                      '₱${order.price.toStringAsFixed(0)}',
                      style: TextStyle(color: Colors.grey[600], fontSize: 13),
                    ),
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
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Total Payout: ₱${order.totalPayout.toStringAsFixed(0)}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              OutlinedButton(
                onPressed: order.status == OrderStatus.pending
                    ? onAccept
                    : order.status == OrderStatus.preparing
                    ? onShip
                    : null,
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF2E7D32)),
                  foregroundColor: const Color(0xFF2E7D32),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                ),
                child: Text(
                  order.status == OrderStatus.pending
                      ? 'Accept Order'
                      : order.status == OrderStatus.preparing
                      ? 'Ship Out'
                      : 'Completed',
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
