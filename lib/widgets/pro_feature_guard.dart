import 'package:flutter/material.dart';

import '../screens/seller/seller_subscription_screen.dart';
import '../services/subscription_service.dart';

/// The small `PRO` chip used beside locked navigation entries.
///
/// Kept deliberately plain and used sparingly — one badge per locked entry,
/// not sprinkled through the app.
class ProBadge extends StatelessWidget {
  final double fontSize;

  /// Prefixes the badge with a padlock, for navigation entries a free user
  /// can see but not open yet.
  final bool showLock;

  const ProBadge({super.key, this.fontSize = 9, this.showLock = false});

  static const Color _proGold = Color(0xFF8A6A12);
  static const Color _proGoldBg = Color(0xFFFDF3D6);
  static const Color _proGoldBorder = Color(0xFFE8CE84);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: fontSize * 0.7,
        vertical: fontSize * 0.22,
      ),
      decoration: BoxDecoration(
        color: _proGoldBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _proGoldBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLock) ...[
            Icon(Icons.lock_outline, size: fontSize + 1, color: _proGold),
            SizedBox(width: fontSize * 0.28),
          ],
          Text(
            'PRO',
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              color: _proGold,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

/// The single upgrade prompt shown wherever a free user reaches a Pro-only
/// feature, so no screen writes its own upgrade dialog.
///
/// Free users are never left wondering what a feature is: the entry point
/// stays visible in navigation, and tapping it lands here with an explanation
/// and a route into the *existing* subscription screen — there is no second
/// payment flow.
class ProFeatureGuard extends StatelessWidget {
  /// e.g. "Nearby Stores".
  final String featureName;

  /// One or two sentences on what the feature does.
  final String description;

  final IconData icon;

  /// Bullet points listing what unlocking gives the user.
  final List<String> benefits;

  /// Overrides the default route into the existing subscription screen.
  final VoidCallback? onUpgrade;

  const ProFeatureGuard({
    super.key,
    required this.featureName,
    required this.description,
    this.icon = Icons.lock_outline,
    this.benefits = const [],
    this.onUpgrade,
  });

  // Existing BagSakAni palette.
  static const Color darkGreen = Color(0xFF175B2A);
  static const Color lightGreen = Color(0xFFEAF4EB);
  static const Color background = Color(0xFFF8FAF8);
  static const Color textDark = Color(0xFF26352B);
  static const Color softText = Color(0xFF6B756E);
  static const Color softBorder = Color(0xFFD9E5DC);

  /// Sends the user into the subscription screen the app already has.
  void _upgrade(BuildContext context) {
    if (onUpgrade != null) {
      onUpgrade!();
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SellerSubscriptionScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              children: [
                _buildHeader(context),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: const BoxDecoration(
                                color: lightGreen,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(icon, size: 26, color: darkGreen),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.lock_outline,
                                          size: 16, color: softText),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          featureName,
                                          style: const TextStyle(
                                            fontSize: 19,
                                            fontWeight: FontWeight.w700,
                                            color: textDark,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      const ProBadge(),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 14),

                        Text(
                          description,
                          style: const TextStyle(
                            fontSize: 13.5,
                            color: softText,
                            height: 1.45,
                          ),
                        ),

                        const SizedBox(height: 16),

                        const Text(
                          'This feature is available with BagSakAni Pro.',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: textDark,
                          ),
                        ),

                        if (benefits.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: softBorder),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final benefit in benefits)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Icon(
                                          Icons.check_rounded,
                                          size: 17,
                                          color: darkGreen,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            benefit,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: textDark,
                                              height: 1.35,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],

                        const SizedBox(height: 24),

                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton(
                            onPressed: () => _upgrade(context),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: darkGreen,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(15),
                              ),
                            ),
                            child: const Text(
                              'Upgrade to Pro',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 10),

                        SizedBox(
                          width: double.infinity,
                          height: 46,
                          child: TextButton(
                            onPressed: () => Navigator.maybePop(context),
                            style: TextButton.styleFrom(
                              foregroundColor: softText,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(13),
                              ),
                            ),
                            child: const Text(
                              'Maybe Later',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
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

  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      height: 62,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: softBorder, width: 1)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.maybePop(context),
            splashRadius: 22,
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: darkGreen,
              size: 20,
            ),
          ),
          const SizedBox(width: 2),
          const Expanded(
            child: Text(
              'BagSakAni Pro',
              style: TextStyle(
                color: darkGreen,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The two Pro-gated map features, defined once so the lock screen, the
/// navigation badges and the subscription page all describe them identically.
class ProFeatures {
  const ProFeatures._();

  static const String nearbyStoresName = 'Nearby Stores';
  static const String nearbyStoresDescription =
      'Discover BagSakAni stores near your location and find sellers closer '
      'to you.';
  static const List<String> nearbyStoresBenefits = [
    'Nearby store map',
    'Find stores near you',
    'Distance from stores',
    'Interactive map',
    'Faster store discovery',
  ];

  static const String myStoreName = 'Add Your Store';
  static const String myStoreDescription =
      'Put your farm or store on the BagSakAni map so buyers can discover '
      'your business.';
  static const List<String> myStoreBenefits = [
    'Add your store location',
    'Appear on the Nearby Stores map',
    'Help nearby buyers discover your store',
    'Interactive store map',
  ];

  /// Lock screen for the buyer's Nearby Stores map.
  static ProFeatureGuard nearbyStoresGuard() => const ProFeatureGuard(
        featureName: nearbyStoresName,
        description: nearbyStoresDescription,
        icon: Icons.map_outlined,
        benefits: nearbyStoresBenefits,
      );

  /// Lock screen for the seller's store mapping.
  static ProFeatureGuard myStoreGuard() => const ProFeatureGuard(
        featureName: myStoreName,
        description: myStoreDescription,
        icon: Icons.storefront_outlined,
        benefits: myStoreBenefits,
      );
}

/// Routes to [proScreen] when the user holds an active Pro plan, and to the
/// matching [ProFeatureGuard] when they do not.
///
/// Wrapping (rather than branching at each call site) means the screen also
/// re-evaluates when a subscription is activated, so the feature unlocks the
/// moment payment completes — no logout, no manual refresh.
class ProGate extends StatefulWidget {
  final Widget Function() proScreen;
  final ProFeatureGuard Function() lockedScreen;

  const ProGate({
    super.key,
    required this.proScreen,
    required this.lockedScreen,
  });

  @override
  State<ProGate> createState() => _ProGateState();
}

class _ProGateState extends State<ProGate> {
  final SubscriptionService _service = subscriptionService;

  @override
  void initState() {
    super.initState();
    // The cached plan renders immediately; the backend is asked in the
    // background so a plan bought elsewhere, or one that lapsed, is picked up.
    _service.refreshProStatus();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        return _service.isPro ? widget.proScreen() : widget.lockedScreen();
      },
    );
  }
}
