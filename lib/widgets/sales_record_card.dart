import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

import '../services/seller_finance_service.dart';

/// Opens a URL; swapped in tests.
typedef UrlOpener = Future<bool> Function(Uri uri);

Future<bool> _openExternal(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// "Sales record" on the farmer's Statement of Account screen: one tap makes
/// a PDF of the farm's in-app sales for last month, this year or last year,
/// with a check code a lender or the MAO can check online.
class SalesRecordCard extends StatefulWidget {
  const SalesRecordCard({super.key, required this.service, this.open = _openExternal, this.today});

  final SellerFinanceService service;
  final UrlOpener open;
  final DateTime? today;

  @override
  State<SalesRecordCard> createState() => _SalesRecordCardState();
}

class _SalesRecordCardState extends State<SalesRecordCard> {
  String? _busy;
  SalesRecordResult? _last;

  List<(String, String, String)> _choices() {
    final now = widget.today ?? DateTime.now();
    final lastMonth = DateTime(now.year, now.month - 1);
    String two(int n) => n.toString().padLeft(2, '0');
    return [
      ('MONTH', '${lastMonth.year}-${two(lastMonth.month)}', l10n.salesRecordLastMonth),
      ('YEAR', '${now.year}', l10n.salesRecordThisYear),
      ('YEAR', '${now.year - 1}', l10n.salesRecordLastYear),
    ];
  }

  Future<void> _make(String period, String value) async {
    if (_busy != null) return;
    setState(() => _busy = '$period$value');
    try {
      final r = await widget.service.salesRecord(period, value);
      if (mounted) setState(() => _last = r);
      final ok = r.pdfUrl.isNotEmpty && await widget.open(Uri.parse(r.pdfUrl));
      if (!ok) throw Exception('open failed');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(
          content: Text(friendlyError(e, l10n.salesRecordCouldNot)),
          backgroundColor: AppColors.error,
        ));
      }
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) {
    final last = _last;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.verified_outlined, color: AppColors.primaryGreen),
          const SizedBox(width: AppSpace.sm),
          Expanded(child: Text(l10n.salesRecordTitle, style: context.text.titleMedium)),
        ]),
        const SizedBox(height: AppSpace.xs),
        Text(l10n.salesRecordHint, style: context.text.bodySmall),
        const SizedBox(height: AppSpace.md),
        Wrap(spacing: AppSpace.sm, runSpacing: AppSpace.sm, children: [
          for (final (period, value, label) in _choices())
            OutlinedButton.icon(
              key: ValueKey('sales-record-$period-$value'),
              onPressed: _busy == null ? () => _make(period, value) : null,
              icon: _busy == '$period$value'
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: Text(label),
            ),
        ]),
        if (last != null) ...[
          const SizedBox(height: AppSpace.md),
          Text(
            l10n.salesRecordSummary(last.period, formatPeso(last.totalSales), last.completedOrders),
            style: context.text.bodyMedium,
          ),
          const SizedBox(height: AppSpace.xs),
          SelectableText(l10n.salesRecordCode(last.code),
              style: context.text.titleMedium?.copyWith(letterSpacing: 1)),
          Text(l10n.salesRecordCheckAt(last.verifyUrl), style: context.text.bodySmall),
        ],
      ]),
    );
  }
}
