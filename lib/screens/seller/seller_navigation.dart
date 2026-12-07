import 'package:flutter/material.dart';

import 'seller_orders_screen.dart';
import 'seller_profile_screen.dart';
import 'seller_shop_map_screen.dart';
import '../../widgets/app_nav_bar.dart';
import '../../widgets/motion.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Seller Mode destinations. This is the SELLER navigation only — the buyer's
/// bottom bar (Home / Categories / Cart / Map / Profile) lives in HomeScreen
/// and never routes here, so the two Map buttons can never be mixed up.
///
/// Products is not a tab: the seller reaches the product list from the
/// dashboard's Products card (and the desktop sidebar), as a pushed screen.
/// The selected index always comes from this enum, so removing a tab can never
/// leave a stale index pointing past the end of the bar.
enum SellerNavTab { dashboard, orders, map, profile }

/// The seller bottom navigation bar, shared by every seller screen that shows
/// one so the destinations and their routes are defined exactly once.
class SellerBottomNav extends StatelessWidget {

  final SellerNavTab current;
  final ValueChanged<SellerNavTab> onSelect;

  const SellerBottomNav({
    super.key,
    required this.current,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    // The same bar as Buyer mode, with seller destinations.
    return AppNavBar(
      key: const ValueKey('seller-bottom-nav'),
      keyPrefix: 'seller-nav',
      selectedIndex: current.index,
      onTap: (index) => onSelect(SellerNavTab.values[index]),
      items: [
        AppNavItem(
          icon: Icons.dashboard_outlined,
          activeIcon: Icons.dashboard_rounded,
          label: l10n.dashboard,
        ),
        AppNavItem(
          icon: Icons.receipt_long_outlined,
          activeIcon: Icons.receipt_long,
          label: l10n.orders,
        ),
        AppNavItem(
          icon: Icons.add_location_alt_outlined,
          activeIcon: Icons.add_location_alt_rounded,
          label: l10n.map,
          semanticLabel: l10n.shopLocationMap2,
        ),
        AppNavItem(
          icon: Icons.person_outline,
          activeIcon: Icons.person_rounded,
          label: l10n.profile,
        ),
      ],
    );
  }
}

/// Opens a seller destination from any seller screen other than the
/// dashboard. Dashboard returns to the root seller dashboard route.
void openSellerTab(
  BuildContext context,
  SellerNavTab tab, {
  required SellerNavTab from,
}) {
  if (tab == from) return;

  if (tab == SellerNavTab.dashboard) {
    Navigator.of(context).popUntil((route) => route.isFirst);
    return;
  }

  // Profile carries the same bottom bar as the dashboard, so it swaps in
  // place like a tab instead of sliding the whole bar sideways. The other
  // destinations are full screens with a back arrow and keep the slide.
  if (tab == SellerNavTab.profile) {
    Navigator.of(context).push(
      // A quick cross-fade: the bar is identical on both screens, so it
      // appears to stay put while the content above it changes.
      PageRouteBuilder<void>(
        transitionDuration: AppMotion.fast,
        reverseTransitionDuration: AppMotion.fast,
        pageBuilder: (_, _, _) => const SellerProfileScreen(),
        transitionsBuilder: (context, animation, _, child) =>
            AppMotion.reduced(context)
                ? child
                : FadeTransition(opacity: animation, child: child),
      ),
    );
    return;
  }

  final Widget screen = switch (tab) {
    SellerNavTab.orders => const SellerOrdersScreen(),
    SellerNavTab.map => const SellerShopMapScreen(),
    SellerNavTab.profile ||
    SellerNavTab.dashboard => throw StateError('handled above'),
  };
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
}
