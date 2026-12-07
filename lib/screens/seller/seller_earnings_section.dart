import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import '../../models/seller_statement.dart';
import '../../services/seller_finance_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_tokens.dart';
import '../../utils/peso.dart';
import '../../widgets/motion.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';

/// The seller's sales, BagsakAni commission and net earnings to date.
///
/// Every figure here is the server's own total (GET /api/statements/summary/):
/// nothing is added up or multiplied on the device, and the commission rate
/// shown is the one the server charged. While the figures load each card
/// shows a skeleton; if they cannot be loaded each shows a dash, never a zero.
///
/// The one thing worked out locally is the calculator at the bottom of the
/// breakdown, which is labelled as an estimate and saves nothing.
class SellerEarningsSection extends StatefulWidget {
  const SellerEarningsSection({
    super.key,
    required this.onOpenStatements,
    required this.onOpenOrders,
    this.reloadToken = 0,
    SellerFinanceService? service,
  }) : _service = service;

  final VoidCallback onOpenStatements;
  final VoidCallback onOpenOrders;

  /// Change this to load the figures again (pull-to-refresh on the dashboard).
  final int reloadToken;
  final SellerFinanceService? _service;

  @override
  State<SellerEarningsSection> createState() => _SellerEarningsSectionState();
}

class _SellerEarningsSectionState extends State<SellerEarningsSection> {
  late final SellerFinanceService _service = widget._service ?? sellerFinanceService;
  final TextEditingController _amount = TextEditingController();

  SellerEarningsSummary? _summary;
  bool _loading = true;
  bool _failed = false;
  bool _expanded = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SellerEarningsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadToken != widget.reloadToken) _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final summary = await _service.summary();
      if (!mounted || request != _request) return;
      setState(() {
        _summary = summary;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  // A refresh keeps the last figures on screen instead of flashing skeletons.
  bool get _showSkeleton => _loading && _summary == null;

  String _peso(double Function(SellerEarningsSummary s) pick) {
    final s = _summary;
    return s == null ? '—' : formatPeso(pick(s));
  }

  /// "3" for 3.00, "2.5" for 2.50.
  static String rateLabel(double rate) {
    final text = rate.toStringAsFixed(2);
    return text.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final cards = <Widget>[
      _EarningsCard(
        key: const Key('earningsSalesCard'),
        title: l10n.earningsCompletedSales,
        value: _peso((s) => s.grossSales),
        hint: l10n.earningsCompletedSalesHint,
        icon: Icons.payments_outlined,
        loading: _showSkeleton,
        onTap: widget.onOpenStatements,
      ),
      _EarningsCard(
        key: const Key('earningsCommissionCard'),
        title: l10n.earningsCommission,
        value: _peso((s) => s.platformFees),
        hint: s == null ? '' : l10n.earningsCommissionHint(rateLabel(s.commissionRatePercent)),
        icon: Icons.percent_rounded,
        loading: _showSkeleton,
        expanded: _expanded,
        onTap: () => setState(() => _expanded = !_expanded),
      ),
      _EarningsCard(
        key: const Key('earningsNetCard'),
        title: l10n.earningsNet,
        value: _peso((s) => s.netEarnings),
        hint: l10n.earningsNetHint,
        icon: Icons.account_balance_wallet_outlined,
        loading: _showSkeleton,
        onTap: widget.onOpenStatements,
      ),
      _EarningsCard(
        key: const Key('earningsOrdersCard'),
        title: l10n.earningsCompletedOrders,
        value: s == null ? '—' : '${s.completedSalesCount}',
        hint: l10n.earningsCompletedOrdersHint,
        icon: Icons.task_alt_rounded,
        loading: _showSkeleton,
        onTap: widget.onOpenOrders,
      ),
    ];

    final reduced = AppMotion.reduced(context);
    final Widget panel = _expanded
        ? Padding(
            padding: const EdgeInsets.only(top: AppSpace.md),
            child: Entrance(offsetY: 6, child: _breakdown(s)),
          )
        : const SizedBox(width: double.infinity);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.earningsTitle,
          style: TextStyle(
            fontSize: AppTextSize.bodyLarge,
            fontWeight: FontWeight.bold,
            color: AppColors.primaryText,
          ),
        ),
        const SizedBox(height: AppSpace.md),
        _CardGrid(cards: cards),
        if (_failed && s == null) ...[
          const SizedBox(height: AppSpace.sm),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.earningsCouldNotLoad,
                  style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                ),
              ),
              TextButton(
                key: const Key('earningsRetry'),
                onPressed: _load,
                child: Text(l10n.retry),
              ),
            ],
          ),
        ],
        // With animations off the panel simply appears; AnimatedSize cannot
        // run with a zero duration.
        if (reduced)
          panel
        else
          AnimatedSize(
            duration: AppMotion.medium,
            curve: AppMotion.ease,
            alignment: Alignment.topCenter,
            child: panel,
          ),
      ],
    );
  }

  Widget _breakdown(SellerEarningsSummary? s) {
    String money(double Function(SellerEarningsSummary s) pick) => _peso(pick);
    return Container(
      key: const Key('earningsBreakdown'),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.earningsBreakdownTitle,
            style: TextStyle(
              fontSize: AppTextSize.bodyLarge,
              fontWeight: FontWeight.bold,
              color: AppColors.primaryText,
            ),
          ),
          const SizedBox(height: AppSpace.md),
          _line(l10n.earningsCompletedSales, money((s) => s.grossSales)),
          _line(l10n.earningsRate, s == null ? '—' : '${rateLabel(s.commissionRatePercent)}%'),
          _line(l10n.earningsCommission, money((s) => s.platformFees)),
          if (s != null && s.refundsAdjustments != 0)
            _line(l10n.earningsAdjustments, formatPeso(s.refundsAdjustments)),
          Divider(height: AppSpace.xl, color: AppColors.border),
          _line(l10n.earningsNet, money((s) => s.netEarnings), strong: true),
          const SizedBox(height: AppSpace.sm),
          Text(
            l10n.earningsSeparateNote,
            style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
          ),
          const SizedBox(height: AppSpace.md),
          Align(
            alignment: Alignment.centerLeft,
            child: PressScale(
              child: OutlinedButton.icon(
                key: const Key('earningsOpenStatements'),
                onPressed: widget.onOpenStatements,
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: Text(l10n.earningsOpenStatements),
              ),
            ),
          ),
          if (s != null) ...[
            Divider(height: AppSpace.xxl, color: AppColors.border),
            _calculator(s.commissionRatePercent),
          ],
        ],
      ),
    );
  }

  /// An estimate from the amount typed and the server's current rate. It is
  /// never sent anywhere and changes no order.
  Widget _calculator(double rate) {
    final amount = double.tryParse(_amount.text.trim());
    final valid = amount != null && amount > 0;
    // Whole centavos, rounded half up, the way the server rounds a sale line.
    final commission = valid ? (amount * rate).round() / 100 : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.earningsCalcTitle,
          style: TextStyle(
            fontSize: AppTextSize.body,
            fontWeight: FontWeight.bold,
            color: AppColors.primaryText,
          ),
        ),
        const SizedBox(height: AppSpace.xs),
        Text(
          l10n.earningsCalcNote,
          style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
        ),
        const SizedBox(height: AppSpace.md),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: TextField(
            key: const Key('earningsCalcField'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d{0,9}(\.\d{0,2})?')),
            ],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: l10n.earningsCalcAmount,
              prefixText: '₱ ',
            ),
          ),
        ),
        const SizedBox(height: AppSpace.md),
        _line(l10n.earningsCalcCommission, valid ? formatPeso(commission) : '—',
            valueKey: const Key('earningsCalcCommission')),
        _line(l10n.earningsCalcEarnings, valid ? formatPeso(amount - commission) : '—',
            strong: true, valueKey: const Key('earningsCalcEarnings')),
      ],
    );
  }

  Widget _line(String label, String value, {bool strong = false, Key? valueKey}) {
    final weight = strong ? FontWeight.bold : FontWeight.w500;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: AppTextSize.body,
                fontWeight: weight,
                color: strong ? AppColors.primaryText : AppColors.secondaryText,
              ),
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Text(
            value,
            key: valueKey,
            style: TextStyle(
              fontSize: AppTextSize.body,
              fontWeight: strong ? FontWeight.bold : FontWeight.w600,
              color: AppColors.primaryText,
            ),
          ),
        ],
      ),
    );
  }
}

