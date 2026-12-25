import '../../widgets/no_break_text.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../localization/l10n.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../services/read_aloud/read_aloud_service.dart';
import '../../widgets/read_aloud_button.dart';
import '../auth/buyer_onboarding_screen.dart';
import '../home/home_screen.dart';
import '../orders/orders_screen.dart';
import '../profile/language_screen.dart';
import '../profile/profile_screen.dart';
import '../seller/become_a_seller_screen.dart';
import '../seller/seller_application_status_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../seller/seller_navigation.dart';
import 'quick_sell_screen.dart';
import 'what_i_need_screen.dart';

/// The one home for everybody. No Buyer/Seller mode switch: two big picture
/// buttons, Sell and Buy, then "What I need" and "My harvest". The older
/// buyer home and seller dashboard are still reached from here.
class SimpleHomeScreen extends StatefulWidget {
  const SimpleHomeScreen({super.key, this.opener});

  /// Opens a screen; tests replace it to see where a button leads.
  final void Function(BuildContext context, Widget screen)? opener;

  /// Where Sell and My harvest lead for this account: an approved seller
  /// sells; anyone else applies first (or sees the application status).
  static Widget sellerEntry(AuthProvider auth, {required Widget approved}) {
    if (auth.isSellerApproved || auth.isSeller) return approved;
    if (auth.isSellerPending || auth.isSellerRejected) return const SellerApplicationStatusScreen();
    return const BecomeASellerScreen();
  }

  @override
  State<SimpleHomeScreen> createState() => _SimpleHomeScreenState();
}

class _SimpleHomeScreenState extends State<SimpleHomeScreen> {
  static bool _checkedOnboardingThisSession = false;

  @override
  void initState() {
    super.initState();
    if (widget.opener == null && !_checkedOnboardingThisSession) {
      _checkedOnboardingThisSession = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowOnboarding());
    }
  }

  Future<void> _maybeShowOnboarding() async {
    try {
      final raw = await apiService.get('/api/market/buyer-profile/');
      if (!mounted || raw is! Map) return;
      if (raw['onboarding_completed'] != true) {
        _open(context, const BuyerOnboardingScreen());
      }
    } catch (_) {
      // Ignore if offline or guest.
    }
  }

  void _open(BuildContext context, Widget screen) {
    if (widget.opener != null) return widget.opener!(context, screen);
    Navigator.of(context).push(MaterialPageRoute(
      // My harvest's tab finds the dashboard again by this name.
      settings: screen is SellerDashboardScreen ? const RouteSettings(name: kSellerDashboardRoute) : null,
      builder: (_) => screen,
    ));
  }

  Future<void> _openSeller(BuildContext context, Widget approvedScreen) async {
    final auth = context.read<AuthProvider>();
    final target = SimpleHomeScreen.sellerEntry(auth, approved: approvedScreen);
    if (identical(target, approvedScreen)) await auth.switchMode('seller');
    if (context.mounted) _open(context, target);
  }

  Future<void> _openBuyer(BuildContext context, Widget screen) async {
    final auth = context.read<AuthProvider>();
    await auth.switchMode('buyer');
    if (context.mounted) _open(context, screen);
  }

  List<SpeechPart> _speech(String name) => [
        if (name.isNotEmpty) TextPart(name),
        PhrasePart('home.title', (s) => s.simpleHomeQuestion),
        PhrasePart('home.sell', (s) => s.simpleHomeSellSpoken),
        PhrasePart('home.buy', (s) => s.simpleHomeBuySpoken),
        PhrasePart('home.need', (s) => s.simpleHomeNeedSpoken),
        PhrasePart('home.harvest', (s) => s.simpleHomeHarvestSpoken),
      ];

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final name = auth.displayName.trim();
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('BagsakAni'),
        actions: [
          IconButton(
            key: const ValueKey('home-language'),
            iconSize: 28,
            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
            tooltip: l10n.language,
            icon: const Icon(Icons.translate_rounded),
            onPressed: () => _open(context, const LanguageScreen()),
          ),
          ReadAloudButton(parts: () => _speech(name)),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (name.isNotEmpty)
              Text(l10n.simpleHomeHello(name), style: textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(l10n.simpleHomeQuestion, style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _BigChoice(
                    key: const ValueKey('home-sell'),
                    icon: Icons.agriculture_rounded,
                    label: l10n.simpleHomeSell,
                    color: AppColors.primaryGreen,
                    foreground: AppColors.onPrimary,
                    onTap: () => _openSeller(context, const QuickSellScreen()),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _BigChoice(
                    key: const ValueKey('home-buy'),
                    icon: Icons.shopping_basket_rounded,
                    label: l10n.simpleHomeBuy,
                    // Amber is only for warnings (owner 2026-12-10): Buy is
                    // the light leaf tint, Sell the leafy green.
                    color: AppColors.elevatedSurface,
                    foreground: AppColors.primaryGreen,
                    outline: AppColors.lightAccent,
                    onTap: () => _openBuyer(context, const HomeScreen()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _Entry(
              key: const ValueKey('home-need'),
              icon: Icons.checklist_rounded,
              label: l10n.simpleHomeNeed,
              hint: l10n.simpleHomeNeedHint,
              onTap: () => _openBuyer(context, const WhatINeedScreen()),
            ),
            const SizedBox(height: 10),
            _Entry(
              key: const ValueKey('home-personalize'),
              icon: Icons.auto_awesome_rounded,
              label: 'Personalize my feed',
              hint: 'Choose your buyer type, produce & buying style',
              onTap: () => _open(context, const BuyerOnboardingScreen()),
            ),
            // My harvest only once there is a farm (or an application) to
            // show; before that, Sell is the one way in.
            if (auth.isSeller || auth.hasSellerApplication) ...[
            const SizedBox(height: 10),
            _Entry(
              key: const ValueKey('home-harvest'),
              icon: Icons.inventory_2_rounded,
              label: l10n.simpleHomeHarvest,
              hint: l10n.simpleHomeHarvestHint,
              onTap: () => _openSeller(context, const SellerDashboardScreen()),
            ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _Entry(
                    key: const ValueKey('home-orders'),
                    icon: Icons.receipt_long_rounded,
                    label: l10n.orders,
                    onTap: () => _open(context, const OrdersScreen()),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Entry(
                    key: const ValueKey('home-profile'),
                    icon: Icons.person_rounded,
                    label: l10n.profile,
                    onTap: () => _open(context, const ProfileScreen()),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BigChoice extends StatelessWidget {
  const _BigChoice({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.foreground,
    this.outline,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final Color foreground;
  final Color? outline;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: color,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: outline == null ? BorderSide.none : BorderSide(color: outline!, width: 2),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: SizedBox(
            height: 170,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: foreground.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 52, color: foreground),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: TextStyle(color: foreground, fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({super.key, required this.icon, required this.label, this.hint, required this.onTap});
  final IconData icon;
  final String label;
  final String? hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 28, color: AppColors.primaryGreen),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      NoBreakText(
                        label,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryText,
                        ),
                      ),
                      if (hint != null)
                        Text(
                          hint!,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.secondaryText),
                        ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 28, color: AppColors.secondaryText),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
