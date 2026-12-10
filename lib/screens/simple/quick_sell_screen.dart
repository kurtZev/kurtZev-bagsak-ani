import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;

import '../../guides/tour_target.dart';
import '../../localization/l10n.dart';
import '../../models/commodity.dart';
import '../../utils/seller_agreement_gate.dart';
import '../../repositories/market_repository.dart';
import '../../repositories/price_repository.dart';
import '../../services/api_service.dart';
import '../../services/location_service.dart';
import '../../services/product_service.dart';
import '../../services/read_aloud/read_aloud_service.dart';
import '../../utils/image_picking.dart';
import '../../utils/peso.dart';
import '../../widgets/big_number_pad.dart';
import '../../widgets/commodity_picture.dart';
import '../../widgets/read_aloud_button.dart';
import '../../widgets/unit_picker.dart';
import 'commodity_picker_screen.dart';

/// Takes a camera photo, or null when cancelled. Tests replace it.
typedef CameraPhotoTaker = Future<PickedImage?> Function(BuildContext context);

/// Saves the listing. Tests replace it.
typedef ListingPoster = Future<void> Function(Map<String, dynamic> payload, PickedImage photo);

/// When it was harvested (crops) or caught (fish), picked from big chips.
enum FreshWhen { now, today, yesterday, twoDays }

/// Selling in three steps for people who rarely use apps:
/// photo (camera only, so the picture is today's) -> what it is (a picture)
/// -> how much and the price (big number pad, DA price shown) -> Post.
/// One main button per step.
class QuickSellScreen extends StatefulWidget {
  const QuickSellScreen({
    super.key,
    this.takePhoto,
    this.post,
    this.prices,
    this.market,
    this.pickCommodity,
    this.now,
  });

  final CameraPhotoTaker? takePhoto;
  final ListingPoster? post;
  final PriceRepository? prices;
  final MarketRepository? market;
  final Future<Commodity?> Function(BuildContext context)? pickCommodity;
  final DateTime Function()? now;

  @override
  State<QuickSellScreen> createState() => _QuickSellScreenState();
}

class _QuickSellScreenState extends State<QuickSellScreen> {
  int _step = 0; // 0 photo, 1 what, 2 how much, 3 price
  PickedImage? _photo;
  DateTime? _photoTakenAt;
  Commodity? _commodity;
  String _unit = 'kg';
  double? _quantity;
  double? _price;
  FreshWhen _when = FreshWhen.today;
  PriceHint? _hint;
  bool _hintLoaded = false;
  CommissionPreview? _commission;
  Timer? _commissionDebounce;
  bool _posting = false;

  DateTime _now() => widget.now?.call() ?? DateTime.now();
  String get _lang => localeController.language.code;
  bool get _isCatch => _commodity?.freshnessFact == 'CATCH_TIME';
  bool get _isLive => _commodity?.freshnessFact == 'LIVE_ANIMAL';

  @override
  void dispose() {
    _commissionDebounce?.cancel();
    super.dispose();
  }

  Future<void> _takePhoto() async {
    final taker = widget.takePhoto ??
        (ctx) => AppImagePicker.pick(
              source: ImageSource.camera,
              onError: (m) => ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(SnackBar(content: Text(m))),
            );
    final photo = await taker(context);
    if (photo == null || !mounted) return;
    setState(() {
      _photo = photo;
      _photoTakenAt = _now();
    });
  }

  Future<void> _pick() async {
    final picker = widget.pickCommodity ??
        (ctx) => Navigator.of(ctx).push<Commodity>(MaterialPageRoute(builder: (_) => const CommodityPickerScreen()));
    final c = await picker(context);
    if (c == null || !mounted) return;
    setState(() {
      _commodity = c;
      _unit = c.units.contains(c.defaultUnit) ? c.defaultUnit : c.units.first;
      _when = c.freshnessFact == 'CATCH_TIME' ? FreshWhen.now : FreshWhen.today;
      _hint = null;
      _hintLoaded = false;
      _step = 2;
    });
    final hint = await (widget.prices ?? priceRepository).hintFor(c.code);
    if (!mounted || _commodity?.code != c.code) return;
    setState(() {
      _hint = hint;
      _hintLoaded = true;
    });
  }

