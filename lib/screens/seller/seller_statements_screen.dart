import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import 'package:bagsak_ani/widgets/sales_record_card.dart';
import 'package:bagsak_ani/widgets/state_view.dart';

import '../../models/seller_statement.dart';
import '../../services/seller_finance_service.dart';
import '../../widgets/farmer_owes_card.dart';

String _period(SellerStatement s) {
  if (s.periodStart == null || s.periodEnd == null) return '';
  return l10n.to(formatShortDate(s.periodStart!), formatDate(s.periodEnd!));
}

PreferredSizeWidget _appBar(String title) => AppBar(
      backgroundColor: AppColors.surface,
      foregroundColor: AppColors.primaryGreen,
      elevation: 0,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.title)),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Divider(height: 1, color: AppColors.border),
      ),
    );

Widget _card({required Widget child, EdgeInsetsGeometry? padding}) => Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: padding ?? const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );

/// A status chip that never relies on colour alone: icon plus words.
class StatementStatusChip extends StatelessWidget {
  const StatementStatusChip({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, icon, fg, bg) = switch (status) {
      'PAID' => (l10n.soaStatusPaid, Icons.check_circle_outline_rounded, AppColors.success, AppColors.successSoft),
      'FINALIZED' => (l10n.soaStatusFinalized, Icons.lock_outline_rounded, AppColors.primaryGreen, AppColors.elevatedSurface),
      _ => (l10n.soaStatusPending, Icons.schedule_rounded, AppColors.warning, AppColors.warningSoft),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: fg),
        const SizedBox(width: AppSpace.xxs),
        Text(label, style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700, color: fg)),
      ]),
    );
  }
}

/// Seller Dashboard › Statement of Account: the running week (Pending) and
/// every past weekly statement, newest first.
class SellerStatementsScreen extends StatefulWidget {
  const SellerStatementsScreen({super.key, SellerFinanceService? service}) : _service = service;

  final SellerFinanceService? _service;

  @override
  State<SellerStatementsScreen> createState() => _SellerStatementsScreenState();
}

class _SellerStatementsScreenState extends State<SellerStatementsScreen> {
  late final SellerFinanceService _service = widget._service ?? sellerFinanceService;
  StatementList? _data;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _data == null;
      _error = null;
    });
    try {
      final data = await _service.statements();
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
    if (mounted) setState(() => _loading = false);
  }

  void _open(SellerStatement statement) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SellerStatementDetailScreen(
          statementId: statement.id,
          preview: statement.id == null ? statement : null,
          service: _service,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(l10n.statementOfAccount),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return Center(child: CircularProgressIndicator(color: AppColors.primaryGreen));
    if (_error != null && _data == null) {
      return StateView.error(
        title: l10n.soaCouldNotLoad,
        message: friendlyError(_error, l10n.checkYourInternetConnectionThenTry),
        actionLabel: l10n.tryAgain,
        onAction: _load,
      );
    }
    final data = _data!;
    return RefreshIndicator(
      color: AppColors.primaryGreen,
      onRefresh: _load,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(AppSpace.lg),
            children: [
              const FarmerOwesCard(),
              Text(l10n.soaWeekRule, style: context.text.bodySmall),
              const SizedBox(height: AppSpace.md),
              SalesRecordCard(service: _service),
              if (data.currentWeek != null) ...[
                Text(l10n.soaThisWeek, style: context.text.titleMedium),
                const SizedBox(height: AppSpace.sm),
                _StatementCard(statement: data.currentWeek!, onTap: () => _open(data.currentWeek!)),
                const SizedBox(height: AppSpace.md),
              ],
              Text(l10n.soaPastStatements, style: context.text.titleMedium),
              const SizedBox(height: AppSpace.sm),
              if (data.statements.isEmpty)
                StateView.empty(
                  compact: true,
                  icon: Icons.receipt_long_outlined,
                  title: l10n.soaNoStatements,
                  message: l10n.soaNoStatementsMessage,
                )
              else
                for (final s in data.statements) _StatementCard(statement: s, onTap: () => _open(s)),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatementCard extends StatelessWidget {
  const _StatementCard({required this.statement, required this.onTap});

  final SellerStatement statement;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = statement;
    return _card(
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(_period(s),
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.bodyLarge, color: AppColors.primaryText)),
                ),
                StatementStatusChip(status: s.status),
              ]),
              if (s.statementNumber.isNotEmpty) ...[
                const SizedBox(height: AppSpace.xxs),
                Text(s.statementNumber, style: context.text.bodySmall),
              ],
              const SizedBox(height: AppSpace.md),
              Wrap(spacing: AppSpace.xl, runSpacing: AppSpace.sm, children: [
                _figure(context, l10n.soaCompletedSales, '${s.completedSalesCount}'),
                _figure(context, l10n.soaGrossSales, formatPeso(s.grossSales)),
                _figure(context, l10n.soaNetEarnings, formatPeso(s.netEarnings), strong: true),
              ]),
              const SizedBox(height: AppSpace.sm),
              Align(
                alignment: Alignment.centerRight,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(l10n.soaViewDetails,
                      style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w600, fontSize: AppTextSize.body)),
                  Icon(Icons.chevron_right_rounded, color: AppColors.primaryGreen),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _figure(BuildContext context, String label, String value, {bool strong = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: context.text.bodySmall),
          const SizedBox(height: AppSpace.xxs),
          Text(value,
              style: context.text.titleMedium?.copyWith(color: strong ? AppColors.primaryGreen : AppColors.primaryText)),
        ],
      );
}

