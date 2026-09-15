import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/product.dart';
import 'subscription_widgets.dart';

/// Seller-entered selling options shared by Add and Edit Product:
/// New Harvest alert, pre-order for an upcoming harvest, and bulk / wholesale
/// price tiers. The backend validates every value and recalculates prices at
/// checkout, so nothing here decides what a buyer pays.
class SellingOptionsController {
  bool isNewHarvest = false;
  bool isPreorder = false;
  DateTime? expectedHarvestDate;
  final TextEditingController preorderQuantity = TextEditingController();
  final List<(TextEditingController, TextEditingController)> tiers = [];

  SellingOptionsController();

  factory SellingOptionsController.fromProduct(Product? product) {
    final c = SellingOptionsController();
    if (product == null) return c;
    c.isNewHarvest = product.isNewHarvest;
    c.isPreorder = product.isPreorder;
    c.expectedHarvestDate = product.expectedHarvestDate;
    if (product.preorderQuantity != null) {
      c.preorderQuantity.text = _trim(product.preorderQuantity!);
    }
    for (final tier in product.bulkPrices) {
      c.tiers.add((
        TextEditingController(text: _trim(tier.minQuantity)),
        TextEditingController(text: _trim(tier.unitPrice)),
      ));
    }
    return c;
  }

  static String _trim(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  void dispose() {
    preorderQuantity.dispose();
    for (final (a, b) in tiers) {
      a.dispose();
      b.dispose();
    }
  }

  /// Fields to send, or null after reporting the first problem to [onError].
  /// `bulk_prices` is a JSON string so it survives multipart uploads.
  Map<String, dynamic>? toPayload({
    required double standardPrice,
    required void Function(String) onError,
  }) {
    final payload = <String, dynamic>{
      'is_new_harvest': isNewHarvest,
      'is_preorder': isPreorder,
    };
    if (isPreorder) {
      final qty = double.tryParse(preorderQuantity.text.trim());
      if (expectedHarvestDate == null) {
        onError('Set the expected harvest date for the pre-order.');
        return null;
      }
      if (qty == null || qty <= 0) {
        onError('Set how much buyers can pre-order.');
        return null;
      }
      final d = expectedHarvestDate!;
      payload['expected_harvest_date'] =
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      payload['preorder_quantity'] = qty.toStringAsFixed(2);
    }

    final parsed = <BulkPriceTier>[];
    for (final (minCtrl, priceCtrl) in tiers) {
      if (minCtrl.text.trim().isEmpty && priceCtrl.text.trim().isEmpty) {
        continue;
      }
      final min = double.tryParse(minCtrl.text.trim());
      final price = double.tryParse(priceCtrl.text.trim());
      if (min == null || min <= 1 || price == null || price <= 0) {
        onError('Each bulk tier needs a minimum quantity above 1 and a price.');
        return null;
      }
      parsed.add(BulkPriceTier(minQuantity: min, unitPrice: price));
    }
    parsed.sort((a, b) => a.minQuantity.compareTo(b.minQuantity));
    var previous = standardPrice;
    for (final tier in parsed) {
      if (tier.unitPrice >= previous) {
        onError(
          'Bulk prices must be lower than the standard price and get cheaper for larger quantities.',
        );
        return null;
      }
      previous = tier.unitPrice;
    }
    payload['bulk_prices'] = jsonEncode(parsed.map((t) => t.toJson()).toList());
    return payload;
  }
}

class ProductSellingOptions extends StatefulWidget {
  final SellingOptionsController controller;
  final String unit;

  const ProductSellingOptions({
    super.key,
    required this.controller,
    this.unit = 'kg',
  });

  @override
  State<ProductSellingOptions> createState() => _ProductSellingOptionsState();
}

class _ProductSellingOptionsState extends State<ProductSellingOptions> {
  SellingOptionsController get c => widget.controller;

  Future<void> _pickHarvestDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: c.expectedHarvestDate ?? now.add(const Duration(days: 7)),
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => c.expectedHarvestDate = picked);
  }

  InputDecoration _input(String hint) => InputDecoration(
    hintText: hint,
    isDense: true,
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: PlanColors.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: PlanColors.border),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final date = c.expectedHarvestDate;
    // Material (not a coloured Container) so the switch tiles' ink draws correctly.
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: PlanColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Harvest & pricing options',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: PlanColors.textDark,
              ),
            ),
            SwitchListTile(
              key: const Key('newHarvestSwitch'),
              contentPadding: EdgeInsets.zero,
              activeThumbColor: PlanColors.darkGreen,
              title: const Text('New harvest', style: TextStyle(fontSize: 13)),
              subtitle: const Text(
                'Alert nearby buyers when this is published.',
                style: TextStyle(fontSize: 11),
              ),
              value: c.isNewHarvest,
              onChanged: (v) => setState(() => c.isNewHarvest = v),
            ),
            SwitchListTile(
              key: const Key('preorderSwitch'),
              contentPadding: EdgeInsets.zero,
              activeThumbColor: PlanColors.darkGreen,
              title: const Text(
                'Pre-order / upcoming harvest',
                style: TextStyle(fontSize: 13),
              ),
              subtitle: const Text(
                'Buyers reserve now; you fulfil after harvest.',
                style: TextStyle(fontSize: 11),
              ),
              value: c.isPreorder,
              onChanged: (v) => setState(() => c.isPreorder = v),
            ),
            if (c.isPreorder) ...[
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickHarvestDate,
                      icon: const Icon(Icons.event, size: 16),
                      label: Text(
                        date == null
                            ? 'Expected harvest date'
                            : 'Harvest: ${date.month}/${date.day}/${date.year}',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: c.preorderQuantity,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: _input('Pre-order qty (${widget.unit})'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 4),
            Text(
              'Bulk / wholesale pricing (per ${widget.unit})',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: PlanColors.textDark,
              ),
            ),
            const Text(
              'e.g. 10+ at ₱90, 50+ at ₱80. The standard price applies below the first tier.',
              style: TextStyle(fontSize: 11, color: PlanColors.softText),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < c.tiers.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: c.tiers[i].$1,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: _input('Min qty'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: c.tiers[i].$2,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: _input('₱ per ${widget.unit}'),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove tier',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() {
                        final removed = c.tiers.removeAt(i);
                        removed.$1.dispose();
                        removed.$2.dispose();
                      }),
                    ),
                  ],
                ),
              ),
            if (c.tiers.length < 5)
              TextButton.icon(
                onPressed: () => setState(
                  () => c.tiers.add((
                    TextEditingController(),
                    TextEditingController(),
                  )),
                ),
                icon: const Icon(
                  Icons.add,
                  size: 16,
                  color: PlanColors.darkGreen,
                ),
                label: const Text(
                  'Add bulk tier',
                  style: TextStyle(color: PlanColors.darkGreen),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
