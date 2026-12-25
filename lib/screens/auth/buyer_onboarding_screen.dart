import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/motion.dart';
import '../home/home_screen.dart';

/// Netflix-style 3-step visual account personalization:
///   1. Identify who they are (Household, Carinderia, Hotel, Reseller, ...)
///   2. What they usually need (Vegetables, Live Animals, Fish, ...)
///   3. How they usually buy (Per kilo/piece, Bulk/sako/crate, Both)
class BuyerOnboardingScreen extends StatefulWidget {
  const BuyerOnboardingScreen({super.key, this.fromSignup = false});

  final bool fromSignup;

  @override
  State<BuyerOnboardingScreen> createState() => _BuyerOnboardingScreenState();
}

class _BuyerOnboardingScreenState extends State<BuyerOnboardingScreen> {
  final _pages = PageController();
  int _step = 0;
  bool _saving = false;

  String _buyerType = 'HOUSEHOLD';
  final Set<String> _categories = {'vegetables'};
  String _buyingStyle = 'RETAIL';

  static const _roles = [
    _ChoiceTile(
      id: 'HOUSEHOLD',
      title: 'Household',
      subtitle: 'Daily home cooking & family meals',
      image: 'assets/images/onboarding/household.png',
      accent: Color(0xFF1F6E3D),
      accentEnd: Color(0xFF2E8B57),
      icon: Icons.home_rounded,
    ),
    _ChoiceTile(
      id: 'CARINDERIA',
      title: 'Carinderia / Eatery',
      subtitle: 'Fresh daily ingredients for your kitchen',
      image: 'assets/images/onboarding/carinderia.png',
      accent: Color(0xFFB45309),
      accentEnd: Color(0xFFD97706),
      icon: Icons.restaurant_rounded,
    ),
    _ChoiceTile(
      id: 'RESTAURANT',
      title: 'Restaurant',
      subtitle: 'Consistent quality for your menu',
      image: 'assets/images/onboarding/restaurant.png',
      accent: Color(0xFF7C2D12),
      accentEnd: Color(0xFFC2410C),
      icon: Icons.dining_rounded,
    ),
    _ChoiceTile(
      id: 'HOTEL',
      title: 'Hotel / Resort',
      subtitle: 'Scheduled farm supply at scale',
      image: 'assets/images/onboarding/hotel.png',
      accent: Color(0xFF1E3A5F),
      accentEnd: Color(0xFF2563EB),
      icon: Icons.hotel_rounded,
    ),
    _ChoiceTile(
      id: 'RESELLER',
      title: 'Sari-sari / Reseller',
      subtitle: 'Direct farm prices for resale',
      image: 'assets/images/onboarding/reseller.png',
      accent: Color(0xFF0F766E),
      accentEnd: Color(0xFF14B8A6),
      icon: Icons.storefront_rounded,
    ),
    _ChoiceTile(
      id: 'SCHOOL_FEEDING',
      title: 'School / Feeding',
      subtitle: 'Nutritious produce for groups',
      image: 'assets/images/onboarding/school_feeding.png',
      accent: Color(0xFF4338CA),
      accentEnd: Color(0xFF6366F1),
      icon: Icons.school_rounded,
    ),
  ];