/// One statement: summary, deductions, payout and every transaction, with a
/// PDF download. For the running week the live [preview] is shown instead.
class SellerStatementDetailScreen extends StatefulWidget {
  const SellerStatementDetailScreen({super.key, this.statementId, this.preview, SellerFinanceService? service})
      : _service = service;

  final int? statementId;
  final SellerStatement? preview;
  final SellerFinanceService? _service;

  @override
  State<SellerStatementDetailScreen> createState() => _SellerStatementDetailScreenState();
}

class _SellerStatementDetailScreenState extends State<SellerStatementDetailScreen> {
  late final SellerFinanceService _service = widget._service ?? sellerFinanceService;
  SellerStatement? _statement;
  Object? _error;
  bool _loading = true;
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = widget.statementId != null
          ? await _service.statement(widget.statementId!)
          : await _service.currentWeek();
      if (mounted) setState(() => _statement = s);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _downloadPdf() async {
    final id = _statement?.id;
    if (id == null || _downloading) return;
    setState(() => _downloading = true);
    try {
      final url = await _service.pdfLink(id);
      final ok = url.isNotEmpty && await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!ok) throw Exception('launch failed');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(
          content: Text(friendlyError(e, l10n.soaCannotDownload)),
          backgroundColor: AppColors.error,
        ));
      }
    }
    if (mounted) setState(() => _downloading = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = _statement;
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(s?.statementNumber.isNotEmpty == true ? s!.statementNumber : l10n.statementOfAccount),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return Center(child: CircularProgressIndicator(color: AppColors.primaryGreen));
    if (_error != null || _statement == null) {
      return StateView.error(
        title: l10n.soaCouldNotLoad,
        message: friendlyError(_error, l10n.checkYourInternetConnectionThenTry),
        actionLabel: l10n.tryAgain,
        onAction: _load,
      );
    }
    final s = _statement!;
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 720;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: ListView(
            padding: const EdgeInsets.all(AppSpace.lg),
            children: [
              _header(context, s),
              _summary(context, s),
              if (s.deductions.isNotEmpty) _deductions(context, s),
              _transactions(context, s, wide),
              if (s.payoutNote.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.sm),
                  child: Text(s.payoutNote, style: context.text.bodySmall),
                ),
            ],
          ),
        ),
      );
    });
  }

  Widget _header(BuildContext context, SellerStatement s) => _card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(_period(s), style: context.text.titleLarge)),
            StatementStatusChip(status: s.status),
          ]),
          const SizedBox(height: AppSpace.xs),
          if (s.statusHint.isNotEmpty) Text(s.statusHint, style: context.text.bodySmall),
          const SizedBox(height: AppSpace.sm),
          if (s.sellerName.isNotEmpty)
            Text(s.sellerName, style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.primaryText)),
          if (s.sellerId != null)
            Text(l10n.soaSellerIds(s.sellerId, s.sellerAccountId ?? '-'), style: context.text.bodySmall),
          if (s.generatedAt != null)
            Text(l10n.soaGeneratedOn(formatDateTime(s.generatedAt!.toLocal())), style: context.text.bodySmall),
          if (!s.isPending) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              '${l10n.soaPayout}: ${s.isPaid && s.paidAt != null ? l10n.soaPaidOn(formatDate(s.paidAt!.toLocal())) : l10n.soaNotPaidYet}',
              style: context.text.bodySmall,
            ),
          ],
          if (s.id != null) ...[
            const SizedBox(height: AppSpace.md),
            OutlinedButton.icon(
              onPressed: _downloading ? null : _downloadPdf,
              icon: _downloading
                  ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen))
                  : const Icon(Icons.picture_as_pdf_outlined),
              label: Text(l10n.soaDownloadPdf),
            ),
          ],
        ]),
      );

  Widget _row(BuildContext context, String label, String value, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
        child: Row(children: [
          Expanded(
            child: Text(label,
                style: TextStyle(
                    fontSize: strong ? AppTextSize.bodyLarge : AppTextSize.body,
                    fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                    color: AppColors.primaryText)),
          ),
          Text(value,
              style: TextStyle(
                  fontSize: strong ? AppTextSize.title : AppTextSize.body,
                  fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                  color: strong ? AppColors.primaryGreen : AppColors.primaryText)),
        ]),
      );

  String _minus(double v) => v == 0 ? formatPeso(0) : formatPeso(-v);

  Widget _summary(BuildContext context, SellerStatement s) => _card(
        child: Column(children: [
          _row(context, l10n.soaCompletedSales, '${s.completedSalesCount}'),
          _row(context, l10n.soaGrossSales, formatPeso(s.grossSales)),
          _row(
            context,
            s.commissionRateLabel.isEmpty
                ? l10n.soaPlatformFees
                : '${l10n.soaPlatformFees} (${s.commissionRateLabel})',
            _minus(s.platformFees),
          ),
          _row(context, l10n.soaAdjustments, formatPeso(s.refundsAdjustments)),
          _row(context, l10n.soaOtherDeductions, _minus(s.otherDeductions)),
          Divider(color: AppColors.border),
          _row(context, l10n.soaNetEarnings, formatPeso(s.netEarnings), strong: true),
        ]),
      );

  Widget _deductions(BuildContext context, SellerStatement s) => _card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l10n.soaDeductions, style: context.text.titleMedium),
          const SizedBox(height: AppSpace.xs),
          for (final d in s.deductions) _row(context, d.label, formatPeso(d.amount)),
        ]),
      );

  Widget _transactions(BuildContext context, SellerStatement s, bool wide) => _card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${l10n.soaTransactions} (${s.items.length})', style: context.text.titleMedium),
          const SizedBox(height: AppSpace.sm),
          if (s.items.isEmpty)
            Text(l10n.soaNoTransactions, style: context.text.bodySmall)
          else if (wide)
            _table(context, s.items)
          else
            for (final line in s.items) _lineTile(context, line),
        ]),
      );

  String _qty(StatementLine l) =>
      l.quantity == null ? '-' : formatAmount(l.quantity!, l.unit.isEmpty ? null : l.unit);

  String _title(StatementLine l) => [
        l.description,
        if (l.variantLabel.isNotEmpty) '(${l.variantLabel})',
      ].join(' ');

  Widget _lineTile(BuildContext context, StatementLine l) => Container(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Text(_title(l),
                  style: TextStyle(fontWeight: FontWeight.w600, color: l.netAmount < 0 ? AppColors.error : AppColors.primaryText)),
            ),
            const SizedBox(width: AppSpace.sm),
            Text(formatPeso(l.netAmount),
                style: TextStyle(fontWeight: FontWeight.w700, color: l.netAmount < 0 ? AppColors.error : AppColors.primaryText)),
          ]),
          const SizedBox(height: AppSpace.xxs),
          Text(
            [
              if (l.transactionAt != null) formatShortDateTime(l.transactionAt!.toLocal()),
              if (l.orderNumber.isNotEmpty) l10n.soaOrderNumber(l.orderNumber),
              if (!l.isAdjustment) _qty(l),
              if (l.feeAmount != 0)
                '${l10n.soaPlatformFees}${l.feeRateText.isEmpty ? '' : ' ${l.feeRateText}'}'
                    '${l.isSuki ? ' (${l10n.sukiBadge})' : ''}: ${formatPeso(-l.feeAmount)}',
              if (l.isLate) l10n.soaLate,
            ].join(' · '),
            style: context.text.bodySmall,
          ),
        ]),
      );

  Widget _table(BuildContext context, List<StatementLine> items) {
    TextStyle head = TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.small, color: AppColors.secondaryText);
    Widget cell(String text, {bool end = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.sm, horizontal: AppSpace.xs),
          child: Text(text,
              textAlign: end ? TextAlign.right : TextAlign.left,
              style: TextStyle(fontSize: AppTextSize.body, color: color ?? AppColors.primaryText)),
        );
    return Table(
      columnWidths: const {
        0: FlexColumnWidth(1.3),
        1: FlexColumnWidth(1.3),
        2: FlexColumnWidth(2.6),
        3: FlexColumnWidth(1),
        4: FlexColumnWidth(1.1),
        5: FlexColumnWidth(1),
        6: FlexColumnWidth(1.1),
      },
      border: TableBorder(horizontalInside: BorderSide(color: AppColors.border)),
      children: [
        TableRow(children: [
          for (final (t, end) in [
            (l10n.soaColumnDate, false), (l10n.soaColumnOrder, false), (l10n.soaColumnItem, false),
            (l10n.soaColumnQty, true), (l10n.soaColumnGross, true), (l10n.soaColumnFee, true),
            (l10n.soaColumnNet, true),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.sm, horizontal: AppSpace.xs),
              child: Text(t, textAlign: end ? TextAlign.right : TextAlign.left, style: head),
            ),
        ]),
        for (final l in items)
          TableRow(children: [
            cell(l.transactionAt == null ? '-' : formatShortDateTime(l.transactionAt!.toLocal())),
            cell(l.orderNumber.isEmpty ? '-' : l.orderNumber),
            cell(_title(l) + (l.isLate ? ' · ${l10n.soaLate}' : '')),
            cell(l.isAdjustment ? '-' : _qty(l), end: true),
            cell(formatPeso(l.grossAmount), end: true),
            cell(formatPeso(-l.feeAmount), end: true),
            cell(formatPeso(l.netAmount), end: true, color: l.netAmount < 0 ? AppColors.error : null),
          ]),
      ],
    );
  }
}
