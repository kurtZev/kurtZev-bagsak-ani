import 'package:flutter/material.dart';

import 'seller_orders_screen.dart';
import 'seller_product_screen.dart';
import 'seller_profile_screen.dart';
import 'seller_shop_map_screen.dart';
import '../../theme/app_colors.dart';

/// Seller Mode destinations. This is the SELLER navigation only — the buyer's
/// bottom bar (Home / Categories / Cart / Map / Profile) lives in HomeScreen
/// and never routes here, so the two Map buttons can never be mixed up.
enum SellerNavTab { dashboard, products, orders, map, profile }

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
    return BottomNavigationBar(
      key: const ValueKey('seller-bottom-nav'),
      type: BottomNavigationBarType.fixed,
      backgroundColor: AppColors.surface,
      selectedItemColor: AppColors.primaryGreen,
      unselectedItemColor: AppColors.secondaryText,
      iconSize: 26,
      selectedFontSize: 12.5,
      unselectedFontSize: 12.5,
      selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w700),
      showUnselectedLabels: true,
      currentIndex: current.index,
      onTap: (index) => onSelect(SellerNavTab.values[index]),
      items: const [
        BottomNavigationBarItem(
          icon: Icon(Icons.dashboard_outlined),
          activeIcon: _ActiveIcon(Icons.dashboard_rounded),
          label: 'Dashboard',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.inventory_2_outlined),
          activeIcon: _ActiveIcon(Icons.inventory_2_rounded),
          label: 'Products',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.description_outlined),
          activeIcon: _ActiveIcon(Icons.description_rounded),
          label: 'Orders',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.add_location_alt_outlined),
          activeIcon: _ActiveIcon(Icons.add_location_alt_rounded),
          label: 'Map',
          tooltip: 'Shop Location Map',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.person_outline),
          activeIcon: _ActiveIcon(Icons.person_rounded),
          label: 'Profile',
        ),
      ],
    );
  }
}

/// The selected tab's icon. The filled glyph and green color mark it; there
/// is no grow animation, because tabs are switched many times a day.
class _ActiveIcon extends StatelessWidget {
  final IconData icon;

  const _ActiveIcon(this.icon);

  @override
  Widget build(BuildContext context) => Icon(icon);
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
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => const SellerProfileScreen(),
      ),
    );
    return;
  }

  final Widget screen = switch (tab) {
    SellerNavTab.products => const SellerProductScreen(),
    SellerNavTab.orders => const SellerOrdersScreen(),
    SellerNavTab.map => const SellerShopMapScreen(),
    SellerNavTab.profile ||
    SellerNavTab.dashboard => throw StateError('handled above'),
  };
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
}
