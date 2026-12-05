import 'package:flutter/material.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import 'package:bagsak_ani/widgets/state_view.dart';

import '../../models/seller_agreement.dart';
import '../../services/api_service.dart';
import '../../services/seller_finance_service.dart';

/// The BagsakAni Seller Agreement: the full text, its version and effective
/// date, and — when the seller has not accepted this version — an unticked
/// checkbox and an Accept button that stays disabled until the seller has
/// scrolled to the end and ticked the box.
///
/// Pops `true` once the agreement is accepted. The server records the
/// acceptance and is what actually allows selling; this screen only asks.
class SellerAgreementScreen extends StatefulWidget {
  const SellerAgreementScreen({super.key, SellerFinanceService? service}) : _service = service;

  final SellerFinanceService? _service;

  @override
  State<SellerAgreementScreen> createState() => _SellerAgreementScreenState();
}

class _SellerAgreementScreenState extends State<SellerAgreementScreen> {
  late final SellerFinanceService _service = widget._service ?? sellerFinanceService;
  final ScrollController _scroll = ScrollController();

  AgreementState? _state;
  Object? _error;
  bool _loading = true;
  bool _reachedEnd = false;
  bool _agreed = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_checkEnd);
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final state = await _service.currentAgreement();
      if (!mounted) return;
      setState(() {
        _state = state;
        _loading = false;
        _reachedEnd = false;
        _agreed = false;
      });
      // A short text that fits on screen counts as read to the end.
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkEnd());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _checkEnd() {
    if (_reachedEnd || !_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 24) {
      setState(() => _reachedEnd = true);
    }
  }

  bool get _needsAcceptance {
    final state = _state;
    if (state == null || state.agreement == null) return false;
    return state.status.acceptedVersion != state.agreement!.version;
  }

  Future<void> _accept() async {
    final agreement = _state?.agreement;
    if (agreement == null || !_agreed || !_reachedEnd || _submitting) return;
    setState(() => _submitting = true);
    try {
      await _service.acceptAgreement(agreement.version);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showAppSnackBar(SnackBar(content: Text(l10n.agreementAcceptedSnack), backgroundColor: AppColors.success));
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      if (e.statusCode == 409) {
        ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(content: Text(l10n.agreementUpdated)));
        _load();
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showAppSnackBar(SnackBar(content: Text(e.message), backgroundColor: AppColors.error));
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(content: Text(friendlyError(e, l10n.agreementCouldNotLoad)), backgroundColor: AppColors.error),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.primaryGreen,
        elevation: 0,
        title: Text(
          l10n.sellerAgreement,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.title),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: AppColors.border),
        ),
      ),
      body: _body(context),
      bottomNavigationBar: _needsAcceptance && !_loading ? _acceptBar(context) : null,
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: AppColors.primaryGreen));
    }
    if (_error != null) {
      return StateView.error(
        title: l10n.agreementCouldNotLoad,
        message: friendlyError(_error, l10n.checkYourInternetConnectionThenTry),
        actionLabel: l10n.tryAgain,
        onAction: _load,
      );
    }
    final agreement = _state?.agreement;
    if (agreement == null) {
      return StateView.empty(title: l10n.agreementNone, icon: Icons.description_outlined);
    }
    final status = _state!.status;
    final effective = agreement.effectiveDate == null ? '-' : formatDate(agreement.effectiveDate!);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
            children: [
              Text(agreement.title, style: context.text.headlineSmall?.copyWith(color: AppColors.primaryText)),
              const SizedBox(height: AppSpace.xs),
              Text(
                l10n.agreementVersionLine(agreement.version, effective),
                style: context.text.bodyMedium?.copyWith(color: AppColors.secondaryText),
              ),
              if (status.acceptedVersion != null && status.acceptedAt != null) ...[
                const SizedBox(height: AppSpace.md),
                _notice(
                  icon: Icons.verified_outlined,
                  color: AppColors.success,
                  background: AppColors.successSoft,
                  text: l10n.agreementAcceptedOn(status.acceptedVersion, formatDateTime(status.acceptedAt!.toLocal())),
                ),
              ],
              if (status.acceptanceRequired) ...[
                const SizedBox(height: AppSpace.md),
                _notice(
                  icon: Icons.info_outline_rounded,
                  color: AppColors.warning,
                  background: AppColors.warningSoft,
                  text: l10n.agreementRequiredMessage,
                ),
              ],
              if (agreement.summaryOfChanges.isNotEmpty &&
                  status.acceptedVersion != null &&
                  status.acceptedVersion != agreement.version) ...[
                const SizedBox(height: AppSpace.md),
                Text(l10n.agreementWhatChanged, style: context.text.titleSmall),
                const SizedBox(height: AppSpace.xs),
                Text(agreement.summaryOfChanges, style: context.text.bodyMedium),
              ],
              const SizedBox(height: AppSpace.lg),
              for (final section in agreement.sections) _section(context, section),
            ],
          ),
        ),
      ),
    );
  }

  Widget _notice({required IconData icon, required Color color, required Color background, required String text}) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(BuildContext context, AgreementSection section) {
    final lines = section.body.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (section.heading.isNotEmpty) ...[
            Semantics(
              header: true,
              child: Text(section.heading, style: context.text.titleMedium?.copyWith(color: AppColors.primaryGreen)),
            ),
            const SizedBox(height: AppSpace.sm),
          ],
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.sm),
              child: line.startsWith('- ')
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2, right: AppSpace.sm),
                          child: Text(
                            '•',
                            style: TextStyle(fontSize: AppTextSize.bodyLarge, color: AppColors.primaryGreen),
                          ),
                        ),
                        Expanded(child: _paragraph(line.substring(2))),
                      ],
                    )
                  : _paragraph(line),
            ),
        ],
      ),
    );
  }

  Widget _paragraph(String text) {
    // Policies BagsakAni has not set yet are highlighted, not hidden.
    final pending = text.contains('[FOR ADMIN TO SET]');
    return Text(
      text,
      style: TextStyle(
        fontSize: AppTextSize.bodyLarge,
        height: 1.5,
        color: AppColors.primaryText,
        backgroundColor: pending ? AppColors.warningSoft : null,
      ),
    );
  }

  Widget _acceptBar(BuildContext context) {
    final canAccept = _agreed && _reachedEnd && !_submitting;
    return SafeArea(
      top: false,
      // Material (not a coloured Container) so the checkbox tile's ink shows.
      child: Material(
        color: AppColors.surface,
        shape: Border(top: BorderSide(color: AppColors.border)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.md),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_reachedEnd)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.xs),
                      child: Row(
                        children: [
                          Icon(Icons.keyboard_double_arrow_down_rounded, size: 18, color: AppColors.secondaryText),
                          const SizedBox(width: AppSpace.xs),
                          Expanded(
                            child: Text(
                              l10n.agreementScrollHint,
                              style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText),
                            ),
                          ),
                        ],
                      ),
                    ),
                  CheckboxListTile(
                    key: const Key('agreementCheckbox'),
                    value: _agreed,
                    onChanged: _submitting ? null : (v) => setState(() => _agreed = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppColors.primaryGreen,
                    title: Text(
                      l10n.agreementCheckbox,
                      style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText),
                    ),
                  ),
                  const SizedBox(height: AppSpace.xs),
                  ElevatedButton(
                    key: const Key('agreementAcceptButton'),
                    onPressed: canAccept ? _accept : null,
                    child: _submitting
                        ? SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary),
                          )
                        : Text(l10n.agreementAccept),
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
