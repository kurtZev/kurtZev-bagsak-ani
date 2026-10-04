import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/models/address.dart';
import 'package:bagsak_ani/models/cart_item.dart';
import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/models/product.dart';

import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/auth/register_screen.dart';
import 'package:bagsak_ani/screens/cart/cart_screen.dart';
import 'package:bagsak_ani/screens/chat/chat_with_seller_screen.dart';
import 'package:bagsak_ani/screens/chat/conversations_screen.dart';
import 'package:bagsak_ani/screens/chekout/add_address_screen.dart';
import 'package:bagsak_ani/screens/chekout/checkout_screen.dart';
import 'package:bagsak_ani/screens/chekout/payment_method_screen.dart';
import 'package:bagsak_ani/screens/chekout/select_address_screen.dart';
import 'package:bagsak_ani/screens/home/categories_screen.dart';
import 'package:bagsak_ani/screens/home/home_screen.dart';
import 'package:bagsak_ani/screens/home/notification_screen.dart';
import 'package:bagsak_ani/screens/orders/order_confirmation_screen.dart';
import 'package:bagsak_ani/screens/orders/order_details_screen.dart';
import 'package:bagsak_ani/screens/orders/orders_screen.dart';
import 'package:bagsak_ani/screens/orders/track_order_screen.dart';
import 'package:bagsak_ani/screens/product/product_detail_screen.dart';
import 'package:bagsak_ani/screens/product/seller_shop_screen.dart';
import 'package:bagsak_ani/screens/profile/profile_screen.dart';
import 'package:bagsak_ani/screens/profile/policies_screen.dart';
import 'package:bagsak_ani/screens/profile/settings_screen.dart';
import 'package:bagsak_ani/screens/reviews/my_reviews_screen.dart';
import 'package:bagsak_ani/screens/reviews/write_review_screen.dart';
import 'package:bagsak_ani/screens/seller/become_a_seller_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_add_product_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_dashboard_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_edit_product_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_order_detail_screen.dart'
    as seller_detail;
import 'package:bagsak_ani/screens/seller/seller_orders_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_product_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_profile_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_registration_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_store_screen.dart';
import 'package:bagsak_ani/screens/seller/seller_shop_map_screen.dart';
import 'package:bagsak_ani/screens/seller/subscription_screen.dart';
import 'package:bagsak_ani/screens/stores/nearby_stores_screen.dart';
import 'package:bagsak_ani/widgets/pro_feature_guard.dart';
import 'package:bagsak_ani/screens/support/help_center_screen.dart';

import 'package:bagsak_ani/services/auth_provider.dart';

import 'responsive_overflow_test.dart'
    show hostApp, installFakeImageHttp, kLongProfile, kTestWidths, pumpAtWidth;

/// Every width BagSakAni claims to support, smallest phone through tablet and
/// desktop window.
const List<double> kScreenWidths = kTestWidths;

Product _product() => Product.fromJson({
      'id': 12,
      'name': 'Sweet Glutinous White Corn from the Highlands of Banate',
      'description':
          'Freshly harvested white corn, hand picked every morning and delivered the same day across the 4th District of Iloilo.',
      'price': '1234567.00',
      'original_price': '1500000.00',
      'bagsak_price': '999999.00',
      'quantity': '250.00',
      'unit': 'sack (50 kilograms)',
      'is_available': true,
      'category': 'Vegetables and Root Crops',
      'seller': {
        'id': 2,
        'shop_name': 'Villanueva-Porlas Integrated Family Farm and Trading',
        'address': 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo',
        'phone': '09171234567',
      },
    });

Order _order() => Order(
      id: 'BSA-2026-000001234',
      items: [CartItem(product: _product(), quantity: 12)],
      address: Address(
        id: '1',
        fullName: 'Precious Bernadette Villanueva-Porlas',
        phone: '+63 917 555 0123',
        province: 'Iloilo',
        city: 'Banate',
        barangay: 'Poblacion Norte',
        street: 'Purok 5, Sitio Malipayon, National Highway',
        postalCode: '5010',
      ),
      paymentMethod: 'Cash on Delivery (exact amount preferred)',
      transactionMethod: 'DELIVERY',
      subtotal: 14814804,
      shipping: 250,
      total: 14815054,
      sellerName: 'Villanueva-Porlas Integrated Family Farm and Trading',
    );