  void _onPrice(double? price) {
    setState(() => _price = price);
    _commissionDebounce?.cancel();
    final total = (price ?? 0) * (_quantity ?? 0);
    if (total <= 0) {
      setState(() => _commission = null);
      return;
    }
    _commissionDebounce = Timer(const Duration(milliseconds: 400), () async {
      final preview = await (widget.market ?? marketRepository).commissionPreview(total);
      if (mounted) setState(() => _commission = preview);
    });
  }

  DateTime _freshAt() {
    final now = _now();
    return switch (_when) {
      FreshWhen.now => now,
      FreshWhen.today => _isCatch ? now.subtract(const Duration(hours: 4)) : now,
      FreshWhen.yesterday => now.subtract(const Duration(days: 1)),
      FreshWhen.twoDays => now.subtract(const Duration(days: 2)),
    };
  }

  String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> buildPayload() {
    final c = _commodity!;
    final fresh = _freshAt();
    final payload = <String, dynamic>{
      'name': c.displayName(_lang),
      'description': '',
      'price': _price!.toStringAsFixed(2),
      'quantity': _quantity!.toStringAsFixed(2),
      'unit': _unit,
      'is_available': true,
      'available_for_delivery': true,
      'commodity_code': c.code,
      'photo_source': 'CAMERA',
      'photo_taken_at': _photoTakenAt!.toUtc().toIso8601String(),
    };
    if (!_isLive) {
      payload['harvest_date'] = _isoDate(fresh);
      payload[_isCatch ? 'caught_at' : 'harvested_at'] = fresh.toUtc().toIso8601String();
    }
    return payload;
  }

  Future<void> _post() async {
    if (_posting) return;
    setState(() => _posting = true);
    final payload = buildPayload();
    try {
      if (widget.post != null) {
        await widget.post!(payload, _photo!);
      } else {
        try {
          final here = await locationService.getCurrentLocation(syncToBackend: false);
          payload['latitude'] = here.latitude.toStringAsFixed(6);
          payload['longitude'] = here.longitude.toStringAsFixed(6);
        } catch (_) {
          // No GPS: the server uses the store location.
        }
        await productService.createProduct(payload, images: [_photo!]);
      }
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(l10n.quickSellPosted)));
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (SellerAgreementGate.isRequiredError(e)) {
        // A new fee makes every farmer accept the agreement again: open it,
        // then post what he already entered, so nothing is typed twice.
        setState(() => _posting = false);
        if (await SellerAgreementGate.prompt(context) && mounted) await _post();
        return;
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  List<SpeechPart> _speech() {
    final c = _commodity;
    final unitWord = SaleUnit.of(_unit).label;
    return switch (_step) {
      0 => [PhrasePart('sell.photo', (s) => s.quickSellPhotoHelp)],
      1 => [PhrasePart('sell.what', (s) => s.quickSellWhatHelp)],
      2 => [
          if (c != null) TextPart('${c.displayName(_lang)}.'),
          PhrasePart('sell.howmuch', (s) => s.quickSellHowMuchHelp),
          if (_quantity != null) NumberPart(_quantity!, unit: unitWord),
        ],
      _ => [
          PhrasePart('sell.price', (s) => s.quickSellPriceHelp),
          if (_hint?.daLow != null && _hint?.daHigh != null) ...[
            PhrasePart('sell.daprice', (s) => s.quickSellDaPriceSpoken),
            PesoPart(_hint!.daLow!),
            TextPart('-'),
            PesoPart(_hint!.daHigh!),
          ],
          if (_commission != null) ...[
            PhrasePart('sell.youreceive', (s) => s.quickSellYouReceiveSpoken),
            PesoPart(_commission!.youReceive),
          ],
        ],
    };
  }

  @override
  Widget build(BuildContext context) {
    // Back goes one step back; only the first step leaves (a farmer who
    // presses Back on the price must not lose the photo and the amount).
    return PopScope(
      canPop: _step == 0 && !_posting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_posting && _step > 0 && mounted) setState(() => _step = _step - 1);
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text(l10n.quickSellTitle),
        actions: [ReadAloudButton(parts: _speech)],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _StepDots(step: _step),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: switch (_step) {
                  0 => _photoStep(),
                  1 => _whatStep(),
                  2 => _howMuchStep(),
                  _ => _priceStep(),
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: _mainButton(),
            ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _mainButton() {
    final (label, action) = switch (_step) {
      0 => _photo == null
          ? (l10n.quickSellTakePhoto, _takePhoto)
          : (l10n.quickSellNext, () {
              setState(() => _step = 1);
              _pick();
            }),
      1 => (l10n.quickSellChoose, _pick),
      2 => (l10n.quickSellNext, (_quantity ?? 0) > 0 ? () => setState(() => _step = 3) : null),
      _ => (l10n.quickSellPost, (_price ?? 0) > 0 && !_posting ? _post : null),
    };
    return TourTarget(
      id: 'quick-sell-main',
      child: SizedBox(
        width: double.infinity,
        height: 60,
        child: FilledButton(
          key: const ValueKey('quick-sell-main'),
          onPressed: action,
          style: FilledButton.styleFrom(textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          child: _posting ? const CircularProgressIndicator() : Text(label),
        ),
      ),
    );
  }

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(text, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
      );

  Widget _photoStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(l10n.quickSellPhotoTitle),
        Text(l10n.quickSellPhotoHelp, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 16),
        if (_photo != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.memory(_photo!.bytes, height: 260, width: double.infinity, fit: BoxFit.cover),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _takePhoto,
            icon: const Icon(Icons.photo_camera_rounded),
            label: Text(l10n.quickSellRetake),
          ),
        ] else
          Container(
            height: 220,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Center(child: Icon(Icons.photo_camera_rounded, size: 96)),
          ),
      ],
    );
  }

