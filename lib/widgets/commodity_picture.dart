import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/commodity.dart';

/// The commodity's picture: assets/commodities/<code>.png when it exists,
/// otherwise a drawn placeholder for its group (a coloured tile with a
/// picture icon, never an emoji).
class CommodityPicture extends StatelessWidget {
  const CommodityPicture({super.key, required this.commodity, this.size = 72});

  final Commodity commodity;
  final double size;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: CommodityAssets.has(commodity.assetPath),
      builder: (context, snap) {
        if (snap.data == true) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(size * 0.18),
            child: Image.asset(
              commodity.assetPath,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              errorBuilder: (_, _, _) => GroupPlaceholder(group: commodity.group, sector: commodity.sector, size: size),
            ),
          );
        }
        return GroupPlaceholder(group: commodity.group, sector: commodity.sector, size: size);
      },
    );
  }
}

/// Which commodity pictures are bundled, read once from the asset manifest.
class CommodityAssets {
  CommodityAssets._();
  static Future<Set<String>>? _assets;

  static Future<bool> has(String path) async {
    _assets ??= _load();
    return (await _assets!).contains(path);
  }

  static Future<Set<String>> _load() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      return manifest.listAssets().where((a) => a.startsWith('assets/commodities/')).toSet();
    } catch (_) {
      return const {};
    }
  }
}

/// A clean placeholder per commodity group until real pictures are added.
class GroupPlaceholder extends StatelessWidget {
  const GroupPlaceholder({super.key, required this.group, required this.sector, this.size = 72});
  final String group;
  final String sector;
  final double size;

  static const Map<String, (IconData, Color)> _groups = {
    'vegetables': (Icons.eco_rounded, Color(0xFF2E7D32)),
    'leafy': (Icons.eco_rounded, Color(0xFF388E3C)),
    'fruits': (Icons.spa_rounded, Color(0xFFEF6C00)),
    'root_crops': (Icons.grass_rounded, Color(0xFF8D6E63)),
    'rice_corn': (Icons.rice_bowl_rounded, Color(0xFFB8860B)),
    'grains': (Icons.rice_bowl_rounded, Color(0xFFB8860B)),
    'spices': (Icons.local_florist_rounded, Color(0xFFC62828)),
    'herbs': (Icons.local_florist_rounded, Color(0xFF558B2F)),
    'fish': (Icons.set_meal_rounded, Color(0xFF0277BD)),
    'shellfish': (Icons.set_meal_rounded, Color(0xFF00838F)),
    'seaweed': (Icons.waves_rounded, Color(0xFF00695C)),
    'dried_fish': (Icons.set_meal_outlined, Color(0xFF6D4C41)),
    'poultry': (Icons.egg_alt_rounded, Color(0xFFF9A825)),
    'eggs': (Icons.egg_rounded, Color(0xFFF9A825)),
    'swine': (Icons.pets_rounded, Color(0xFFD81B60)),
    'ruminants': (Icons.pets_rounded, Color(0xFF6D4C41)),
    'meat': (Icons.restaurant_rounded, Color(0xFFB71C1C)),
  };

  static (IconData, Color) styleFor(String group, String sector) {
    final g = _groups[group.toLowerCase()];
    if (g != null) return g;
    return switch (sector) {
      Commodity.fisheries => (Icons.set_meal_rounded, const Color(0xFF0277BD)),
      Commodity.livestock => (Icons.pets_rounded, const Color(0xFF6D4C41)),
      _ => (Icons.agriculture_rounded, const Color(0xFF2E7D32)),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (icon, color) = styleFor(group, sector);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.18),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1.5),
      ),
      child: Icon(icon, size: size * 0.55, color: color),
    );
  }
}
