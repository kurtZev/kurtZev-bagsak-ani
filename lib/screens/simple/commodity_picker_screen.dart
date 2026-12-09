import 'package:flutter/material.dart';

import '../../localization/l10n.dart';
import '../../models/commodity.dart';
import '../../repositories/catalog_repository.dart';
import '../../services/api_service.dart';
import '../../services/read_aloud/read_aloud_service.dart';
import '../../widgets/commodity_picture.dart';
import '../../widgets/mic_button.dart';
import '../../widgets/read_aloud_button.dart';
import '../../widgets/state_view.dart';

/// Pick a product by its picture: Crops / Fish / Livestock tabs, then big
/// tiles. Pops with the chosen [Commodity].
class CommodityPickerScreen extends StatefulWidget {
  const CommodityPickerScreen({super.key, this.repository, this.title});

  final CatalogRepository? repository;

  /// Defaults to "What are you selling?".
  final String? title;

  @override
  State<CommodityPickerScreen> createState() => _CommodityPickerScreenState();
}

class _CommodityPickerScreenState extends State<CommodityPickerScreen> {
  late Future<List<Commodity>> _future = _load();
  String _sector = Commodity.crops;
  String _query = '';

  CatalogRepository get _repo => widget.repository ?? catalogRepository;

  Future<List<Commodity>> _load({bool refresh = false}) => _repo.commodities(refresh: refresh);

  static String sectorLabel(String sector) => switch (sector) {
        Commodity.fisheries => l10n.sectorFish,
        Commodity.livestock => l10n.sectorLivestock,
        _ => l10n.sectorCrops,
      };

  static IconData sectorIcon(String sector) => switch (sector) {
        Commodity.fisheries => Icons.set_meal_rounded,
        Commodity.livestock => Icons.pets_rounded,
        _ => Icons.agriculture_rounded,
      };

  List<Commodity> _visible(List<Commodity> all) {
    final lang = localeController.language.code;
    final q = _query.toLowerCase();
    return all.where((c) {
      if (q.isNotEmpty) {
        return c.nameEn.toLowerCase().contains(q) ||
            c.nameFil.toLowerCase().contains(q) ||
            c.nameHil.toLowerCase().contains(q) ||
            c.displayName(lang).toLowerCase().contains(q);
      }
      return c.sector == _sector;
    }).toList();
  }

  List<SpeechPart> _speech(List<Commodity> shown) {
    final lang = localeController.language.code;
    return [
      PhrasePart('pick.title', (s) => widget.title ?? s.pickWhatYouSell),
      PhrasePart('pick.sector', (s) => s.pickTapAPicture),
      for (final c in shown.take(8)) TextPart('${c.displayName(lang)}.'),
    ];
  }

  List<Commodity> _lastShown = const [];

  @override
  Widget build(BuildContext context) {
    final lang = localeController.language.code;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title ?? l10n.pickWhatYouSell),
        actions: [ReadAloudButton(parts: () => _speech(_lastShown))],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                for (final s in const [Commodity.crops, Commodity.fisheries, Commodity.livestock]) ...[
                  Expanded(
                    child: _SectorTab(
                      key: ValueKey('sector-$s'),
                      icon: sectorIcon(s),
                      label: sectorLabel(s),
                      selected: _query.isEmpty && _sector == s,
                      onTap: () => setState(() {
                        _sector = s;
                        _query = '';
                      }),
                    ),
                  ),
                  if (s != Commodity.livestock) const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('commodity-search'),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: l10n.pickSearchHint,
                    ),
                    onChanged: (v) => setState(() => _query = v.trim()),
                  ),
                ),
                const SizedBox(width: 8),
                MicButton(onText: (words) => setState(() => _query = words)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: FutureBuilder<List<Commodity>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  void retry() => setState(() => _future = _load(refresh: true));
                  return snap.error is NetworkException
                      ? StateView.offline(onAction: retry, actionLabel: l10n.tryAgain)
                      : StateView.error(title: l10n.pickCouldNotLoad, actionLabel: l10n.tryAgain, onAction: retry);
                }
                final shown = _visible(snap.data ?? const []);
                _lastShown = shown;
                if (shown.isEmpty) {
                  return StateView.empty(title: l10n.pickNothingFound);
                }
                return GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 180,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.85,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (context, i) => _CommodityTile(
                    commodity: shown[i],
                    name: shown[i].displayName(lang),
                    onTap: () => Navigator.of(context).pop(shown[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SectorTab extends StatelessWidget {
  const _SectorTab({super.key, required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected ? scheme.primary : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: SizedBox(
            height: 76,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 30, color: selected ? scheme.onPrimary : scheme.onSurface),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, color: selected ? scheme.onPrimary : scheme.onSurface),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CommodityTile extends StatelessWidget {
  const _CommodityTile({required this.commodity, required this.name, required this.onTap});
  final Commodity commodity;
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: name,
      excludeSemantics: true,
      child: Material(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: ValueKey('commodity-${commodity.code}'),
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.outlineVariant, width: 1.5),
            ),
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) => CommodityPicture(
                      commodity: commodity,
                      size: c.biggest.shortestSide,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