  Widget _whatStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(l10n.pickWhatYouSell),
        Text(l10n.quickSellWhatHelp, style: Theme.of(context).textTheme.titleMedium),
        if (_commodity != null) ...[
          const SizedBox(height: 16),
          _CommodityHeader(commodity: _commodity!, lang: _lang),
        ],
      ],
    );
  }

  Widget _howMuchStep() {
    final c = _commodity!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CommodityHeader(commodity: c, lang: _lang, onChange: () => setState(() => _step = 1)),
        const SizedBox(height: 16),
        _title(l10n.quickSellHowMuchTitle),
        UnitPicker(allowed: c.units, selected: _unit, onSelected: (u) => setState(() => _unit = u)),
        const SizedBox(height: 16),
        BigNumberPad(
          key: const ValueKey('pad-quantity'),
          initial: _quantity,
          suffix: ' ${SaleUnit.of(_unit).label}',
          onChanged: (v) => setState(() => _quantity = v),
        ),
        if (!_isLive) ...[
          const SizedBox(height: 16),
          _title(_isCatch ? l10n.quickSellWhenCaught : l10n.quickSellWhenHarvested),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final w in _isCatch
                  ? const [FreshWhen.now, FreshWhen.today, FreshWhen.yesterday]
                  : const [FreshWhen.today, FreshWhen.yesterday, FreshWhen.twoDays])
                ChoiceChip(
                  key: ValueKey('when-${w.name}'),
                  label: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                    child: Text(_whenLabel(w), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                  selected: _when == w,
                  onSelected: (_) => setState(() => _when = w),
                ),
            ],
          ),
        ],
      ],
    );
  }

  String _whenLabel(FreshWhen w) => switch (w) {
        FreshWhen.now => l10n.quickSellJustCaught,
        FreshWhen.today => _isCatch ? l10n.quickSellCaughtThisMorning : l10n.quickSellToday,
        FreshWhen.yesterday => l10n.quickSellYesterday,
        FreshWhen.twoDays => l10n.quickSellTwoDaysAgo,
      };

  Widget _priceStep() {
    final c = _commodity!;
    final unitLabel = SaleUnit.of(_unit).label;
    final total = (_price ?? 0) * (_quantity ?? 0);
    final ceiling = _hint?.ceiling;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CommodityHeader(commodity: c, lang: _lang),
        const SizedBox(height: 16),
        _title(l10n.quickSellPriceTitle(unitLabel)),
        if (_hintLoaded && _hint != null) _PriceHintCard(hint: _hint!, unit: unitLabel),
        if (_hintLoaded && _hint == null)
          Text(l10n.quickSellNoDaPrice, style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 12),
        BigNumberPad(
          key: const ValueKey('pad-price'),
          initial: _price,
          prefix: '₱',
          suffix: ' / $unitLabel',
          onChanged: _onPrice,
        ),
        if (ceiling != null && (_price ?? 0) > ceiling)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.quickSellAboveCeiling(formatPeso(ceiling)),
              style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w700),
            ),
          ),
        if (total > 0) ...[
          const SizedBox(height: 16),
          _CommissionCard(total: total, preview: _commission),
        ],
      ],
    );
  }
}

