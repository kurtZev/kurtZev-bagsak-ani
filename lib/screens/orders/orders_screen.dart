import 'package:flutter/material.dart';

import '../../models/order.dart';
import '../../services/cart_service.dart';
import '../../services/order_service.dart';
import '../../widgets/safe_network_image.dart';
import '../cart/cart_screen.dart';
import 'track_order_screen.dart';
import 'order_details_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  /// Rows animate in on the first load only, not each time they scroll back.
  final _entranceGate = EntranceGate();

  // ORDER FILTERS
  // A getter, and the choice kept as an index, so the chips follow a
  // language change without losing the selected filter.
  List<String> get filters => [
    l10n.all,
    l10n.waiting,
    l10n.preparing,
    l10n.ready,
    l10n.completed,
    l10n.cancelled,
  ];

  int _filterIndex = 0;
  String get selectedFilter => filters[_filterIndex];

  bool _loading = false;

  /// True while Buy Again is adding items, so a second tap adds nothing twice.
  bool _buyingAgain = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Loads the buyer's orders from the server, so statuses the seller changed
  /// (shipped, completed) and orders from other sessions always show.
  Future<void> _load() async {
    setState(() => _loading = true);
    await orderService.fetchOrders();
    if (mounted) setState(() => _loading = false);
  }

  /// True while an order screen is being opened, so a quick double tap on a
  /// card or its button pushes exactly one screen.
  bool _opening = false;

  Future<void> _open(Widget screen) async {
    if (_opening) return;
    _opening = true;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    _opening = false;
    // A cancellation or receipt made inside is already in the shared cache.
    if (mounted) setState(() {});
  }

  // GET FILTERED ORDERS
  List<Order> get filteredOrders {
    final items = orderService.orders;

    // New user / new buyer with no orders
    if (items.isEmpty) {
      return [];
    }

    // Show all orders
    if (_filterIndex == 0) {
      return items;
    }

    // Show orders according to selected status
    return items.where((order) {
      return order.status.label == selectedFilter;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {

    final orders = filteredOrders;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),

            child: Column(
              children: [
                // HEADER
                Container(
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.lg, AppSpace.sm),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () {
                          if (Navigator.canPop(context)) {
                            Navigator.pop(context);
                          }
                        },
                        tooltip: l10n.back,
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                      ),

                      SizedBox(width: AppSpace.xxs),

                      Text(
                        l10n.myOrders,
                        style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                      ),
                    ],
                  ),
                ),

                // FILTERS
                Container(
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xs, AppSpace.lg, AppSpace.md),
                  child: SizedBox(
                    height: 46,

                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: filters.length,

                      itemBuilder: (context, index) {
                        final label = filters[index];

                        final selected = label == selectedFilter;

                        // Shrinks slightly under the finger; the selected
                        // color eases in quickly rather than snapping.
                        return PressScale(
                          child: GestureDetector(
                            onTap: () {
                              setState(() {
                                _filterIndex = filters.indexOf(label);
                              });
                            },

                            child: AnimatedContainer(
                              duration: AppMotion.fast,
                              curve: AppMotion.ease,
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpace.lg,
                                vertical: AppSpace.sm,
                              ),

                              decoration: BoxDecoration(
                                color: selected ? AppColors.primaryGreen : AppColors.surface,

                                borderRadius: BorderRadius.circular(AppRadius.xl),

                                border: Border.all(
                                  color: selected ? AppColors.primaryGreen : AppColors.border,
                                ),
                              ),

                              child: Center(
                                child: AnimatedDefaultTextStyle(
                                  duration: AppMotion.fast,
                                  curve: AppMotion.ease,
                                  style: TextStyle(
                                    fontFamily: 'Poppins',
                                    color: selected ? AppColors.onPrimary : AppColors.primaryText,

                                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,

                                    fontSize: AppTextSize.body,
                                  ),
                                  child: Text(label),
                                ),
                              ),
                            ),
                          ),
                        );
                      },

                      separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
                    ),
                  ),
                ),

                // EMPTY ORDERS OR ORDERS LIST
                Expanded(
                  child: _loading && orders.isEmpty
                      ? SkeletonList(
                          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.lg),
                          itemCount: 4,
                          semanticLabel: l10n.loadingOrders,
                          itemBuilder: (_, _) => const SkeletonOrderCard(),
                        )
                      : RefreshIndicator(
                          color: AppColors.primaryGreen,
                          onRefresh: _load,
                          child: orders.isEmpty
                              ? LayoutBuilder(
                                  // Scrollable so pull-to-refresh works when empty.
                                  builder: (context, constraints) => SingleChildScrollView(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(minHeight: constraints.maxHeight),
                                      child: _buildEmptyOrders(
                                        context,
                                        AppColors.primaryGreen,
                                        AppColors.secondaryText,
                                        AppColors.inputBackground,
                                      ),
                                    ),
                                  ),
                                )
                              : _buildOrdersList(
                                  context,
                                  orders,
                                  AppColors.primaryGreen,
                                  AppColors.secondaryText,
                                  AppColors.border,
                                  AppColors.inputBackground,
                                ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // EMPTY ORDERS SCREEN
  Widget _buildEmptyOrders(
    BuildContext context,
    Color darkGreen,
    Color softText,
    Color lightGreen,
  ) {
    // A failed load with nothing cached is an error, not "no orders".
    if (orderService.lastFetchError != null && orderService.orders.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: StateView.offline(
            title: l10n.couldNotLoadYourOrders,
            message: friendlyError(orderService.lastFetchError,
                l10n.checkYourInternetConnectionThenTry),
            onAction: _load,
          ),
        ),
      );
    }

    // Orders exist, just none with this status.
    if (_filterIndex != 0 && orderService.orders.isNotEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: StateView.empty(
            title: l10n.noOrders(selectedFilter.toLowerCase()),
            message: l10n.ordersWithThisStatusWillShow,
            icon: Icons.filter_list_off_rounded,
            actionLabel: l10n.showAllOrders,
            onAction: () => setState(() => _filterIndex = 0),
          ),
        ),
      );
    }

    return Center(
      child: SingleChildScrollView(
        child: StateView.empty(
          title: l10n.noOrdersYet,
          message: l10n.ordersYouPlaceWillShowUp,
          icon: Icons.receipt_long_outlined,
          actionLabel: l10n.startShopping,
          onAction: Navigator.canPop(context) ? () => Navigator.pop(context) : null,
        ),
      ),
    );
  }

  // ORDERS LIST
  Widget _buildOrdersList(
    BuildContext context,
    List<Order> orders,
    Color darkGreen,
    Color softText,
    Color softBorder,
    Color lightGreen,
  ) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.lg),

      itemCount: orders.length,

      itemBuilder: (context, index) {
        final order = orders[index];

        // Safety check
        if (order.items.isEmpty) {
          return const SizedBox.shrink();
        }

        final product = order.items.first.product;

        final statusColor = _statusColor(order.status);

        final actionText = order.status == OrderStatus.completed
            ? l10n.buyAgain
            : l10n.trackOrder;

        return Entrance(stagger: true, animate: _entranceGate.animate, child: InkWell(
          onTap: () => _open(OrderDetailsScreen(order: order)),

          borderRadius: BorderRadius.circular(AppRadius.lg),

          child: Container(
            margin: const EdgeInsets.only(bottom: AppSpace.md),

            padding: const EdgeInsets.all(AppSpace.md),

            decoration: BoxDecoration(
              color: AppColors.surface,

              borderRadius: BorderRadius.circular(AppRadius.lg),

              border: Border.all(color: softBorder),


            ),

            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,

              children: [
                // PRODUCT IMAGE — a remote `image_url`, not a bundled asset.
                SafeNetworkImage(
                  source: product.image,
                  width: 76,
                  height: 76,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  placeholderIconSize: 32,
                ),

                SizedBox(width: AppSpace.md),

                // ORDER INFORMATION
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,

                    children: [
                      // PRODUCT NAME (+ how many more items)
                      Text(
                        order.items.length > 1
                            ? l10n.more2(product.name, order.items.length - 1)
                            : product.name,

                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,

                        style: TextStyle(
                          fontWeight: FontWeight.w700,

                          fontSize: AppTextSize.body,

                          color: AppColors.primaryText,
                        ),
                      ),

                      // SELLER
                      if (product.seller.isNotEmpty)
                        Text(
                          product.seller,

                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,

                          style: context.text.bodySmall,
                        ),

                      SizedBox(height: AppSpace.sm),

                      // STATUS
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.md,
                          vertical: AppSpace.xs,
                        ),

                        decoration: BoxDecoration(
                          color: statusColor,

                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),

                        child: Text(
                          order.statusLabel,

                          style: TextStyle(
                            fontSize: AppTextSize.small,

                            fontWeight: FontWeight.w700,

                            color: AppColors.primaryText,
                          ),
                        ),
                      ),

                      SizedBox(height: AppSpace.sm),

                      // ORDER TOTAL
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,

                        children: [
                          Text(
                            l10n.total,

                            style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                          ),

                          Flexible(
                            child: Text(
                              formatPeso(order.total),

                              style: TextStyle(
                                color: AppColors.primaryText,

                                fontWeight: FontWeight.w800,

                                fontSize: AppTextSize.bodyLarge,
                              ),
                            ),
                          ),
                        ],
                      ),

                      SizedBox(height: AppSpace.sm),

                      // ACTION BUTTON
                      Align(
                        alignment: Alignment.centerRight,

                        child: OutlinedButton(
                          onPressed: () async {
                            // BUY AGAIN: one request per line, with the same
                            // option and quantity, and an honest result.
                            if (order.status == OrderStatus.completed) {
                              if (_buyingAgain) return;
                              _buyingAgain = true;
                              final messenger = ScaffoldMessenger.of(context);
                              final navigator = Navigator.of(context);
                              var added = 0;
                              for (final item in order.items) {
                                final ok = await cartService.add(
                                  item.product,
                                  quantity: item.quantity,
                                  variant: item.variant,
                                );
                                if (ok) added++;
                              }
                              _buyingAgain = false;
                              if (!mounted) return;

                              if (added == 0) {
                                messenger.showAppSnackBar(SnackBar(
                                  content: Text(cartService.error ??
                                      l10n.couldNotAddTheseItemsTo),
                                  backgroundColor: AppColors.error,
                                ));
                                return;
                              }
                              messenger.showAppSnackBar(SnackBar(
                                content: Text(added == order.items.length
                                    ? l10n.addedToCart
                                    : l10n.addedOfItemsSomeAreNo(added, order.items.length)),
                                backgroundColor: added == order.items.length
                                    ? AppColors.primaryGreen
                                    : AppColors.warning,
                              ));

                              navigator.push(
                                MaterialPageRoute(
                                  builder: (_) => const CartScreen(),
                                ),
                              );

                              return;
                            }

                            // TRACK ORDER
                            _open(TrackOrderScreen(order: order));
                          },

                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                          ),

                          child: Text(
                            actionText,
                            style: const TextStyle(
                              fontSize: AppTextSize.body,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ));
      },
    );
  }

  // STATUS COLORS
  Color _statusColor(OrderStatus status) {
    switch (status) {
      case OrderStatus.toPay:
        return AppColors.warningSoft;

      case OrderStatus.toShip:
        return AppColors.warningSoft;

      case OrderStatus.toReceive:
        return AppColors.elevatedSurface;

      case OrderStatus.completed:
        return AppColors.elevatedSurface;

      case OrderStatus.cancelled:
        return AppColors.errorSoft;
    }
  }
}
