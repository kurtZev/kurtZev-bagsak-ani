import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../repositories/managed_repository.dart';
import '../screens/seller/managed_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import '../utils/peso.dart';

/// The farmer dashboard's Managed by SmartPath card. Hidden while BagsakAni
/// has the service switched off (or the server cannot be reached).
class ManagedCard extends StatefulWidget {
  const ManagedCard({super.key, this.repository});
  final ManagedRepository? repository;

  @override
  State<ManagedCard> createState() => _ManagedCardState();
}

class _ManagedCardState extends State<ManagedCard> {
  Map<String, dynamic>? _status;

  ManagedRepository get _repo => widget.repository ?? managedRepository;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await _repo.status();
    if (!mounted) return;
    managedServiceOn.value = s?['enabled'] == true;
    setState(() => _status = s);
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ManagedScreen(repository: widget.repository)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    if (s == null || s['enabled'] != true) return const SizedBox.shrink();
    final store = s['store'] as Map<String, dynamic>?;
    final charge = s['charge'] as Map<String, dynamic>?;
    final waiting = (s['pending_approvals'] as num?)?.toInt() ?? 0;
    final lines = <String>[
      if (store == null) l10n.mgOffer,
      if (store != null) l10n.mgOnPlan(managedPlanName('${store['plan']}')),
      if (store != null && '${store['manager'] ?? ''}'.isNotEmpty) l10n.mgManagerIs('${store['manager']}'),
      if (store != null && store['consent_on'] != true) l10n.mgPausedLine,
      if (store != null && store['consent_on'] == true && charge?['status'] == 'owed')
        l10n.mgUnpaidLine(formatPeso(double.tryParse('${charge?['amount']}') ?? 0)),
    ];
    return Container(
      key: const ValueKey('managed-card'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l10n.mgTitle, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpace.xxs),
        for (final line in lines) Text(line, style: context.text.bodyMedium),
        if (waiting > 0)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xs),
            child: Text(l10n.mgWaitingCount('$waiting'),
                key: const ValueKey('managed-card-waiting'),
                style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.w700)),
          ),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            key: const ValueKey('managed-card-open'),
            onPressed: _open,
            child: Text(store == null ? l10n.mgSeePlans : l10n.mgOpen),
          ),
        ),
      ]),
    );
  }
}
