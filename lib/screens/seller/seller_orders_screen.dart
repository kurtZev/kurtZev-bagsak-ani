import '../../models/address.dart';
import '../../models/geo_point.dart';
import '../../models/order.dart' show Order, OrderProgress;
import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../widgets/safe_network_image.dart';
import 'seller_order_detail_screen.dart' as detail;
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

/// -----------------------------------------------------------------------
/// MODEL
/// -----------------------------------------------------------------------
class SellerOrder {
  final int? rawId;
  final String id;
  final String productName;
  final String buyerName;
  final double price;
  final int quantity;
  final DateTime? date;

  /// Stored backend status, e.g. "TO_SHIP".
  final String status;
  final String? imageUrl;
  final String transactionMethod;
  final String meetupDetails;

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

  /// Every line of the order, as the backend sent it. The list row shows a
  /// summary; the detail screen shows all of these.
  final List<Map<String, dynamic>> lines;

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
    this.transactionMethod = '',
    this.meetupDetails = '',
    this.deliveryLocation,
    this.deliveryAddress = '',
    this.deliveryInstructions = '',
    this.distanceKm,
    this.total = 0,
    this.shippingFee = 0,
    this.paymentMethod = '',
    this.unit = '',
    this.lines = const [],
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
  /// Rows animate in on the first load only, not each time they scroll back.
  final _entranceGate = EntranceGate();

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
    _tabController = TabController(length: _tabLabels.length, vsync: this);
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

          // The buyer is the order's `user`; the recipient name is the
          // person the buyer entered at checkout.
          final buyerName = Order.buyerNameFromJson(item as Map<String, dynamic>);
          final orderDate = DateTime.tryParse(item['created_at']?.toString() ?? '');

