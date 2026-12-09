import 'package:flutter/material.dart';

import '../../localization/l10n.dart';
import '../../models/commodity.dart';
import '../../repositories/catalog_repository.dart';
import '../../repositories/needs_repository.dart';
import '../../services/api_service.dart';
import '../../services/read_aloud/read_aloud_service.dart';
import '../../utils/peso.dart';
import '../../widgets/big_number_pad.dart';
import '../../widgets/commodity_picture.dart';
import '../../widgets/read_aloud_button.dart';
import '../../widgets/state_view.dart';
import '../../widgets/unit_picker.dart';
import 'commodity_picker_screen.dart';
import 'need_offers_screen.dart';

/// "What I need": a buyer lists what they want, optionally ahead of time,
/// and BagsakAni looks for farmers who have it. The list and the add flow
/// call [NeedsRepository] (stubbed until the matching API is live).
class WhatINeedScreen extends StatefulWidget {
  const WhatINeedScreen({super.key, this.repository, this.catalog});

  final NeedsRepository? repository;
  final CatalogRepository? catalog;

  @override
  State<WhatINeedScreen> createState() => _WhatINeedScreenState();
}

class _WhatINeedScreenState extends State<WhatINeedScreen> {
  NeedsRepository get _repo => widget.repository ?? needsRepository;
  late Future<(List<BuyerNeed>, Map<String, Commodity>)> _future = _load();

  Future<(List<BuyerNeed>, Map<String, Commodity>)> _load() async {
    final needs = await _repo.myNeeds();
    Map<String, Commodity> byCode = const {};
    try {
      final all = await (widget.catalog ?? catalogRepository).commodities();
      byCode = {for (final c in all) c.code: c};
    } catch (_) {}
    return (needs, byCode);
  }