class _StepDots extends StatelessWidget {
  const _StepDots({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: l10n.quickSellStepOf(step + 1, 4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 4; i++)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                width: i == step ? 28 : 12,
                height: 12,
                decoration: BoxDecoration(
                  color: i <= step ? scheme.primary : scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CommodityHeader extends StatelessWidget {
  const _CommodityHeader({required this.commodity, required this.lang, this.onChange});
  final Commodity commodity;
  final String lang;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        CommodityPicture(commodity: commodity, size: 64),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            commodity.displayName(lang),
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        if (onChange != null) TextButton(onPressed: onChange, child: Text(l10n.quickSellChange)),
      ],
    );
  }
}

class _PriceHintCard extends StatelessWidget {
  const _PriceHintCard({required this.hint, required this.unit});
  final PriceHint hint;
  final String unit;

  String _range(double? low, double? high) {
    if (low != null && high != null && low != high) return '${formatPeso(low)} – ${formatPeso(high)}';
    return formatPeso((low ?? high)!);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final date = hint.daDate;
    return Container(
      key: const ValueKey('da-price-hint'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hint.hasDaPrice)
            Text(
              l10n.quickSellDaPrice(_range(hint.daLow, hint.daHigh), hint.daUnit ?? unit),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          if (date != null)
            Text(
              hint.stale
                  ? l10n.quickSellDaPriceOld('${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}')
                  : l10n.quickSellDaPriceDate('${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (hint.farmgate != null) ...[
            const SizedBox(height: 6),
            Text(l10n.quickSellFarmgate(formatPeso(hint.farmgate!), hint.guideUnit ?? unit)),
          ],
          if (hint.hasSuggestion) ...[
            const SizedBox(height: 6),
            Text(
              l10n.quickSellSuggested(hint.suggested != null
                  ? formatPeso(hint.suggested!)
                  : _range(hint.suggestedLow, hint.suggestedHigh)),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
          if (hint.youKeep != null)
            Text(l10n.quickSellYouKeep(formatPeso(hint.youKeep!), hint.guideUnit ?? unit),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (hint.ceiling != null) ...[
            const SizedBox(height: 6),
            Text(l10n.quickSellSrp(formatPeso(hint.ceiling!), hint.daUnit ?? unit)),
          ],
        ],
      ),
    );
  }
}

class _CommissionCard extends StatelessWidget {
  const _CommissionCard({required this.total, required this.preview});
  final double total;
  final CommissionPreview? preview;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = preview;
    return Container(
      key: const ValueKey('commission-preview'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.primary, width: 2),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.quickSellSaleTotal(formatPeso(total)), style: Theme.of(context).textTheme.titleMedium),
          if (p != null) ...[
            Text(l10n.quickSellCommission(p.ratePercent, formatPeso(p.commission)),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              l10n.quickSellYouReceive(formatPeso(p.youReceive)),
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: scheme.primary),
            ),
          ],
        ],
      ),
    );
  }
}
