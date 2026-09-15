import 'package:flutter/material.dart';

import 'seller_orders_screen.dart';
import 'seller_product_screen.dart';
import 'seller_profile_screen.dart';
import 'seller_shop_map_screen.dart';

/// Seller Mode destinations. This is the SELLER navigation only — the buyer's
/// bottom bar (Home / Categories / Cart / Map / Profile) lives in HomeScreen
/// and never routes here, so the two Map buttons can never be mixed up.
enum SellerNavTab { dashboard, products, orders, map, profile }

/// The seller bottom navigation bar, shared by every seller screen that shows
/// one so the destinations and their routes are defined exactly once.
class SellerBottomNav extends StatelessWidget {
  static const Color _primaryGreen = Color(0xFF1B5E20);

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
      backgroundColor: Colors.white,
      selectedItemColor: _primaryGreen,
      unselectedItemColor: const Color(0xFF5C665F),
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
          activeIcon: Icon(Icons.dashboard_rounded),
          label: 'Dashboard',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.inventory_2_outlined),
          activeIcon: Icon(Icons.inventory_2_rounded),
          label: 'Products',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.description_outlined),
          activeIcon: Icon(Icons.description_rounded),
          label: 'Orders',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.add_location_alt_outlined),
          activeIcon: Icon(Icons.add_location_alt_rounded),
          label: 'Map',
          tooltip: 'Shop Location Map',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.person_outline),
          activeIcon: Icon(Icons.person_rounded),
          label: 'Profile',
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

  final Widget screen = switch (tab) {
    SellerNavTab.products => const SellerProductScreen(),
    SellerNavTab.orders => const SellerOrdersScreen(),
    SellerNavTab.map => const SellerShopMapScreen(),
    SellerNavTab.profile => const SellerProfileScreen(),
    SellerNavTab.dashboard => throw StateError('handled above'),
  };
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
}