/// A seller's view of an order, built with every shape of image reference the
/// backend can hand us - a real URL, a relative media path, a blank field, the
/// string "null", and a URL with no host at all. None of them may surface an
/// error to the buyer or push the row off-screen.
seller_detail.SellerOrder _sellerOrder(String status) =>
    seller_detail.SellerOrder(
      orderId: 'BSA-2026-000001234-BANATE-ILOILO',
      date: DateTime(2026, 9, 12),
      status: status,
      buyerName: 'Precious Bernadette Villanueva-Porlas',
      buyerAddress:
          'Purok 5, Sitio Malipayon, National Highway, Barangay Poblacion '
          'Norte, Banate, Iloilo, Region VI, 5010',
      deliveryAddress:
          'Purok 5, Sitio Malipayon, National Highway, Barangay Poblacion '
          'Norte, Banate, Iloilo',
      deliveryInstructions:
          'Blue gate beside the sari-sari store, please call on arrival.',
      distanceKm: 12.4,
      deliveryFee: 250,
      paymentMethod: 'Cash on Delivery (exact amount preferred)',
      items: const [
        seller_detail.OrderItem(
          name: 'Sweet Glutinous White Corn from the Highlands of Banate',
          sellerName: 'Villanueva-Porlas Integrated Family Farm and Trading',
          location: 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo',
          pricePerUnit: 1234567,
          unit: 'sack (50 kilograms)',
          qty: 1250,
          imageUrl: 'https://example.test/storage/v1/object/public/corn.jpg',
        ),
        seller_detail.OrderItem(
          name: 'Kalabasa',
          sellerName: 'Villanueva-Porlas Integrated Family Farm and Trading',
          location: 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo',
          pricePerUnit: 45,
          unit: 'kg',
          qty: 3,
          imageUrl: '/media/products/kalabasa.jpg',
        ),
        seller_detail.OrderItem(
          name: 'Native Upland Rice, freshly milled this morning',
          sellerName: 'Villanueva-Porlas Integrated Family Farm and Trading',
          location: 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo',
          pricePerUnit: 78.5,
          unit: 'kg',
          qty: 25,
          imageUrl: '',
        ),
        seller_detail.OrderItem(
          name: 'Talong',
          sellerName: '',
          location: '',
          pricePerUnit: 60,
          unit: 'kg',
          qty: 2,
          imageUrl: 'null',
        ),
      ],
    );

