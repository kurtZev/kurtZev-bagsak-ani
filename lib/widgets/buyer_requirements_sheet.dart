import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/buyer_requirements.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// One line describing [needs], e.g. "Tomato · 50 kg · up to ₱60 · by Dec 10".
String describeBuyerRequirements(BuildContext context, BuyerRequirements needs) {
  final parts = <String>[
    if (needs.item.trim().isNotEmpty) needs.item.trim(),
    if (needs.quantity != null)
      '${BuyerRequirements.formatNumber(needs.quantity!)} ${needs.unit}'.trim(),
    if (needs.maxPrice != null) l10n.buyerNeedsUpTo(formatPeso(needs.maxPrice!)),
    if (needs.neededBy != null)
      l10n.buyerNeedsBy(MaterialLocalizations.of(context).formatShortMonthDay(needs.neededBy!)),
    if (needs.minFreshness != null) l10n.buyerNeedsFreshAtLeast(needs.minFreshness!),
  ];
  return parts.join(' · ');
}

/// Bottom sheet where a buyer states what they need for the home feed.
///
/// Returns the requirements to apply, an empty [BuyerRequirements] when the
/// buyer cleared them, or null when the sheet was dismissed.
class BuyerRequirementsSheet extends StatefulWidget {
  final BuyerRequirements? initial;

  const BuyerRequirementsSheet({super.key, this.initial});

  static Future<BuyerRequirements?> show(BuildContext context, {BuyerRequirements? initial}) {
    return showModalBottomSheet<BuyerRequirements>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BuyerRequirementsSheet(initial: initial),
    );
  }

  @override
  State<BuyerRequirementsSheet> createState() => _BuyerRequirementsSheetState();
}

