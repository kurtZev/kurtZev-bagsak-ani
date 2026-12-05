import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../responsive_layout.dart';
import 'skeleton.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Screen-level skeletons. Each one mirrors the footprint of the real widget it
/// stands in for (same card shape, padding and line heights) so nothing jumps
/// when the data lands. None of them draws text, prices or images.

// ---------------------------------------------------------------------------
// PRODUCTS
// ---------------------------------------------------------------------------

/// Mirrors [ProductCard]: image, name, seller line, price and cart button.
class SkeletonProductCard extends StatelessWidget {
  const SkeletonProductCard({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
        elevation: 2,
        child: const Padding(
          padding: EdgeInsets.all(AppSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: SkeletonBox(width: double.infinity, radius: 10)),
              SizedBox(height: AppSpace.sm),
              SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.85),
              SkeletonText(fontSize: AppTextSize.caption, widthFactor: 0.55),
              SizedBox(height: AppSpace.sm),
              Row(
                children: [
                  Expanded(child: SkeletonText(fontSize: AppTextSize.bodyLarge, widthFactor: 0.5)),
                  SizedBox(width: AppSpace.xs),
                  SkeletonBox(width: 44, height: 44, radius: 12),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A non-scrolling grid of [SkeletonProductCard]s laid out with the same
/// [gridDelegate] as the real product grid it replaces.
class SkeletonProductGrid extends StatelessWidget {
  final SliverGridDelegate gridDelegate;
  final int itemCount;

  const SkeletonProductGrid({
    super.key,
    required this.gridDelegate,
    this.itemCount = 6,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.loadingProducts,
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: itemCount,
        gridDelegate: gridDelegate,
        itemBuilder: (_, _) => const SkeletonProductCard(),
      ),
    );
  }
}

/// Placeholder pills for a row of category / filter chips.
class SkeletonChips extends StatelessWidget {
  final int count;
  final double height;

  const SkeletonChips({super.key, this.count = 5, this.height = 44});

  static const _widths = [72.0, 96.0, 84.0, 110.0, 78.0, 92.0];

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.loadingCategories,
      child: Wrap(
        spacing: 8,
        runSpacing: 10,
        children: [
          for (var i = 0; i < count; i++)
            SkeletonBox(
              width: _widths[i % _widths.length],
              height: height,
              radius: height / 2,
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// GENERIC LIST
// ---------------------------------------------------------------------------

/// Repeats [itemBuilder] [itemCount] times in a non-interactive list under a
/// single shimmer. [physics] defaults to always-scrollable so pull-to-refresh
/// wrappers keep working while the skeleton is up.
class SkeletonList extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsetsGeometry? padding;
  final Widget? separator;
  final String semanticLabel;

  const SkeletonList({
    super.key,
    required this.itemBuilder,
    this.itemCount = 6,
    this.padding,
    this.separator,
    this.semanticLabel = 'Loading',
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: semanticLabel,
      child: ListView.separated(
        padding: padding,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: itemCount,
        separatorBuilder: (_, _) => separator ?? const SizedBox.shrink(),
        itemBuilder: itemBuilder,
      ),
    );
  }
}

/// A short, non-scrolling stack of skeleton rows for sections embedded in a
/// larger scroll view (dashboard, shop reviews).
class SkeletonColumn extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final String semanticLabel;

  const SkeletonColumn({
    super.key,
    required this.itemBuilder,
    this.itemCount = 3,
    this.semanticLabel = 'Loading',
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: semanticLabel,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < itemCount; i++) itemBuilder(context, i),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// ORDERS
// ---------------------------------------------------------------------------

/// Mirrors the buyer / seller order card: thumbnail, name, status pill,
/// total row and action button.
class SkeletonOrderCard extends StatelessWidget {
  final bool showImage;
  final bool showAction;

  const SkeletonOrderCard({
    super.key,
    this.showImage = true,
    this.showAction = true,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpace.md),
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showImage) ...[
              const SkeletonBox(width: 76, height: 76, radius: 12),
              const SizedBox(width: AppSpace.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.8),
                  const SkeletonText(fontSize: AppTextSize.small, widthFactor: 0.5),
                  const SizedBox(height: AppSpace.sm),
                  const SkeletonBox(width: 86, height: 26, radius: 12),
                  const SizedBox(height: AppSpace.sm),
                  const Row(
                    children: [
                      SkeletonText(width: 40, fontSize: AppTextSize.body),
                      Spacer(),
                      SkeletonText(width: 64, fontSize: AppTextSize.bodyLarge),
                    ],
                  ),
                  if (showAction) ...[
                    const SizedBox(height: AppSpace.sm),
                    const Align(
                      alignment: Alignment.centerRight,
                      child: SkeletonBox(width: 112, height: 40, radius: 12),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// MESSAGES & NOTIFICATIONS
// ---------------------------------------------------------------------------

/// Mirrors a conversation [ListTile]: avatar, name, timestamp, last message.
class SkeletonMessageTile extends StatelessWidget {
  const SkeletonMessageTile({super.key});

  @override
  Widget build(BuildContext context) {
    return const SkeletonShimmer(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
        child: Row(
          children: [
            SkeletonCircle(size: 52),
            SizedBox(width: AppSpace.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: SkeletonText(fontSize: AppTextSize.bodyLarge, widthFactor: 0.6)),
                      SizedBox(width: AppSpace.md),
                      SkeletonText(width: 36, fontSize: AppTextSize.caption),
                    ],
                  ),
                  SizedBox(height: AppSpace.xs),
                  SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.85),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mirrors a notification row: round icon, title, message, timestamp.
class SkeletonNotificationTile extends StatelessWidget {
  const SkeletonNotificationTile({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Container(
        color: AppColors.surface,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonCircle(size: 44),
            SizedBox(width: AppSpace.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.65),
                  SizedBox(height: AppSpace.xxs),
                  SkeletonText(fontSize: AppTextSize.body, lines: 2, lastLineFactor: 0.7),
                  SizedBox(height: AppSpace.xs),
                  SkeletonText(width: 70, fontSize: AppTextSize.caption),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Alternating chat bubbles shown while a conversation's history loads.
class SkeletonChatBubbles extends StatelessWidget {
  final int count;

  const SkeletonChatBubbles({super.key, this.count = 7});

  static const _widthFactors = [0.55, 0.42, 0.62, 0.35, 0.5, 0.45, 0.58];

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.loadingMessages,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          return ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
            physics: const NeverScrollableScrollPhysics(),
            itemCount: count,
            itemBuilder: (context, index) {
              final isMine = index.isOdd;
              final factor = _widthFactors[index % _widthFactors.length];
              return Align(
                alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.md),
                  child: SkeletonBox(
                    width: maxWidth * factor,
                    height: index % 3 == 0 ? 58 : 40,
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(AppRadius.lg),
                      topRight: const Radius.circular(AppRadius.lg),
                      bottomLeft: Radius.circular(isMine ? 14 : 3),
                      bottomRight: Radius.circular(isMine ? 3 : 14),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// REVIEWS
// ---------------------------------------------------------------------------

/// A review row: avatar, name + stars, two lines of comment.
class SkeletonReviewTile extends StatelessWidget {
  const SkeletonReviewTile({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpace.md),
        padding: const EdgeInsets.all(AppSpace.lg),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: AppColors.border),
        ),
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonCircle(size: 40),
            SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.5),
                  SkeletonText(width: 90, fontSize: AppTextSize.body),
                  SizedBox(height: AppSpace.xs),
                  SkeletonText(fontSize: AppTextSize.body, lines: 2),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// CART
// ---------------------------------------------------------------------------

/// Mirrors [CartItemCard]: checkbox, thumbnail, name, prices, quantity row.
class SkeletonCartItem extends StatelessWidget {
  const SkeletonCartItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Card(
        elevation: 0,
        color: AppColors.surface,
        margin: const EdgeInsets.only(bottom: AppSpace.md),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: AppColors.border),
        ),
        child: const Padding(
          padding: EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.md, AppSpace.md, AppSpace.sm),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Checkbox footprint.
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(child: SkeletonBox(width: 18, height: 18, radius: 3)),
                  ),
                  SkeletonBox(width: 64, height: 64, radius: 8),
                  SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.8),
                        SizedBox(height: AppSpace.xxs),
                        SkeletonText(fontSize: AppTextSize.small, widthFactor: 0.45),
                        SkeletonText(fontSize: AppTextSize.bodyLarge, widthFactor: 0.35),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: AppSpace.sm),
              Row(
                children: [
                  SizedBox(width: AppSpace.md),
                  SkeletonText(width: 72, fontSize: AppTextSize.body),
                  Spacer(),
                  SkeletonBox(width: 40, height: 40, radius: 10),
                  SizedBox(width: 44),
                  SkeletonBox(width: 40, height: 40, radius: 10),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The order-summary panel of the cart (subtotal lines + checkout button).
/// Set [framed] to false when the screen already draws the panel's card.
class SkeletonOrderSummary extends StatelessWidget {
  final bool framed;

  const SkeletonOrderSummary({super.key, this.framed = true});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.loadingOrderSummary,
      child: Container(
        padding: framed ? const EdgeInsets.all(AppSpace.lg) : EdgeInsets.zero,
        decoration: framed
            ? BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(color: AppColors.border),
              )
            : null,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonText(width: 120, fontSize: AppTextSize.bodyLarge),
            SizedBox(height: AppSpace.md),
            Row(children: [SkeletonText(width: 80), Spacer(), SkeletonText(width: 60)]),
            SizedBox(height: AppSpace.sm),
            Row(children: [SkeletonText(width: 60, fontSize: AppTextSize.bodyLarge), Spacer(), SkeletonText(width: 80, fontSize: AppTextSize.title)]),
            SizedBox(height: AppSpace.lg),
            SkeletonBox(width: double.infinity, height: 52, radius: 12),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// SHOP / PROFILE
// ---------------------------------------------------------------------------

/// Mirrors the centered shop header on the seller shop page: round photo,
/// shop name, rating, location, followers and the Follow / Chat buttons.
class SkeletonShopHeader extends StatelessWidget {
  const SkeletonShopHeader({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.loadingShop,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SkeletonCircle(size: 80),
          SizedBox(height: AppSpace.md),
          SkeletonText(width: 170, fontSize: AppTextSize.title, alignment: Alignment.center),
          SizedBox(height: AppSpace.sm),
          SkeletonBox(width: 110, height: 26, radius: 13),
          SizedBox(height: AppSpace.sm),
          SkeletonText(width: 190, fontSize: AppTextSize.body, alignment: Alignment.center),
          SizedBox(height: AppSpace.sm),
          SkeletonText(width: 90, fontSize: AppTextSize.body, alignment: Alignment.center),
          SizedBox(height: AppSpace.lg),
          Row(
            children: [
              Expanded(child: SkeletonBox(height: 48, radius: 12)),
              SizedBox(width: AppSpace.md),
              Expanded(child: SkeletonBox(height: 48, radius: 12)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Mirrors the My Account header: avatar, name, email and Edit button, plus a
/// few menu rows.
class SkeletonProfile extends StatelessWidget {
  final int menuItems;

  const SkeletonProfile({super.key, this.menuItems = 4});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.loadingProfile,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SkeletonCircle(size: 92),
          const SizedBox(height: AppSpace.md),
          const SkeletonText(width: 160, fontSize: AppTextSize.headline, alignment: Alignment.center),
          const SizedBox(height: AppSpace.xxs),
          const SkeletonText(width: 200, fontSize: AppTextSize.body, alignment: Alignment.center),
          const SizedBox(height: AppSpace.lg),
          const SkeletonBox(width: 150, height: 44, radius: 12),
          const SizedBox(height: AppSpace.xl),
          for (var i = 0; i < menuItems; i++)
            Container(
              margin: const EdgeInsets.only(bottom: AppSpace.md),
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(color: AppColors.border),
              ),
              child: const Row(
                children: [
                  SkeletonBox(width: 26, height: 26, radius: 6),
                  SizedBox(width: AppSpace.lg),
                  Expanded(child: SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.5)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// SELLER DASHBOARD
// ---------------------------------------------------------------------------

/// A stat value still on its way, sized like the 20pt figure it replaces.
class SkeletonStatValue extends StatelessWidget {
  final double width;
  final Alignment alignment;

  const SkeletonStatValue({
    super.key,
    this.width = 64,
    this.alignment = Alignment.centerLeft,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Align(
        alignment: alignment,
        child: SkeletonText(width: width, fontSize: AppTextSize.title),
      ),
    );
  }
}

/// A grid of analytics cards (icon + label + value) for dashboards that have
/// nothing to show yet.
class SkeletonDashboard extends StatelessWidget {
  final int cards;

  const SkeletonDashboard({super.key, this.cards = 4});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.loadingDashboard,
      child: ResponsiveWrapGrid(
        minItemWidth: 160,
        spacing: 12,
        runSpacing: 12,
        children: [
          for (var i = 0; i < cards; i++)
            Container(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.lg, horizontal: AppSpace.md),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(color: AppColors.border),
              ),
              child: const Row(
                children: [
                  SkeletonBox(width: 42, height: 42, radius: 10),
                  SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.7),
                        SizedBox(height: AppSpace.xs),
                        SkeletonText(fontSize: AppTextSize.title, widthFactor: 0.5),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// PRODUCT DETAIL
// ---------------------------------------------------------------------------

/// The information column of the product page: title, price, seller row,
/// option chips, quantity control and description.
class SkeletonProductDetailInfo extends StatelessWidget {
  const SkeletonProductDetailInfo({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.loadingProduct,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SkeletonText(fontSize: AppTextSize.headline, widthFactor: 0.75),
          SizedBox(height: AppSpace.sm),
          SkeletonText(width: 120, fontSize: AppTextSize.display),
          SizedBox(height: AppSpace.xs),
          SkeletonText(width: 70, fontSize: AppTextSize.body),
          SizedBox(height: AppSpace.lg),
          // Seller
          Row(
            children: [
              SkeletonCircle(size: 44),
              SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.5),
                    SkeletonText(fontSize: AppTextSize.small, widthFactor: 0.7),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: AppSpace.lg),
          // Options (unit / colour)
          SkeletonText(width: 80, fontSize: AppTextSize.body),
          SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SkeletonBox(width: 70, height: 38, radius: 19),
              SkeletonBox(width: 86, height: 38, radius: 19),
              SkeletonBox(width: 64, height: 38, radius: 19),
            ],
          ),
          SizedBox(height: AppSpace.lg),
          // Quantity
          Row(
            children: [
              SkeletonText(width: 70, fontSize: AppTextSize.body),
              Spacer(),
              SkeletonBox(width: 124, height: 44, radius: 12),
            ],
          ),
          SizedBox(height: AppSpace.lg),
          // Description
          SkeletonText(width: 100, fontSize: AppTextSize.bodyLarge),
          SizedBox(height: AppSpace.sm),
          SkeletonText(fontSize: AppTextSize.body, lines: 4),
        ],
      ),
    );
  }
}

/// Mirrors the product page action bar: chat button + two main buttons.
class SkeletonActionButtons extends StatelessWidget {
  const SkeletonActionButtons({super.key});

  @override
  Widget build(BuildContext context) {
    return const SkeletonShimmer(
      child: Row(
        children: [
          SkeletonBox(width: 52, height: 52, radius: 12),
          SizedBox(width: AppSpace.md),
          Expanded(child: SkeletonBox(height: 52, radius: 12)),
          SizedBox(width: AppSpace.md),
          Expanded(child: SkeletonBox(height: 52, radius: 12)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// GENERIC CARD
// ---------------------------------------------------------------------------

/// A bordered list card with a square thumbnail and three text lines (store
/// lists, simple record rows).
class SkeletonListCard extends StatelessWidget {
  final double thumbnailSize;

  const SkeletonListCard({super.key, this.thumbnailSize = 64});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpace.md),
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            SkeletonBox(width: thumbnailSize, height: thumbnailSize, radius: 10),
            const SizedBox(width: AppSpace.md),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonText(fontSize: AppTextSize.body, widthFactor: 0.7),
                  SizedBox(height: AppSpace.xxs),
                  SkeletonText(fontSize: AppTextSize.small, widthFactor: 0.9),
                  SizedBox(height: AppSpace.xxs),
                  SkeletonText(fontSize: AppTextSize.small, widthFactor: 0.4),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// AI FRESHNESS SCANNER
// ---------------------------------------------------------------------------

/// Where the freshness result will appear, while the AI is still analysing.
/// Shapes only — it never shows a status, score or confidence, so nothing on
/// it can be read as a verdict before the real one arrives.
class SkeletonFreshnessResult extends StatelessWidget {
  const SkeletonFreshnessResult({super.key});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: l10n.analyzingFreshness2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SkeletonText(width: 110, fontSize: AppTextSize.caption),
          SizedBox(height: AppSpace.sm),
          Row(
            children: [
              SkeletonCircle(size: 20),
              SizedBox(width: AppSpace.sm),
              SkeletonText(width: 130, fontSize: AppTextSize.small),
            ],
          ),
          SizedBox(height: AppSpace.xs),
          SkeletonText(fontSize: AppTextSize.caption, widthFactor: 0.55),
          SkeletonText(fontSize: AppTextSize.caption, widthFactor: 0.4),
          SkeletonText(fontSize: AppTextSize.caption, widthFactor: 0.45),
          SkeletonText(fontSize: AppTextSize.caption, lines: 2, lastLineFactor: 0.7),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// MAP
// ---------------------------------------------------------------------------

/// Details panel beside / below a map: a heading, a few lines and a button.
class SkeletonMapPanel extends StatelessWidget {
  const SkeletonMapPanel({super.key});

  @override
  Widget build(BuildContext context) {
    return const SkeletonShimmer(
      child: Padding(
        padding: EdgeInsets.all(AppSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonText(fontSize: AppTextSize.title, widthFactor: 0.6),
            SizedBox(height: AppSpace.sm),
            SkeletonText(fontSize: AppTextSize.body, lines: 2),
            SizedBox(height: AppSpace.lg),
            SkeletonBox(width: double.infinity, height: 48, radius: 12),
          ],
        ),
      ),
    );
  }
}

/// Stand-in for a map while shop locations load. Deliberately blank — no
/// pins, no tiles — so nothing on it can be mistaken for a real location.
class SkeletonMap extends StatelessWidget {
  final String? label;

  const SkeletonMap({super.key, this.label});

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      semanticLabel: label ?? l10n.loadingMap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const SkeletonBox(radius: 0),
          Center(
            child: Icon(
              Icons.map_outlined,
              size: 48,
              // Drawn in the placeholder's own tone so it reads as part of
              // the skeleton, not as map content.
              color: SkeletonColors.highlight,
            ),
          ),
        ],
      ),
    );
  }
}

/// Convenience: the product grid delegate is defined by each screen; this
/// mirrors the Home / Categories one so both screens share a single source.
SliverGridDelegate productGridDelegate(BuildContext context) {
  final base = Responsive.value(
    context: context,
    mobile: 0.62,
    tablet: 0.68,
    desktop: 0.72,
  );
  // Cells get taller as the phone's font grows, so a card's name and price
  // are never clipped; the photo keeps its share of the rest.
  final textScale = MediaQuery.textScalerOf(context).scale(1) / 1.1;
  final grow = textScale <= 1 ? 1.0 : 1 + (textScale - 1) * 0.75;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: Responsive.gridColumns(
      context: context,
      mobile: 2,
      tablet: 3,
      desktop: 4,
      wide: 5,
    ),
    childAspectRatio: base / grow,
    crossAxisSpacing: AppSpace.md,
    mainAxisSpacing: AppSpace.md,
  );
}
