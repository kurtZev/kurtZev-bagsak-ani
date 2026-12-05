import 'package:flutter/material.dart';

import '../home/home_screen.dart';
import '../seller/become_a_seller_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../../services/auth_provider.dart';
import '../../widgets/motion.dart';

/// Opens the experience that matches the signed-in account, clearing the
/// auth screens behind it. Decided from the backend's user payload held by
/// [AuthProvider] (role and seller status), never from sign-up UI state:
///
/// * approved seller in Seller Mode -> Seller Dashboard
/// * signed up as a seller, no application yet -> buyer home with the
///   existing seller setup opened on top (back returns to the home)
/// * everyone else -> buyer home
void openAccountHome(NavigatorState navigator, AuthProvider auth) {
  final bool sellerHome = auth.isSellerMode && auth.isSeller;
  navigator.pushAndRemoveUntil(
    FadeScalePageRoute(
      builder: (_) => sellerHome ? const SellerDashboardScreen() : const HomeScreen(),
    ),
    (route) => false,
  );
  if (!sellerHome && auth.needsSellerOnboarding) {
    navigator.push(FadeScalePageRoute(builder: (_) => const BecomeASellerScreen()));
  }
}
