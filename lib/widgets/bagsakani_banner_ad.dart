import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:provider/provider.dart';

import '../services/ads_service.dart';
import '../services/auth_provider.dart';
import '../services/subscription_service.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// An anchored adaptive AdMob banner sized to the width it is given.
///
/// Renders nothing for users who shouldn't see ads (see
/// [AdsService.shouldShowAds]) and nothing when the ad fails to load, so it
/// can sit inside any scrolling column without disturbing the layout.
class BagsakAniBannerAd extends StatelessWidget {
  const BagsakAniBannerAd({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return ListenableBuilder(
      listenable: subscriptionService,
      builder: (context, _) {
        final show = adsService.shouldShowAds(auth: auth, subscription: subscriptionService);
        // Unmounting the slot disposes its ad, e.g. right after an upgrade.
        return show ? const _BannerSlot() : const SizedBox.shrink();
      },
    );
  }
}

class _BannerSlot extends StatefulWidget {
  const _BannerSlot();

  @override
  State<_BannerSlot> createState() => _BannerSlotState();
}

class _BannerSlotState extends State<_BannerSlot> {
  BannerAd? _ad;
  AdSize? _size;
  bool _loaded = false;
  bool _failed = false;
  int? _requestedWidth;

  /// Bumped per load so a slow, superseded request can't install its ad.
  int _generation = 0;

  @override
  void dispose() {
    _generation++;
    _ad?.dispose();
    super.dispose();
  }

  void _scheduleLoad(int width) {
    if (width == _requestedWidth) return;
    _requestedWidth = width;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load(width);
    });
  }

  Future<void> _load(int width) async {
    final unitId = adsService.bannerAdUnitId;
    if (unitId == null) return;

    final generation = ++_generation;
    _ad?.dispose();
    _ad = null;

    AdSize? size;
    try {
      size = await AdSize.getLargeAnchoredAdaptiveBannerAdSize(width);
    } catch (_) {
      size = null;
    }
    if (!mounted || generation != _generation) return;
    if (size == null) {
      setState(() => _failed = true);
      return;
    }

    setState(() {
      _size = size;
      _loaded = false;
      _failed = false;
    });

    final ad = BannerAd(
      adUnitId: unitId,
      size: size,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (ad) {
          if (!mounted || generation != _generation) {
            ad.dispose();
            return;
          }
          setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
          debugPrint('Banner ad failed to load: ${error.code} ${error.message}');
          if (!mounted || generation != _generation) return;
          setState(() {
            _ad = null;
            _loaded = false;
            _failed = true;
          });
        },
      ),
    );
    _ad = ad;
    try {
      await ad.load();
    } catch (e) {
      debugPrint('Banner ad load error: $e');
      if (generation == _generation) {
        ad.dispose();
        _ad = null;
        if (mounted) setState(() => _failed = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth.truncate()
            : MediaQuery.sizeOf(context).width.truncate();
        if (width <= 0) return const SizedBox.shrink();
        _scheduleLoad(width);

        final size = _size;
        if (_failed || size == null) return const SizedBox.shrink();

        final ad = _ad;
        return Padding(
          padding: const EdgeInsets.only(top: AppSpace.lg),
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Container(
                width: size.width.toDouble(),
                height: size.height.toDouble(),
                color: AppColors.surface,
                alignment: Alignment.center,
                // Keeps the banner's space reserved while it loads, so the
                // content above doesn't jump when it arrives.
                child: _loaded && ad != null
                    ? AdWidget(ad: ad)
                    : Text(
                        l10n.ad,
                        style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}