/// Every screen that can be constructed without live navigation state.
Map<String, Widget Function()> screens() => {
      'LoginScreen': () => const LoginScreen(),
      'RegisterScreen': () => const RegisterScreen(),
      'HomeScreen': () => const HomeScreen(),
      // A tab, not a route: Home always hosts it inside its scroll view.
      'CategoriesScreen': () =>
          const SingleChildScrollView(child: CategoriesScreen()),
      'NotificationScreen': () => const NotificationScreen(),
      'CartScreen': () => const CartScreen(),
      'ConversationsScreen': () => const ConversationsScreen(),
      'ChatWithSellerScreen': () => const ChatWithSellerScreen(
            conversationId: 1,
            participantId: 2,
            sellerName: 'Precious Bernadette Villanueva-Porlas',
            shopName: 'Villanueva-Porlas Integrated Family Farm and Trading',
            productName: 'Sweet Glutinous White Corn from the Highlands',
            productPrice: '₱1234567',
          ),
      'CheckoutScreen': () => const CheckoutScreen(),
      'AddAddressScreen': () => const AddAddressScreen(),
      'SelectAddressScreen': () => const SelectAddressScreen(),
      'PaymentMethodScreen': () => const PaymentMethodScreen(
            selectedPlan: 'Premium Cooperative Plan',
            price: 199,
          ),
      'OrdersScreen': () => const OrdersScreen(),
      'OrderDetailsScreen': () => OrderDetailsScreen(order: _order()),
      'OrderConfirmationScreen': () => OrderConfirmationScreen(order: _order()),
      'TrackOrderScreen': () => TrackOrderScreen(order: _order()),
      'ProductDetailScreen': () => ProductDetailScreen(
            productId: 12,
            product: _product(),
            productName: _product().name,
            productPrice: '₱1234567',
            productUnit: 'sack (50 kilograms)',
            sellerName: 'Villanueva-Porlas Integrated Family Farm and Trading',
            sellerLocation: 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo',
            sellerRating: '4.9',
            productDescription: _product().description,
            stock: '250 sacks available',
          ),
      'SellerShopScreen': () => const SellerShopScreen(
            sellerId: 2,
            sellerName: 'Villanueva-Porlas Integrated Family Farm and Trading',
            sellerLocation: 'Purok 5, Barangay Poblacion Norte, Banate, Iloilo',
            sellerRating: '4.9',
          ),
      'ProfileScreen': () => const ProfileScreen(),
      'SettingsScreen': () => const SettingsScreen(),
      'PoliciesScreen': () => const PoliciesScreen(),
      'PoliciesScreenTermsOpen': () =>
          const PoliciesScreen(initialSectionId: PolicySectionId.terms),
      'MyReviewsScreen': () => const MyReviewsScreen(),
      'WriteReviewScreen': () => WriteReviewScreen(order: _order()),
      'HelpCenterScreen': () => const HelpCenterScreen(),
      'BecomeASellerScreen': () => const BecomeASellerScreen(),
      'SellerRegistrationScreen': () => const SellerRegistrationScreen(),
      'SellerDashboardScreen': () => const SellerDashboardScreen(),
      'SellerProductScreen': () => const SellerProductScreen(),
      'SellerAddProductScreen': () => const SellerAddProductScreen(),
      'SellerEditProductScreen': () => SellerEditProductScreen(product: _product()),
      'SellerOrdersScreen': () => const SellerOrdersScreen(),
      'SellerOrderDetailScreenPending': () =>
          seller_detail.SellerOrderDetailScreen(
            order: _sellerOrder('TO_PAY'),
          ),
      'SellerOrderDetailScreenPreparing': () =>
          seller_detail.SellerOrderDetailScreen(
            order: _sellerOrder('TO_SHIP'),
          ),
      'SellerOrderDetailScreenDelivered': () =>
          seller_detail.SellerOrderDetailScreen(
            order: _sellerOrder('COMPLETED'),
          ),
      'SellerProfileScreen': () => const SellerProfileScreen(),
      'SubscriptionScreen': () => const SubscriptionScreen(),
      'NearbyStoresScreen': () => const NearbyStoresScreen(),
      'SellerStoreScreen': () => const SellerStoreScreen(),
      'SellerShopMapScreen': () => const SellerShopMapScreen(),
      'ProFeatureGuardNearbyStores': () => ProFeatures.nearbyStoresGuard(),
      'ProFeatureGuardMyStore': () => ProFeatures.myStoreGuard(),
    };

void main() {
  installFakeImageHttp();

  setUp(() {
    authProvider.debugSeedUserData(kLongProfile, mode: 'seller');
  });

  group('No screen overflows at any supported width', () {
    for (final entry in screens().entries) {
      testWidgets(entry.key, (tester) async {
        for (final width in kScreenWidths) {
          await pumpAtWidth(tester, hostApp(entry.value()), width: width);
          expect(
            tester.takeException(),
            isNull,
            reason: '${entry.key} overflowed at ${width}px',
          );
        }
      });
    }
  });

  // People who set a large font on their phone: the app caps the combined
  // scale at AppTheme.maxTextScale (1.6), so that is the size to survive.
  group('No screen overflows at 360px with the largest text size', () {
    for (final entry in screens().entries) {
      testWidgets(entry.key, (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpAtWidth(tester, hostApp(entry.value()), width: 360);
        expect(
          tester.takeException(),
          isNull,
          reason: '${entry.key} overflowed at 360px with large text',
        );
      });
    }
  });
}