  static const _needs = [
    _ChoiceTile(
      id: 'vegetables',
      title: 'Vegetables',
      subtitle: 'Tomatoes, greens, squash',
      image: 'assets/images/tomatoes.jpg',
      accent: Color(0xFF166534),
      accentEnd: Color(0xFF22C55E),
      icon: Icons.eco_rounded,
    ),
    _ChoiceTile(
      id: 'fruits',
      title: 'Fruits',
      subtitle: 'Mangoes, bananas, calamansi',
      image: 'assets/images/magoes.jpg',
      accent: Color(0xFFB45309),
      accentEnd: Color(0xFFF59E0B),
      icon: Icons.local_florist_rounded,
    ),
    _ChoiceTile(
      id: 'live_animals',
      title: 'Live Poultry & Livestock',
      subtitle: 'Live chicken, pigs, goats',
      image: 'assets/images/onboarding/live_animals.png',
      accent: Color(0xFF9A3412),
      accentEnd: Color(0xFFEA580C),
      icon: Icons.pets_rounded,
    ),
    _ChoiceTile(
      id: 'fresh_meat',
      title: 'Fresh Meat & Dressed Poultry',
      subtitle: 'Dressed chicken, pork, beef cuts',
      image: 'assets/images/onboarding/live_animals.png',
      accent: Color(0xFF991B1B),
      accentEnd: Color(0xFFEF4444),
      icon: Icons.restaurant_rounded,
    ),
    _ChoiceTile(
      id: 'fish',
      title: 'Fish & Seafood',
      subtitle: 'Bangus, tilapia, fresh catch',
      image: 'assets/images/onboarding/fish_seafood.png',
      accent: Color(0xFF0E7490),
      accentEnd: Color(0xFF06B6D4),
      icon: Icons.set_meal_rounded,
    ),
    _ChoiceTile(
      id: 'rice_grains',
      title: 'Rice & Grains',
      subtitle: 'Palay, corn, beans',
      image: 'assets/images/onboarding/rice_grains.png',
      accent: Color(0xFF854D0E),
      accentEnd: Color(0xFFCA8A04),
      icon: Icons.grass_rounded,
    ),
    _ChoiceTile(
      id: 'eggs_dairy',
      title: 'Eggs & Dairy',
      subtitle: 'Fresh eggs, salted eggs, milk',
      image: 'assets/images/onboarding/eggs_dairy.png',
      accent: Color(0xFF9D174D),
      accentEnd: Color(0xFFEC4899),
      icon: Icons.egg_rounded,
    ),
  ];