  Future<void> _add() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AddNeedScreen(repository: _repo)),
    );
    if (added == true && mounted) setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.needsTitle),
        actions: [
          ReadAloudButton(parts: () => [PhrasePart('needs.help', (s) => s.needsHelp)]),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.needsHelp, style: Theme.of(context).textTheme.titleMedium),
          ),
          Expanded(
            child: FutureBuilder<(List<BuyerNeed>, Map<String, Commodity>)>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  void retry() => setState(() => _future = _load());
                  return snap.error is NetworkException
                      ? StateView.offline(onAction: retry, actionLabel: l10n.tryAgain)
                      : StateView.error(title: l10n.needsCouldNotLoad, actionLabel: l10n.tryAgain, onAction: retry);
                }
                final (needs, byCode) = snap.data!;
                if (needs.isEmpty) return StateView.empty(title: l10n.needsEmpty);
                final lang = localeController.language.code;
                return ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: needs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final n = needs[i];
                    final c = byCode[n.commodityCode];
                    return Card(
                      child: ListTile(
                        minVerticalPadding: 12,
                        leading: c == null ? null : CommodityPicture(commodity: c, size: 48),
                        title: Text(c?.displayName(lang) ?? n.commodityCode,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                        subtitle: Text(formatAmount(n.quantity, SaleUnit.of(n.unit).label)),
                        trailing: Text(_status(n.status)),
                        onTap: n.id == null
                            ? null
                            : () async {
                                final changed = await Navigator.of(context).push<bool>(
                                  MaterialPageRoute(
                                    builder: (_) => NeedOffersScreen(
                                      needId: n.id!,
                                      title: c?.displayName(lang) ?? n.commodityCode,
                                      repository: _repo,
                                    ),
                                  ),
                                );
                                if (changed == true && mounted) {
                                  setState(() => _future = _load());
                                }
                              },
                      ),
                    );
                  },
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              height: 60,
              child: FilledButton.icon(
                key: const ValueKey('needs-add'),
                onPressed: _add,
                icon: const Icon(Icons.add_rounded, size: 28),
                label: Text(l10n.needsAdd, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _status(String s) => switch (s) {
        'MATCHED' => l10n.needsStatusMatched,
        'PARTIAL' => l10n.needsStatusPartial,
        'CLOSED' => l10n.needsStatusClosed,
        _ => l10n.needsStatusLooking,
      };
}

/// Add one need: what (picture) -> how much (number pad) -> by when -> Save.
class AddNeedScreen extends StatefulWidget {
  const AddNeedScreen({super.key, this.repository, this.pickCommodity});
  final NeedsRepository? repository;
  final Future<Commodity?> Function(BuildContext context)? pickCommodity;

  @override
  State<AddNeedScreen> createState() => _AddNeedScreenState();
}

class _AddNeedScreenState extends State<AddNeedScreen> {
  Commodity? _commodity;
  String _unit = 'kg';
  double? _quantity;
  String _frequency = 'ONCE';
  int _inDays = 1;
  bool _saving = false;

  Future<void> _pick() async {
    final picker = widget.pickCommodity ??
        (ctx) => Navigator.of(ctx).push<Commodity>(
              MaterialPageRoute(builder: (_) => CommodityPickerScreen(title: l10n.needsPickTitle)),
            );
    final c = await picker(context);
    if (c == null || !mounted) return;
    setState(() {
      _commodity = c;
      _unit = c.defaultUnit;
    });
  }

  Future<void> _save() async {
    final c = _commodity;
    final q = _quantity;
    if (c == null || q == null || q <= 0 || _saving) return;
    setState(() => _saving = true);
    final now = DateTime.now();
    final by = DateTime(now.year, now.month, now.day, 18).add(Duration(days: _inDays));
    try {
      await (widget.repository ?? needsRepository).add(
        BuyerNeed(commodityCode: c.code, quantity: q, unit: _unit, frequency: _frequency, neededBy: by),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _commodity;
    final lang = localeController.language.code;
    final canSave = c != null && (_quantity ?? 0) > 0 && !_saving;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.needsAdd),
        actions: [ReadAloudButton(parts: () => [PhrasePart('needs.add', (s) => s.needsAddHelp)])],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.needsAddHelp, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          if (c == null)
            SizedBox(
              height: 60,
              child: OutlinedButton.icon(
                key: const ValueKey('needs-pick'),
                onPressed: _pick,
                icon: const Icon(Icons.grid_view_rounded),
                label: Text(l10n.needsPickTitle, style: const TextStyle(fontSize: 18)),
              ),
            )
          else ...[
            Row(
              children: [
                CommodityPicture(commodity: c, size: 64),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(c.displayName(lang),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                ),
                TextButton(onPressed: _pick, child: Text(l10n.quickSellChange)),
              ],
            ),
            const SizedBox(height: 16),
            UnitPicker(allowed: c.units, selected: _unit, onSelected: (u) => setState(() => _unit = u)),
            const SizedBox(height: 16),
            BigNumberPad(
              suffix: ' ${SaleUnit.of(_unit).label}',
              onChanged: (v) => setState(() => _quantity = v),
            ),
            const SizedBox(height: 16),
            Text(l10n.needsWhen, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (days, label) in [(1, l10n.needsTomorrow), (3, l10n.needsIn3Days), (7, l10n.needsNextWeek)])
                ChoiceChip(
                  label: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  selected: _inDays == days,
                  onSelected: (_) => setState(() => _inDays = days),
                ),
            ]),
            const SizedBox(height: 16),
            Text(l10n.needsHowOften, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (code, label) in [('ONCE', l10n.needsOnce), ('WEEKLY', l10n.needsWeekly), ('DAILY', l10n.needsDaily)])
                ChoiceChip(
                  label: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  selected: _frequency == code,
                  onSelected: (_) => setState(() => _frequency = code),
                ),
            ]),
          ],
          const SizedBox(height: 24),
          SizedBox(
            height: 60,
            child: FilledButton(
              key: const ValueKey('needs-save'),
              onPressed: canSave ? _save : null,
              child: _saving
                  ? const CircularProgressIndicator()
                  : Text(l10n.needsSave, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}
