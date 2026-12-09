import 'package:flutter/material.dart';

import '../seller/become_a_seller_screen.dart';
import '../simple/simple_home_screen.dart';
import '../../services/auth_provider.dart';
import '../../widgets/motion.dart';

/// Opens the home for the signed-in account, clearing the auth screens
/// behind it.
///
/// Everyone lands on [SimpleHomeScreen]: one home with big Sell and Buy
/// buttons instead of a Buyer/Seller mode switch. The buyer home and the
/// seller dashboard are opened from there.
///
/// Someone who signed up as a seller but has no application yet still gets
/// the seller setup opened on top (back returns to the home).
void openAccountHome(NavigatorState navigator, AuthProvider auth) {
  navigator.pushAndRemoveUntil(
    FadeScalePageRoute(builder: (_) => const SimpleHomeScreen()),
    (route) => false,
  );
  if (auth.needsSellerOnboarding) {
    navigator.push(FadeScalePageRoute(builder: (_) => const BecomeASellerScreen()));
  }
}