          loaded.add(SellerOrder(
            rawId: item['id'] is int ? item['id'] as int : int.tryParse(item['id']?.toString() ?? ''),
            id: (item['order_number'] ?? item['id'] ?? '').toString(),
            productName: prodName,
            buyerName: buyerName,
            total: total,
            shippingFee: double.tryParse(item['shipping_fee']?.toString() ?? '') ?? 0.0,
            paymentMethod: (item['payment_method_display'] ?? item['payment_method'] ?? '').toString(),
            unit: unit,
            price: price,
            quantity: qty,
            date: orderDate,
            status: statusStr,
            imageUrl: img,
            transactionMethod: item['transaction_method']?.toString() ?? '',
            meetupDetails: item['meetup_details']?.toString() ?? '',
            deliveryLocation: GeoPoint.tryParse(
              item['delivery_latitude'],
              item['delivery_longitude'],
            ),
            deliveryAddress: Address.cleanText(item['delivery_address']?.toString()),
            deliveryInstructions:
                (item['delivery_instructions'] ?? item['delivery_notes'])
                        ?.toString() ??
                    '',
            distanceKm: GeoPoint.parseCoordinate(item['estimated_distance_km']),
            lines: [
              for (final line in itemsList ?? const [])
                if (line is Map<String, dynamic>) line,
            ],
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

    // Tabs after "All" filter on the shared seller label of each status.
    if (_tabController.index > 0) {
      final label = _tabLabels[_tabController.index];
      list = list.where((o) => _tabFor(o.status) == label);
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

  static const List<String> _tabLabels = [
    'All',
    'Pending',
    'Preparing',
    'Shipped',
    'Completed',
    'Cancelled',
  ];

  /// Pre-orders wait in the Pending tab with new orders.
  static String _tabFor(String status) {
    final label = OrderProgress.sellerLabel(status);
    return label == 'Pre-order' ? 'Pending' : label;
  }

  Future<void> _acceptOrder(SellerOrder order, {bool closeDetail = false}) =>
      _updateStatus(order, 'TO_SHIP', 'Order accepted', closeDetail: closeDetail);

  /// Ship Out hands the order to the buyer, who confirms receipt.
  Future<void> _shipOrder(SellerOrder order, {bool closeDetail = false}) =>
      _updateStatus(order, 'TO_RECEIVE', 'Order shipped', closeDetail: closeDetail);

  Future<void> _completeOrder(SellerOrder order, {bool closeDetail = false}) =>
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
      messenger.showAppSnackBar(SnackBar(
        content: Text('Could not update this order.'),
        backgroundColor: AppColors.error,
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
      // e.g. the buyer cancelled in the meantime — show why, then reload.
      final data = e is ApiException ? e.data : null;
      final reason = data is Map && data['status'] is List && (data['status'] as List).isNotEmpty
          ? (data['status'] as List).first.toString()
          : 'Could not update the order. Please try again.';
      messenger.showAppSnackBar(SnackBar(
        content: Text(reason),
        backgroundColor: AppColors.error,
      ));
      if (closeDetail && navigator.canPop()) navigator.pop();
      await _loadOrders();
      return;
    }

    if (closeDetail && navigator.canPop()) navigator.pop();
    messenger.showAppSnackBar(SnackBar(content: Text(doneMessage)));
    await _loadOrders();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: AppBar(
        backgroundColor: AppColors.primaryBackground,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          tooltip: 'Back',
          icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          'Orders',
          style: TextStyle(
            color: AppColors.primaryText,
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
              child: _isLoading && _orders.isEmpty
                  ? SkeletonList(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                      itemCount: 4,
                      semanticLabel: 'Loading orders',
                      itemBuilder: (_, _) => const SkeletonOrderCard(),
                    )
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
    const labels = _tabLabels;
    return TabBar(
      controller: _tabController,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      indicatorColor: AppColors.primaryGreen,
      indicatorWeight: 3,
      labelColor: AppColors.primaryGreen,
      unselectedLabelColor: AppColors.secondaryText,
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
        Icon(Icons.wifi_off_rounded, size: 56, color: AppColors.warning),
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
          prefixIcon: Icon(Icons.search, color: AppColors.primaryGreen, size: 26),
          filled: true,
          fillColor: AppColors.inputBackground,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide: BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(30),
            borderSide: BorderSide(color: AppColors.border),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final tabLabel = _tabController.index == 0
        ? 'orders'
        : '${_tabLabels[_tabController.index].toLowerCase()} orders';

    return ListView(
      // ListView so pull-to-refresh still works with empty content
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.12),
        Icon(Icons.receipt_long_outlined, size: 80, color: AppColors.border),
        const SizedBox(height: 20),
        Text(
          _searchQuery.isNotEmpty ? 'No results found' : 'No $tabLabel yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: AppColors.secondaryText,
          ),
        ),
      ],
    );
  }

  /// True while an order detail is open, so a quick double tap cannot push
  /// the same screen twice.
  bool _openingDetail = false;

  Future<void> _openOrderDetail(SellerOrder order) async {
    if (_openingDetail) return;
    _openingDetail = true;

    final detailOrder = detail.SellerOrder(
      orderId: order.id,
      rawId: order.rawId,
      date: order.date,
      status: order.status,
      buyerName: order.buyerName,
      transactionMethod: order.transactionMethod,
      meetupDetails: order.meetupDetails,
      buyerAddress: order.deliveryAddress,
      deliveryLocation: order.deliveryLocation,
      deliveryAddress: order.deliveryAddress,
      deliveryInstructions: order.deliveryInstructions,
      sellerLocation: authProvider.sellerLocation,
      sellerAddress: authProvider.sellerAddress,
      distanceKm: order.distanceKm,
      // Every line of the order, so the seller packs all of it.
      items: [
        for (final line in order.lines)
          detail.OrderItem(
            name: (line['product_name'] ?? line['name'] ?? '').toString(),
            sellerName: authProvider.shopName,
            location: authProvider.sellerAddress,
            pricePerUnit: double.tryParse(line['price']?.toString() ?? '') ?? 0.0,
            unit: line['unit']?.toString() ?? '',
            qty: (double.tryParse(line['quantity']?.toString() ?? '') ?? 0).toInt(),
            // `image_url` is what OrderItemSerializer emits; the other two
            // are only ever present on legacy payloads.
            imageUrl: (line['image_url'] ?? line['product_image'] ?? line['image'])
                    ?.toString() ??
                '',
          ),
      ],
      // The order's real fee and payment method, as stored.
      deliveryFee: order.shippingFee,
      paymentMethod: order.paymentMethod,
      totalOverride: order.total,
    );

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => detail.SellerOrderDetailScreen(
          order: detailOrder,
          onAccept: () => _acceptOrder(order, closeDetail: true),
          onShipOut: () => _shipOrder(order, closeDetail: true),
          onComplete: () => _completeOrder(order, closeDetail: true),
        ),
      ),
    );
    _openingDetail = false;
    // A meeting place saved on the detail screen shows here too.
    if (mounted) await _loadOrders();
  }

  Widget _buildOrdersList() {
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      itemCount: _filteredOrders.length,
      itemBuilder: (context, index) {
        final order = _filteredOrders[index];
        return Entrance(stagger: true, animate: _entranceGate.animate, child: _OrderCard(
          order: order,
          onTap: () => _openOrderDetail(order),
          onAccept: () => _acceptOrder(order),
          onShip: () => _shipOrder(order),
        ));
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

  Color get _statusColor => detail.SellerOrderStatus.badgeBg(order.status);

  Color get _statusTextColor => detail.SellerOrderStatus.badgeText(order.status);

  String get _statusLabel => OrderProgress.sellerLabel(order.status);

  @override
  Widget build(BuildContext context) {
    // Accept for new orders, Ship Out while preparing; nothing to do from the
    // list once shipped, completed or cancelled.
    final isNew = OrderProgress.indexOfRaw(order.status) == 0 &&
        order.status != 'CANCELLED';
    final isPreparing = order.status == 'TO_SHIP';
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadow.withValues(alpha: 0.04),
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
                  style: TextStyle(color: AppColors.secondaryText, fontSize: 14),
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
                        style: TextStyle(color: AppColors.secondaryText, fontSize: 14),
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
              if (isNew || isPreparing)
                ElevatedButton(
                  onPressed: isNew ? onAccept : onShip,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    minimumSize: const Size(48, 48),
                  ),
                  child: Text(isNew ? 'Accept Order' : 'Ship Out'),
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
