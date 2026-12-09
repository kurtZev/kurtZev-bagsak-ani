import 'package:flutter/material.dart';

import '../localization/l10n.dart';

/// Units of sale with a picture each, matching the backend list
/// (catalog/units.py).
class SaleUnit {
  final String code;
  final IconData icon;
  const SaleUnit(this.code, this.icon);

  static const List<SaleUnit> all = [
    SaleUnit('kg', Icons.scale_rounded),
    SaleUnit('sako', Icons.shopping_bag_rounded),
    SaleUnit('kaing', Icons.shopping_basket_rounded),
    SaleUnit('tali', Icons.grass_rounded),
    SaleUnit('piece', Icons.looks_one_rounded),
    SaleUnit('tray', Icons.egg_alt_rounded),
    SaleUnit('dozen', Icons.grid_view_rounded),
    SaleUnit('head', Icons.pets_rounded),
    SaleUnit('banyera', Icons.water_rounded),
    SaleUnit('crate', Icons.inventory_2_rounded),
    SaleUnit('liter', Icons.water_drop_rounded),
  ];

  static SaleUnit of(String code) =>
      all.firstWhere((u) => u.code == code, orElse: () => SaleUnit(code, Icons.straighten_rounded));

  /// The unit's name in the app language.
  String get label => switch (code) {
        'kg' => l10n.unitKg,
        'sako' => l10n.unitSako,
        'kaing' => l10n.unitKaing,
        'tali' => l10n.unitTali,
        'piece' => l10n.unitPiece,
        'tray' => l10n.unitTray,
        'dozen' => l10n.unitDozen,
        'head' => l10n.unitHead,
        'banyera' => l10n.unitBanyera,
        'crate' => l10n.unitCrate,
        'liter' => l10n.unitLiter,
        _ => code,
      };
}

/// Big picture buttons to choose the unit; only [allowed] units are shown.
class UnitPicker extends StatelessWidget {
  const UnitPicker({super.key, required this.allowed, required this.selected, required this.onSelected});

  final List<String> allowed;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final code in allowed)
          Builder(builder: (context) {
            final unit = SaleUnit.of(code);
            final isSelected = code == selected;
            return Semantics(
              button: true,
              selected: isSelected,
              label: unit.label,
              excludeSemantics: true,
              child: Material(
                color: isSelected ? scheme.primary : scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  key: ValueKey('unit-$code'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onSelected(code),
                  child: SizedBox(
                    width: 96,
                    height: 84,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(unit.icon, size: 32, color: isSelected ? scheme.onPrimary : scheme.onSurface),
                        const SizedBox(height: 4),
                        Text(
                          unit.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: isSelected ? scheme.onPrimary : scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
      ],
    );
  }
}
