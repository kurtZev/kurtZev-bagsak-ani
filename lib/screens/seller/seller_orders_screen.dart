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

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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

  /// This farm's money in the order (fee, you receive, suki), from the backend.
  final Map<String, dynamic>? sellerSummary;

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
    this.sellerSummary,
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
              prodName = l10n.more3(prodName, itemsList.length - 1);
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
            sellerSummary: item['seller_summary'] is Map
                ? Map<String, dynamic>.from(item['seller_summary'] as Map)
                : null,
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
        _loadError = l10n.couldNotLoadOrders;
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

  static List<String> get _tabLabels => [
    l10n.all,
    l10n.newLabel,
    l10n.preparing,
    l10n.ready,
    l10n.completed,
    l10n.cancelled,
  ];

  /// Pre-orders wait in the New tab with new orders; every ready order is
  /// under Ready, however it is handed over.
  static String _tabFor(String status) {
    final label = OrderProgress.sellerLabel(status);
    return label == l10n.preOrder ? l10n.newLabel : label;
  }

  Future<void> _acceptOrder(SellerOrder order, {bool closeDetail = false}) =>
      _updateStatus(order, 'TO_SHIP', l10n.orderAccepted, closeDetail: closeDetail);

  /// Marks the order ready (sent out, or ready to meet / pick up); the
  /// buyer then confirms receipt.
  Future<void> _shipOrder(SellerOrder order, {bool closeDetail = false}) =>
      _updateStatus(order, 'TO_RECEIVE',
          l10n.orderMarked(OrderProgress.readyLabel(order.transactionMethod)),
          closeDetail: closeDetail);

  Future<void> _completeOrder(SellerOrder order, {bool closeDetail = false}) =>
      _updateStatus(order, 'COMPLETED', l10n.orderCompleted, closeDetail: closeDetail);

  /// Saves the new status on the server, then reloads the list from it. The
  /// screen only changes after the server confirms — a failed request never
  /// shows the order as updated.
  /// Orders with a status change in flight; a second tap on Accept or
  /// Ready while the first is still sending does nothing.
  final Set<int> _updating = {};

  Future<void> _updateStatus(
    SellerOrder order,
    String status,
    String doneMessage, {
    bool closeDetail = false,
  }) async {
    final id = order.rawId;
    if (id != null && !_updating.add(id)) return;
    try {
      await _sendStatus(order, status, doneMessage, closeDetail: closeDetail);
    } finally {
      if (id != null) _updating.remove(id);
    }
  }

  Future<void> _sendStatus(
    SellerOrder order,
    String status,
    String doneMessage, {
    bool closeDetail = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    if (order.rawId == null) {
      messenger.showAppSnackBar(SnackBar(
        content: Text(l10n.couldNotUpdateThisOrder),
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
          : l10n.couldNotUpdateTheOrderPlease;
      messenger.showAppSnackBar(SnackBar(
        content: Text(reason),
        backgroundColor: AppColors.error,
      ));
      if (closeDetail && navigator.canPop()) navigator.pop();
      await _loadOrders();
      return;
    }

    if (closeDetail && navigator.canPop()) navigator.pop();
    messenger.showAppSnackBar(SnackBar(
      content: Text(doneMessage),
      backgroundColor: AppColors.primaryGreen,
    ));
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
          tooltip: l10n.back,
          icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          l10n.orders,
          style: context.text.titleLarge,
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
                      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.xl),
                      itemCount: 4,
                      semanticLabel: l10n.loadingOrders,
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
    final labels = _tabLabels;
    return TabBar(
      controller: _tabController,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      indicatorColor: AppColors.primaryGreen,
      indicatorWeight: 3,
      labelColor: AppColors.primaryGreen,
      unselectedLabelColor: AppColors.secondaryText,
      labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.body),
      unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: AppTextSize.body),
      tabs: labels.map((l) => Tab(text: l)).toList(),
    );
  }

  Widget _buildErrorState() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const SizedBox(height: AppSpace.xl),
        StateView.offline(
          title: _loadError!,
          onAction: _loadOrders,
        ),
      ],
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.all(AppSpace.lg),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _searchQuery = value),
        style: const TextStyle(fontSize: AppTextSize.bodyLarge),
        decoration: InputDecoration(
          hintText: l10n.searchOrders,
          prefixIcon: Icon(Icons.search, color: AppColors.primaryGreen, size: 26),
          filled: true,
          fillColor: AppColors.inputBackground,
          contentPadding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            borderSide: BorderSide(color: AppColors.border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            borderSide: BorderSide(color: AppColors.border),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    final tabLabel = _tabController.index == 0
        ? 'orders'
        : l10n.orders2(_tabLabels[_tabController.index].toLowerCase());

    return ListView(
      // ListView so pull-to-refresh still works with empty content
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.12),
        Icon(Icons.receipt_long_outlined, size: 80, color: AppColors.border),
        const SizedBox(height: AppSpace.xl),
        Text(
          _searchQuery.isNotEmpty ? l10n.noResultsFound : l10n.noYet(tabLabel),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: AppTextSize.bodyLarge,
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
      sellerSummary: order.sellerSummary,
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
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.xl),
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

  String get _statusLabel => OrderProgress.sellerLabel(
        order.status,
        transactionMethod: order.transactionMethod,
      );

  @override
  Widget build(BuildContext context) {
    // Accept for new orders, Ship Out while preparing; nothing to do from the
    // list once shipped, completed or cancelled.
    // An unpaid online order (TO_PAY) has nothing to accept yet: the server
    // refuses until the payment is confirmed, so no button.
    final isNew = OrderProgress.indexOfRaw(order.status) == 0 &&
        order.status != 'CANCELLED' &&
        order.status != 'TO_PAY';
    final isPreparing = order.status == 'TO_SHIP';
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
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
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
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
                    fontSize: AppTextSize.body,
                  ),
                ),
              ),
              if (order.date != null)
                Text(
                  formatDate(order.date!),
                  style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              SafeNetworkImage(
                source: order.imageUrl,
                width: 56,
                height: 56,
                borderRadius: BorderRadius.circular(AppRadius.md),
                placeholderIconSize: 26,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (order.productName.isNotEmpty)
                      Text(
                        order.productName,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: AppTextSize.bodyLarge,
                        ),
                      ),
                    if (order.buyerName.isNotEmpty) ...[
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        order.buyerName,
                        style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.md,
                  vertical: AppSpace.xs,
                ),
                decoration: BoxDecoration(
                  color: _statusColor,
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                ),
                child: Text(
                  _statusLabel,
                  style: TextStyle(
                    color: _statusTextColor,
                    fontSize: AppTextSize.body,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          // The order's stored total, not a figure rebuilt from one line.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                l10n.total2(formatPeso(order.total)),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.bodyLarge),
              ),
              if (isNew || isPreparing)
                ElevatedButton(
                  onPressed: isNew ? onAccept : onShip,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                    minimumSize: const Size(48, 48),
                  ),
                  child: Text(isNew
                      ? l10n.acceptOrder
                      : OrderProgress.readyAction(order.transactionMethod)),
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
