import 'package:flutter/material.dart';

import 'choose_own_password_screen.dart';
import 'finish_profile_screen.dart';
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
///
/// An account that signed in with a temporary password the owner set goes
/// to [ChooseOwnPasswordScreen] first; it comes back here once done.
void openAccountHome(NavigatorState navigator, AuthProvider auth) {
  if (auth.mustChangePassword) {
    openChooseOwnPassword(navigator);
    return;
  }
  navigator.pushAndRemoveUntil(
    FadeScalePageRoute(builder: (_) => const SimpleHomeScreen()),
    (route) => false,
  );
  if (auth.needsSellerOnboarding) {
    navigator.push(FadeScalePageRoute(builder: (_) => const BecomeASellerScreen()));
  }
}

/// After a sign-in that finished outside the login screen (Google, an email
/// link) or at start-up: a new account that still needs its name, birth
/// date or Buyer/Seller goes to [FinishProfileScreen]; everyone else home.
void openAfterSignIn(NavigatorState navigator, AuthProvider auth) {
  if (auth.profileRequired) {
    navigator.pushAndRemoveUntil(
      FadeScalePageRoute(builder: (_) => const FinishProfileScreen()),
      (route) => false,
    );
    return;
  }
  if (auth.isLoggedIn) openAccountHome(navigator, auth);
}

/// "Choose your own password", alone on the stack (nothing to go back to).
void openChooseOwnPassword(NavigatorState navigator) {
  navigator.pushAndRemoveUntil(
    FadeScalePageRoute(builder: (_) => const ChooseOwnPasswordScreen()),
    (route) => false,
  );
}