class _BuyerRequirementsSheetState extends State<BuyerRequirementsSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _item;
  late final TextEditingController _quantity;
  late final TextEditingController _unit;
  late final TextEditingController _maxPrice;
  late final TextEditingController _freshness;
  DateTime? _neededBy;
  bool _confirmedOnly = false;

  @override
  void initState() {
    super.initState();
    final needs = widget.initial;
    String number(double? v) => v == null ? '' : BuyerRequirements.formatNumber(v);
    _item = TextEditingController(text: needs?.item ?? '');
    _quantity = TextEditingController(text: number(needs?.quantity));
    _unit = TextEditingController(text: needs?.unit ?? '');
    _maxPrice = TextEditingController(text: number(needs?.maxPrice));
    _freshness = TextEditingController(text: needs?.minFreshness?.toString() ?? '');
    _neededBy = needs?.neededBy;
    _confirmedOnly = needs?.confirmedOnly ?? false;
  }

  @override
  void dispose() {
    _item.dispose();
    _quantity.dispose();
    _unit.dispose();
    _maxPrice.dispose();
    _freshness.dispose();
    super.dispose();
  }

  static final _decimalInput = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];

  /// Empty is allowed; anything typed must be a number above zero.
  String? _validatePositive(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final number = double.tryParse(text);
    return (number == null || number <= 0) ? l10n.buyerNeedsInvalidNumber : null;
  }

  String? _validateQuantity(String? value) {
    if ((value ?? '').trim().isEmpty && _unit.text.trim().isNotEmpty) {
      return l10n.buyerNeedsQuantityRequired;
    }
    return _validatePositive(value);
  }

  String? _validateUnit(String? value) {
    // "50" alone could be kilos or pieces, so a quantity always needs a unit.
    if (_quantity.text.trim().isNotEmpty && (value ?? '').trim().isEmpty) {
      return l10n.buyerNeedsUnitRequired;
    }
    return null;
  }

  String? _validateFreshness(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final number = int.tryParse(text);
    return (number == null || number < 1 || number > 100) ? l10n.buyerNeedsFreshnessRange : null;
  }

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: (_neededBy != null && !_neededBy!.isBefore(today)) ? _neededBy! : today,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
    );
    if (picked != null && mounted) setState(() => _neededBy = picked);
  }

  void _apply() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      BuyerRequirements(
        item: _item.text.trim(),
        quantity: double.tryParse(_quantity.text.trim()),
        unit: _unit.text.trim(),
        maxPrice: double.tryParse(_maxPrice.text.trim()),
        neededBy: _neededBy,
        minFreshness: int.tryParse(_freshness.text.trim()),
        confirmedOnly: _confirmedOnly,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final dateLabel = _neededBy == null
        ? l10n.buyerNeedsAnyDate
        : MaterialLocalizations.of(context).formatMediumDate(_neededBy!);

    return Padding(
      // Keeps the fields above the on-screen keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          child: Material(
            color: AppColors.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Form(
                key: _formKey,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpace.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text(l10n.buyerNeedsTitle, style: text.titleLarge)),
                          IconButton(
                            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      Text(
                        l10n.buyerNeedsIntro,
                        style: text.bodySmall?.copyWith(color: AppColors.secondaryText),
                      ),
                      const SizedBox(height: AppSpace.lg),
                      TextFormField(
                        key: const Key('needItemField'),
                        controller: _item,
                        textInputAction: TextInputAction.next,
                        textCapitalization: TextCapitalization.sentences,
                        maxLength: 60,
                        decoration: InputDecoration(
                          labelText: l10n.buyerNeedsProduct,
                          hintText: l10n.buyerNeedsProductHint,
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: AppSpace.md),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextFormField(
                              key: const Key('needQuantityField'),
                              controller: _quantity,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              inputFormatters: _decimalInput,
                              textInputAction: TextInputAction.next,
                              validator: _validateQuantity,
                              decoration: InputDecoration(labelText: l10n.buyerNeedsQuantity),
                            ),
                          ),
                          const SizedBox(width: AppSpace.md),
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              key: const Key('needUnitField'),
                              controller: _unit,
                              textInputAction: TextInputAction.next,
                              maxLength: 20,
                              validator: _validateUnit,
                              decoration: InputDecoration(
                                labelText: l10n.unit,
                                hintText: l10n.buyerNeedsUnitHint,
                                counterText: '',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpace.md),
                      TextFormField(
                        key: const Key('needMaxPriceField'),
                        controller: _maxPrice,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: _decimalInput,
                        textInputAction: TextInputAction.next,
                        validator: _validatePositive,
                        decoration: InputDecoration(labelText: l10n.buyerNeedsMaxPrice),
                      ),
                      const SizedBox(height: AppSpace.md),
                      InkWell(
                        key: const Key('needDateField'),
                        onTap: _pickDate,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: l10n.buyerNeedsDate,
                            suffixIcon: _neededBy == null
                                ? const Icon(Icons.calendar_today_outlined)
                                : IconButton(
                                    tooltip: l10n.buyerNeedsClearDate,
                                    onPressed: () => setState(() => _neededBy = null),
                                    icon: const Icon(Icons.close),
                                  ),
                          ),
                          child: Text(dateLabel, style: text.bodyLarge),
                        ),
                      ),
                      const SizedBox(height: AppSpace.md),
                      TextFormField(
                        key: const Key('needFreshnessField'),
                        controller: _freshness,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        textInputAction: TextInputAction.done,
                        validator: _validateFreshness,
                        decoration: InputDecoration(
                          labelText: l10n.buyerNeedsMinFreshness,
                          helperText: l10n.buyerNeedsFreshnessHelp,
                          helperMaxLines: 3,
                        ),
                      ),
                      const SizedBox(height: AppSpace.md),
                      // Quality grade is not recorded on listings, so it is
                      // said plainly instead of being matched on freshness.
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline, size: 18, color: AppColors.secondaryText),
                          const SizedBox(width: AppSpace.sm),
                          Expanded(
                            child: Text(
                              l10n.buyerNeedsQualityNote,
                              key: const Key('needQualityNote'),
                              style: text.bodySmall?.copyWith(color: AppColors.secondaryText),
                            ),
                          ),
                        ],
                      ),
                      SwitchListTile(
                        key: const Key('needOnlySwitch'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.buyerNeedsOnlyMatches, style: text.bodyMedium),
                        value: _confirmedOnly,
                        onChanged: (value) => setState(() => _confirmedOnly = value),
                      ),
                      const SizedBox(height: AppSpace.sm),
                      Row(
                        children: [
                          OutlinedButton(
                            key: const Key('needClearButton'),
                            onPressed: () => Navigator.pop(context, const BuyerRequirements()),
                            child: Text(l10n.clear),
                          ),
                          const SizedBox(width: AppSpace.md),
                          Expanded(
                            child: ElevatedButton(
                              key: const Key('needApplyButton'),
                              onPressed: _apply,
                              child: Text(l10n.buyerNeedsApply),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