  static const _buyStyles = [
    _ChoiceTile(
      id: 'RETAIL',
      title: 'Per Kilo or Piece',
      subtitle: 'Flexible everyday quantities for home or small kitchens',
      image: 'assets/images/onboarding/retail.png',
      accent: Color(0xFF175B2A),
      accentEnd: Color(0xFF2E8B57),
      icon: Icons.shopping_basket_rounded,
    ),
    _ChoiceTile(
      id: 'BULK',
      title: 'Bulk (Sako, Crate, Kaing)',
      subtitle: 'Wholesale tiers & scheduled harvest drops',
      image: 'assets/images/onboarding/bulk.png',
      accent: Color(0xFF1E3A5F),
      accentEnd: Color(0xFF3B82F6),
      icon: Icons.inventory_2_rounded,
    ),
    _ChoiceTile(
      id: 'BOTH',
      title: 'Both Retail & Bulk',
      subtitle: 'Mix daily quantities and bulk harvest orders',
      image: 'assets/images/onboarding/both.png',
      accent: Color(0xFF0F766E),
      accentEnd: Color(0xFF14B8A6),
      icon: Icons.all_inclusive_rounded,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _loadCurrent();
  }

  Future<void> _loadCurrent() async {
    try {
      final raw = await apiService.get('/api/market/buyer-profile/');
      if (!mounted || raw is! Map) return;
      final cats = (raw['preferred_categories'] as List?)?.map((e) => '$e').where((e) => e.isNotEmpty).toSet();
      setState(() {
        if ((raw['buyer_type'] ?? '').toString().isNotEmpty) {
          _buyerType = '${raw['buyer_type']}';
        }
        if (cats != null && cats.isNotEmpty) {
          _categories
            ..clear()
            ..addAll(cats);
        }
        if ((raw['buying_style'] ?? '').toString().isNotEmpty) {
          _buyingStyle = '${raw['buying_style']}';
        }
      });
    } catch (_) {
      // Keep defaults if offline or first setup.
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    if (_step < 2) {
      setState(() => _step++);
      _pages.animateToPage(_step, duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
    } else {
      _saveAndContinue();
    }
  }

  void _back() {
    if (_step > 0) {
      setState(() => _step--);
      _pages.animateToPage(_step, duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
    } else {
      _finish();
    }
  }

  void _finish([bool saved = false]) {
    if (!mounted) return;
    if (widget.fromSignup) {
      Navigator.of(context).pushAndRemoveUntil(
        FadeScalePageRoute(builder: (_) => const HomeScreen()),
        (route) => false,
      );
    } else {
      Navigator.of(context).pop(saved);
    }
  }

  Future<void> _saveAndContinue() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await apiService.put('/api/market/buyer-profile/', body: {
        'buyer_type': _buyerType,
        'preferred_categories': _categories.toList(),
        'buying_style': _buyingStyle,
        'onboarding_completed': true,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: const Text('Preferences saved! Your recommendations are ready.'),
          backgroundColor: AppColors.primaryGreen,
        ),
      );
      _finish(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text('Could not save preferences right now: $e'),
          backgroundColor: AppColors.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final titles = [
      'Who are you buying for?',
      'What do you usually need?',
      'How do you usually buy?',
    ];
    final subtitles = [
      'Pick one so we can tailor harvest sizes and prices.',
      'Select as many as you like (${_categories.length} selected).',
      'Choose how you prefer to order from local farms.',
    ];

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: AppBar(
        leading: IconButton(
          icon: Icon(_step == 0 && !widget.fromSignup ? Icons.close : Icons.arrow_back),
          onPressed: _saving ? null : _back,
        ),
        title: Text('Step ${_step + 1} of 3'),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => _finish(false),
            child: const Text('Skip'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
              child: LinearProgressIndicator(
                value: (_step + 1) / 3,
                minHeight: 6,
                borderRadius: BorderRadius.circular(99),
                color: AppColors.primaryGreen,
                backgroundColor: AppColors.border,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titles[_step],
                    style: TextStyle(
                      fontSize: AppTextSize.headline,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitles[_step],
                    style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _buildGrid(_roles, (id) => _buyerType == id, (id) => setState(() => _buyerType = id)),
                  _buildGrid(
                    _needs,
                    (id) => _categories.contains(id),
                    (id) => setState(() {
                      if (_categories.contains(id)) {
                        _categories.remove(id);
                      } else {
                        _categories.add(id);
                      }
                    }),
                  ),
                  _buildList(_buyStyles, (id) => _buyingStyle == id, (id) => setState(() => _buyingStyle = id)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpace.lg),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: (_saving || (_step == 1 && _categories.isEmpty)) ? null : _next,
                  child: _saving
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                        )
                      : Text(
                          _step < 2 ? 'Continue' : 'See Recommended for You',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGrid(
    List<_ChoiceTile> items,
    bool Function(String id) isSelected,
    void Function(String id) onTap,
  ) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.lg),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.92,
      ),
      itemCount: items.length,
      itemBuilder: (_, i) {
        final item = items[i];
        final selected = isSelected(item.id);
        return _VisualCard(item: item, selected: selected, onTap: () => onTap(item.id));
      },
    );
  }

  Widget _buildList(
    List<_ChoiceTile> items,
    bool Function(String id) isSelected,
    void Function(String id) onTap,
  ) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.lg),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (_, i) {
        final item = items[i];
        final selected = isSelected(item.id);
        return SizedBox(
          height: 132,
          child: _VisualCard(item: item, selected: selected, onTap: () => onTap(item.id)),
        );
      },
    );
  }
}

class _ChoiceTile {
  const _ChoiceTile({
    required this.id,
    required this.title,
    required this.subtitle,
    this.image,
    required this.accent,
    required this.accentEnd,
    required this.icon,
  });

  final String id;
  final String title;
  final String subtitle;
  final String? image;
  final Color accent;
  final Color accentEnd;
  final IconData icon;
}

class _VisualCard extends StatelessWidget {
  const _VisualCard({required this.item, required this.selected, required this.onTap});

  final _ChoiceTile item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(
              color: selected ? AppColors.primaryGreen : AppColors.border,
              width: selected ? 3 : 1,
            ),
            gradient: item.image == null
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [item.accent, item.accentEnd],
                  )
                : null,
            image: item.image != null
                ? DecorationImage(
                    image: AssetImage(item.image!),
                    fit: BoxFit.cover,
                    colorFilter: ColorFilter.mode(
                      Colors.black.withValues(alpha: selected ? 0.32 : 0.48),
                      BlendMode.darken,
                    ),
                  )
                : null,
          ),
          child: Stack(
            children: [
              if (item.image == null)
                Positioned(
                  right: -14,
                  bottom: 18,
                  child: Icon(
                    item.icon,
                    size: 92,
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(item.icon, color: Colors.white, size: 22),
                        ),
                        const Spacer(),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: selected ? AppColors.primaryGreen : Colors.black38,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: selected
                              ? const Icon(Icons.check, color: Colors.white, size: 16)
                              : null,
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      item.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