/// Four across on a wide screen, two by two on a tablet or phone, one column
/// when even two would be cramped. Cards in a row share the tallest height.
class _CardGrid extends StatelessWidget {
  const _CardGrid({required this.cards});

  final List<Widget> cards;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 760 ? 4 : (width >= 300 ? 2 : 1);
        if (columns == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpace.md),
                cards[i],
              ],
            ],
          );
        }
        return Column(
          children: [
            for (var start = 0; start < cards.length; start += columns) ...[
              if (start > 0) const SizedBox(height: AppSpace.md),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = start; i < start + columns; i++) ...[
                      if (i > start) const SizedBox(width: AppSpace.md),
                      Expanded(child: i < cards.length ? cards[i] : const SizedBox.shrink()),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// One figure: lifts under the mouse, dips under a finger, ripples on tap.
class _EarningsCard extends StatelessWidget {
  const _EarningsCard({
    super.key,
    required this.title,
    required this.value,
    required this.hint,
    required this.icon,
    required this.loading,
    required this.onTap,
    this.expanded,
  });

  final String title;
  final String value;
  final String hint;
  final IconData icon;
  final bool loading;
  final VoidCallback onTap;

  /// Null for a card that opens a screen; true/false for the card that
  /// opens and closes the breakdown.
  final bool? expanded;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadius.lg);
    final reduced = AppMotion.reduced(context);
    final secondary = TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText);

    return HoverLift(
      borderRadius: radius,
      child: PressScale(
        child: Material(
          color: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, size: 20, color: AppColors.primaryGreen),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: secondary.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (expanded == null)
                        Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.secondaryText)
                      else
                        AnimatedRotation(
                          turns: expanded! ? 0.5 : 0,
                          duration: reduced ? Duration.zero : AppMotion.medium,
                          curve: AppMotion.ease,
                          child: Icon(Icons.expand_more_rounded, size: 20, color: AppColors.secondaryText),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (loading)
                        const SkeletonStatValue(width: 88)
                      else
                        // A new figure fades in over the old one.
                        AnimatedSwitcher(
                          duration: reduced ? Duration.zero : AppMotion.medium,
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.centerLeft,
                            children: [...previous, ?current],
                          ),
                          child: FittedBox(
                            key: ValueKey(value),
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              value,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: AppTextSize.title,
                                fontWeight: FontWeight.bold,
                                color: AppColors.primaryText,
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(hint, maxLines: 2, overflow: TextOverflow.ellipsis, style: secondary),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
