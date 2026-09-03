import 'package:flutter/material.dart';

class NotificationScreen extends StatelessWidget {
  const NotificationScreen({super.key});

  static const Color darkGreen = Color(0xFF175B2A);
  static const Color textColor = Color(0xFF26352B);
  static const Color lightText = Color(0xFF667067);
  static const Color borderColor = Color(0xFFE2E9E3);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7F5),

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),

            child: Column(
              children: [
                // HEADER
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(12, 12, 16, 14),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () {
                          Navigator.maybePop(context);
                        },
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: darkGreen,
                          size: 19,
                        ),
                      ),

                      const Text(
                        'Notifications',
                        style: TextStyle(
                          color: darkGreen,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),

                // NOTIFICATION CONTENT
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      // TODAY
                      _sectionTitle('TODAY'),

                      _notificationItem(
                        icon: Icons.local_shipping_outlined,
                        iconColor: const Color(0xFF3C91D6),
                        iconBackground: const Color(0xFFEAF5FD),
                        title: 'Out for Delivery',
                        message: 'Your order is on its way!',
                        time: '2 hours ago',
                      ),

                      _notificationItem(
                        icon: Icons.chat_bubble_outline_rounded,
                        iconColor: const Color(0xFF566578),
                        iconBackground: const Color(0xFFF0F3F5),
                        title: 'New Message',
                        message:
                            'Mang Mario sent you a message about your order',
                        time: '4 hours ago',
                      ),

                      // YESTERDAY
                      _sectionTitle('YESTERDAY'),

                      _notificationItem(
                        icon: Icons.inventory_2_outlined,
                        iconColor: const Color(0xFF347044),
                        iconBackground: const Color(0xFFEAF6EC),
                        title: 'Order Confirmed',
                        message:
                            'Your order #BSA-20250801-001 has been confirmed',
                        time: 'Yesterday 3:45 PM',
                      ),

                      // EARLIER
                      _sectionTitle('EARLIER'),

                      _notificationItem(
                        icon: Icons.check_rounded,
                        iconColor: const Color(0xFF347044),
                        iconBackground: const Color(0xFFEAF6EC),
                        title: 'Delivery Completed',
                        message: 'Your order has been delivered successfully',
                        time: 'Aug 1, 2025',
                      ),

                      _notificationItem(
                        icon: Icons.credit_card_outlined,
                        iconColor: const Color(0xFF348DD1),
                        iconBackground: const Color(0xFFEAF5FD),
                        title: 'Payment Received',
                        message:
                            'Your GCash payment of ₱205.00 has been received',
                        time: 'Jul 30, 2025',
                      ),

                      const SizedBox(height: 30),
                    ],
                  ),
                ),

                // BOTTOM NAVIGATION
                Container(
                  height: 56,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      top: BorderSide(color: borderColor, width: 1),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _bottomNavItem(icon: Icons.home_outlined, label: 'Home'),

                      _bottomNavItem(
                        icon: Icons.grid_view_rounded,
                        label: 'Categories',
                      ),

                      _bottomNavItem(
                        icon: Icons.shopping_cart_outlined,
                        label: 'Cart',
                        badge: '3',
                      ),

                      _bottomNavItem(
                        icon: Icons.receipt_long_outlined,
                        label: 'Orders',
                      ),

                      _bottomNavItem(
                        icon: Icons.person_outline_rounded,
                        label: 'Profile',
                        selected: true,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // SECTION TITLE
  Widget _sectionTitle(String title) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Text(
        title,
        style: const TextStyle(
          color: Color(0xFF667067),
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  // NOTIFICATION ITEM
  Widget _notificationItem({
    required IconData icon,
    required Color iconColor,
    required Color iconBackground,
    required String title,
    required String message,
    required String time,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: borderColor, width: 1)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ICON
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconBackground,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),

          const SizedBox(width: 10),

          // TITLE + MESSAGE
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: textColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),

                    const SizedBox(width: 6),

                    Text(
                      time,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        color: Color(0xFF6E776F),
                        fontSize: 9,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 3),

                Text(
                  message,
                  style: const TextStyle(
                    color: lightText,
                    fontSize: 10,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // BOTTOM NAV ITEM
  Widget _bottomNavItem({
    required IconData icon,
    required String label,
    bool selected = false,
    String? badge,
  }) {
    return SizedBox(
      width: 65,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: selected ? darkGreen : const Color(0xFF657067),
                ),

                const SizedBox(height: 2),

                Text(
                  label,
                  style: TextStyle(
                    fontSize: 8,
                    color: selected ? darkGreen : const Color(0xFF657067),
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),

          // CART BADGE
          if (badge != null)
            Positioned(
              top: -1,
              right: 10,
              child: Container(
                width: 15,
                height: 15,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Color(0xFF72C982),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  badge,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 8,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
