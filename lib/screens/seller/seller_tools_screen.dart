import 'package:flutter/material.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/auth_provider.dart';
import '../../services/seller_tools_service.dart';
import '../../services/subscription_service.dart';
import '../../utils/subscription_errors.dart';
import '../../widgets/subscription_widgets.dart';
import 'farm_tools_screens.dart';
import 'product_repository_screen.dart';
import 'shop_banner_editor.dart';
import 'seller_agreement_screen.dart';
import 'seller_statements_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import 'package:bagsak_ani/localization/l10n.dart';
String _money(dynamic v) {
  final d = double.tryParse(v?.toString() ?? '') ?? 0;
  return formatPeso(d);
}

String _date(DateTime d) {
  final months = [l10n.monthJan, l10n.monthFeb, l10n.monthMar, l10n.monthApr, l10n.monthMay, l10n.monthJun, l10n.monthJul, l10n.monthAug, l10n.monthSep, l10n.monthOct, l10n.monthNov, l10n.monthDec];
  final l = d.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '${months[l.month - 1]} ${l.day}, $h:${l.minute.toString().padLeft(2, '0')} ${l.hour >= 12 ? l10n.timePm : l10n.timeAm}';
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

PreferredSizeWidget _appBar(BuildContext context, String title) => AppBar(
      backgroundColor: AppColors.surface,
      foregroundColor: AppColors.primaryGreen,
      elevation: 0,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.title)),
      bottom: PreferredSize(
        preferredSize: Size.fromHeight(1),
        child: Divider(height: 1, color: AppColors.border),
      ),
    );

Widget _page(List<Widget> children) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(padding: const EdgeInsets.all(AppSpace.lg), children: children),
      ),
    );

Widget _card({required Widget child}) => Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );

Widget _stat(String label, String value) => Builder(
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: context.text.bodySmall),
          const SizedBox(height: AppSpace.xxs),
          Text(value, style: context.text.titleMedium),
        ],
      ),
    );

/// ============================================================================
/// SELLER TOOLS HUB — every entry reflects what the backend says the plan
/// includes; tapping a locked entry explains the plan instead of failing.
/// ============================================================================
class SellerToolsScreen extends StatefulWidget {
  const SellerToolsScreen({super.key});

  @override
  State<SellerToolsScreen> createState() => _SellerToolsScreenState();
}

class _SellerToolsScreenState extends State<SellerToolsScreen> {
  final SubscriptionService _sub = subscriptionService;

  @override
  void initState() {
    super.initState();
    _sub.addListener(_changed);
    _sub.syncWithBackend();
  }

  @override
  void dispose() {
    _sub.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Widget _tile({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget Function() screen,
    String? feature,
    String requiredPlan = 'Pro',
  }) {
    final unlocked = feature == null || _sub.hasFeature(feature);
    return _card(
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen())),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: BoxDecoration(color: AppColors.elevatedSurface, shape: BoxShape.circle),
              child: Icon(icon, color: AppColors.primaryGreen, size: 22),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.body, color: AppColors.primaryText)),
                  const SizedBox(height: AppSpace.xxs),
                  Text(subtitle, style: context.text.bodySmall),
                ],
              ),
            ),
            if (!unlocked)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(AppRadius.xl)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.lock_outline, size: 12, color: AppColors.warning),
                  const SizedBox(width: AppSpace.xs),
                  Text(requiredPlan.toUpperCase(),
                      style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w800, color: AppColors.warning)),
                ]),
              )
            else
              Icon(Icons.chevron_right_rounded, color: AppColors.secondaryText),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, l10n.sellerTools),
      body: _page([
        _tile(
          icon: Icons.point_of_sale_outlined,
          title: l10n.ftWalkInSale,
          subtitle: l10n.ftWalkInSaleHelp,
          screen: () => const WalkInSaleScreen(),
        ),
        _tile(
          icon: Icons.menu_book_outlined,
          title: l10n.ftMoneyBook,
          subtitle: l10n.ftMoneyBookHelp,
          screen: () => const MoneyBookScreen(),
        ),
        _tile(
          icon: Icons.receipt_long_outlined,
          title: l10n.statementOfAccount,
          subtitle: l10n.statementOfAccountSubtitle,
          screen: () => const SellerStatementsScreen(),
        ),
        _tile(
          icon: Icons.gavel_rounded,
          title: l10n.sellerAgreement,
          subtitle: l10n.sellerAgreementSubtitle,
          screen: () => const SellerAgreementScreen(),
        ),
        _tile(
          icon: Icons.insights_outlined,
          title: l10n.salesStoreAnalytics,
          subtitle: l10n.salesSummaryForEveryoneViewsCarts,
          screen: () => const SellerAnalyticsScreen(),
        ),
        _tile(
          icon: Icons.local_offer_outlined,
          title: l10n.scheduledBagsakPresyo,
          subtitle: l10n.planASaleThatStartsAnd,
          feature: PlanFeature.scheduledSale,
          screen: () => const ScheduledSalesScreen(),
        ),
        _tile(
          icon: Icons.palette_outlined,
          title: l10n.storeCustomization,
          subtitle: l10n.bannerOperatingDaysAndDeliveryCapacity,
          feature: PlanFeature.storeCustomization,
          screen: () => const StoreCustomizationScreen(),
        ),
        _tile(
          icon: Icons.add_location_alt_outlined,
          title: l10n.storeLocations,
          subtitle: l10n.farmsPickupPointsAndWarehousesUp,
          feature: PlanFeature.multipleLocations,
          requiredPlan: 'Premium',
          screen: () => const SellerLocationsScreen(),
        ),
        _tile(
          icon: Icons.download_outlined,
          title: l10n.salesReport,
          subtitle: l10n.downloadYourSalesForAnyDate,
          feature: PlanFeature.salesReport,
          requiredPlan: 'Premium',
          screen: () => const SalesReportScreen(),
        ),
      ]),
    );
  }
}

/// ============================================================================
/// ANALYTICS
/// ============================================================================
class SellerAnalyticsScreen extends StatefulWidget {
  const SellerAnalyticsScreen({super.key, this.service});
  final SellerToolsService? service;

  @override
  State<SellerAnalyticsScreen> createState() => _SellerAnalyticsScreenState();
}

class _SellerAnalyticsScreenState extends State<SellerAnalyticsScreen> {
  SellerToolsService get _svc => widget.service ?? sellerToolsService;
  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _advanced;
  Object? _advancedError;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      _summary = await _svc.salesSummary();
      _error = null;
    } catch (e) {
      _error = SubscriptionErrors.describe(e);
    }
    try {
      _advanced = await _svc.storeAnalytics();
      _advancedError = null;
    } catch (e) {
      // The server decides: Trial / Free get SUBSCRIPTION_REQUIRED here.
      _advanced = null;
      _advancedError = e;
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final a = _advanced;
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, l10n.analytics),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          : RefreshIndicator(
              onRefresh: _load,
              child: _page([
                Text(l10n.salesSummary,
                    style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
                const SizedBox(height: AppSpace.sm),
                if (_error != null)
                  _card(child: Text(_error!, style: TextStyle(color: AppColors.error)))
                else if (s != null)
                  _card(
                    child: Wrap(spacing: 28, runSpacing: 12, children: [
                      _stat(l10n.totalSales, _money(s['total_sales'])),
                      _stat(l10n.orders, '${s['total_orders'] ?? 0}'),
                      _stat(l10n.completed, '${s['completed_orders'] ?? 0}'),
                      _stat(l10n.last30Days, _money((s['last_30_days'] as Map?)?['revenue'])),
                    ]),
                  ),
                const SizedBox(height: AppSpace.sm),
                Text(l10n.storeAnalyticsLast30Days,
                    style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
                const SizedBox(height: AppSpace.sm),
                if (a == null)
                  LockedFeatureCard(
                    title: l10n.advancedAnalytics,
                    message: _advancedError == null
                        ? l10n.productViewsAddToCartVs
                        : SubscriptionErrors.describe(_advancedError!),
                  )
                else ...[
                  _card(
                    child: Wrap(spacing: 28, runSpacing: 12, children: [
                      _stat(l10n.productViews, '${a['product_views'] ?? 0}'),
                      _stat(l10n.addToCart2, '${a['add_to_cart'] ?? 0}'),
                      _stat(l10n.orders, '${a['orders'] ?? 0}'),
                      _stat(l10n.revenue, _money(a['revenue'])),
                      _stat(l10n.cartOrder, a['cart_to_order_rate'] == null ? '—' : '${a['cart_to_order_rate']}%'),
                    ]),
                  ),
                  _card(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l10n.addToCartVsOrders, style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: AppSpace.sm),
                      _bar(l10n.addToCart2, (a['add_to_cart'] as num?)?.toDouble() ?? 0, _maxOf(a)),
                      _bar(l10n.orders, (a['orders'] as num?)?.toDouble() ?? 0, _maxOf(a)),
                    ]),
                  ),
                  _card(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l10n.bestSellingProducts, style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: AppSpace.sm),
                      if ((a['best_selling_products'] as List? ?? const []).isEmpty)
                        Text(l10n.noSalesInThisPeriodYet, style: TextStyle(color: AppColors.secondaryText)),
                      for (final row in (a['best_selling_products'] as List? ?? const []).whereType<Map>())
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${row['product_name']}'),
                          subtitle: Text(l10n.soldOrders(row['quantity_sold'], row['orders'])),
                          trailing: Text(_money(row['revenue']), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ]),
                  ),
                  _card(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l10n.peakBuyingHours, style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: AppSpace.sm),
                      if ((a['peak_buying_hours'] as List? ?? const []).isEmpty)
                        Text(l10n.noOrdersInThisPeriodYet, style: TextStyle(color: AppColors.secondaryText)),
                      for (final h in (a['peak_buying_hours'] as List? ?? const []).whereType<Map>())
                        Text(l10n.orderS(_hour(h['hour']), h['orders'])),
                    ]),
                  ),
                ],
              ]),
            ),
    );
  }

  static double _maxOf(Map<String, dynamic> a) {
    final c = (a['add_to_cart'] as num?)?.toDouble() ?? 0;
    final o = (a['orders'] as num?)?.toDouble() ?? 0;
    return c > o ? c : o;
  }

  static String _hour(dynamic h) {
    final hour = int.tryParse('$h') ?? 0;
    final display = hour % 12 == 0 ? 12 : hour % 12;
    return '$display:00 ${hour >= 12 ? 'PM' : 'AM'}';
  }

  Widget _bar(String label, double value, double max) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
        child: Row(children: [
          SizedBox(width: 90, child: Text(label, style: const TextStyle(fontSize: AppTextSize.small))),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.xs),
              child: LinearProgressIndicator(
                value: max <= 0 ? 0 : value / max,
                minHeight: 10,
                color: AppColors.primaryGreen,
                backgroundColor: AppColors.border,
              ),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Text(value.toStringAsFixed(0)),
        ]),
      );
}

/// ============================================================================
/// SCHEDULED SALES (Pro)
/// ============================================================================
class ScheduledSalesScreen extends StatefulWidget {
  const ScheduledSalesScreen({super.key});

  @override
  State<ScheduledSalesScreen> createState() => _ScheduledSalesScreenState();
}

class _ScheduledSalesScreenState extends State<ScheduledSalesScreen> {
  List<Map<String, dynamic>> _sales = const [];
  bool _loading = true;
  final Set<int> _selected = {};
  final TextEditingController _discount = TextEditingController(text: '10');
  DateTime? _start;
  DateTime? _end;
  bool _saving = false;

  bool get _unlocked => subscriptionService.hasFeature(PlanFeature.scheduledSale);

  @override
  void initState() {
    super.initState();
    _load();
    if (ProductRepository.instance.products.isEmpty) {
      ProductRepository.instance.fetchProducts().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _discount.dispose();
    super.dispose();
  }

  /// The last load failed; the screen shows Try again instead of a form.
  bool _loadFailed = false;

  Future<void> _load() async {
    _loadFailed = false;
    try {
      _sales = await sellerToolsService.scheduledSales();
    } catch (_) {
      _loadFailed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<DateTime?> _pick(DateTime? current) async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: clampDate(
        current ?? now,
        DateTime(now.year, now.month, now.day),
        now.add(const Duration(days: 180)),
      ),
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 180)),
    );
    if (day == null || !mounted) return null;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current ?? now.add(const Duration(hours: 1))));
    if (time == null) return null;
    return DateTime(day.year, day.month, day.day, time.hour, time.minute);
  }

  Future<void> _save() async {
    final pct = double.tryParse(_discount.text.trim());
    if (_selected.isEmpty || pct == null || _start == null || _end == null) {
      _snack(l10n.chooseProductsADiscountAndThe);
      return;
    }
    setState(() => _saving = true);
    try {
      await sellerToolsService.scheduleSale(
        productIds: _selected.toList(),
        discountPercent: pct,
        startsAt: _start!,
        endsAt: _end!,
      );
      _selected.clear();
      _start = _end = null;
      _snack(l10n.saleScheduledItWillStartAnd);
      await _load();
    } catch (e) {
      if (mounted) await showSubscriptionErrorDialog(context, e, title: l10n.cannotScheduleSale);
    }
    if (mounted) setState(() => _saving = false);
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final products = ProductRepository.instance.products.where((p) => p.isActive).toList();
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, l10n.scheduledSales),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          // A failed load shows the error instead of an empty form, so
          // saving can never overwrite real settings with blanks.
          : _loadFailed
              ? Center(
                  child: SingleChildScrollView(
                    child: StateView.offline(
                      title: l10n.couldNotLoadYourScheduledSales,
                      onAction: () {
                        setState(() => _loading = true);
                        _load();
                      },
                    ),
                  ),
                )
          : _page([
              if (!_unlocked)
                LockedFeatureCard(
                  title: l10n.scheduledBagsakPresyo,
                  message: l10n.scheduleDiscountsThatStartAndEnd,
                )
              else
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.newSale, style: TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.body)),
                    const SizedBox(height: AppSpace.sm),
                    for (final p in products)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        activeColor: AppColors.primaryGreen,
                        value: _selected.contains(p.id),
                        title: Text(p.name),
                        subtitle: Text(formatPesoPerUnit(p.price, p.unit)),
                        onChanged: (v) => setState(() => v == true ? _selected.add(p.id) : _selected.remove(p.id)),
                      ),
                    TextField(
                      controller: _discount,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: l10n.discount),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final v = await _pick(_start);
                          if (v != null) setState(() => _start = v);
                        },
                        icon: const Icon(Icons.play_arrow_outlined, size: 16),
                        label: Text(_start == null ? l10n.starts : _date(_start!)),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final v = await _pick(_end ?? _start);
                          if (v != null) setState(() => _end = v);
                        },
                        icon: const Icon(Icons.stop_outlined, size: 16),
                        label: Text(_end == null ? l10n.ends2 : _date(_end!)),
                      ),
                    ]),
                    const SizedBox(height: AppSpace.md),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _saving ? null : _save,
                        style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
                        child: Text(_saving ? l10n.saving : l10n.scheduleSale),
                      ),
                    ),
                  ]),
                ),
              Text(l10n.yourSales, style: TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.body)),
              const SizedBox(height: AppSpace.sm),
              if (_sales.isEmpty) Text(l10n.noScheduledSalesYet, style: TextStyle(color: AppColors.secondaryText)),
              for (final sale in _sales)
                _card(
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${sale['product_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('${_money(sale['standard_price'])} → ${_money(sale['sale_price'])}'),
                        Text(
                          '${_date(DateTime.parse(sale['starts_at'].toString()))} – ${_date(DateTime.parse(sale['ends_at'].toString()))}',
                          style: context.text.bodySmall,
                        ),
                      ]),
                    ),
                    Text('${sale['phase']}', style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w800, color: AppColors.primaryGreen)),
                    if (sale['phase'] == 'SCHEDULED' || sale['phase'] == 'ACTIVE')
                      IconButton(
                        tooltip: l10n.cancelSale,
                        icon: const Icon(Icons.cancel_outlined),
                        onPressed: () async {
                          await sellerToolsService.cancelScheduledSale(sale['id'] as int);
                          _load();
                        },
                      ),
                  ]),
                ),
            ]),
    );
  }
}

/// ============================================================================
/// STORE CUSTOMIZATION (Pro)
/// ============================================================================
class StoreCustomizationScreen extends StatefulWidget {
  const StoreCustomizationScreen({super.key});

  @override
  State<StoreCustomizationScreen> createState() => _StoreCustomizationScreenState();
}

class _StoreCustomizationScreenState extends State<StoreCustomizationScreen> {
  static const List<String> _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

  /// Day codes stay as the backend expects them; only the chip text is
  /// shown in the app language.
  static String _dayLabel(String code) => switch (code) {
        'MON' => l10n.dayMon,
        'TUE' => l10n.dayTue,
        'WED' => l10n.dayWed,
        'THU' => l10n.dayThu,
        'FRI' => l10n.dayFri,
        'SAT' => l10n.daySat,
        'SUN' => l10n.daySun,
        _ => code,
      };
  final Set<String> _selectedDays = {};
  final TextEditingController _capacity = TextEditingController();
  final TextEditingController _deliveryNotes = TextEditingController();
  TimeOfDay? _open;
  TimeOfDay? _close;
  String? _bannerUrl;
  bool _loading = true;
  bool _saving = false;

  bool get _unlocked => subscriptionService.hasFeature(PlanFeature.storeCustomization);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _capacity.dispose();
    _deliveryNotes.dispose();
    super.dispose();
  }

  TimeOfDay? _parseTime(dynamic v) {
    final parts = v?.toString().split(':');
    if (parts == null || parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    return h == null || m == null ? null : TimeOfDay(hour: h, minute: m);
  }

  String _fmt(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:00';

  /// The last load failed; the screen shows Try again instead of a form.
  bool _loadFailed = false;

  Future<void> _load() async {
    _loadFailed = false;
    try {
      final store = await sellerToolsService.myStore();
      _selectedDays
        ..clear()
        ..addAll(((store['operating_days'] as List?) ?? const []).map((e) => e.toString()));
      _capacity.text = store['delivery_max_orders_per_day']?.toString() ?? '';
      _deliveryNotes.text = store['delivery_notes']?.toString() ?? '';
      _open = _parseTime(store['opening_time']);
      _close = _parseTime(store['closing_time']);
      _bannerUrl = store['banner_image']?.toString();
    } catch (_) {
      _loadFailed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  /// The same add / change / remove flow as the Shop Profile banner, so the
  /// seller's cached profile (and that screen) update together.
  Future<void> _editBanner() async {
    await showShopBannerOptions(
      context,
      onBusy: (busy) {
        if (mounted) setState(() => _saving = busy);
      },
    );
    if (mounted) setState(() => _bannerUrl = authProvider.shopBannerUrl);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await sellerToolsService.updateStore({
        'operating_days': _days.where(_selectedDays.contains).toList(),
        'delivery_max_orders_per_day': int.tryParse(_capacity.text.trim()),
        'delivery_notes': _deliveryNotes.text.trim(),
        if (_open != null) 'opening_time': _fmt(_open!),
        if (_close != null) 'closing_time': _fmt(_close!),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
            SnackBar(content: Text(l10n.storeSettingsSaved), backgroundColor: AppColors.primaryGreen));
      }
    } catch (e) {
      if (mounted) await showSubscriptionErrorDialog(context, e, title: l10n.cannotSaveStoreSettings);
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, l10n.storeCustomization),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          // A failed load shows the error instead of an empty form, so
          // saving can never overwrite real settings with blanks.
          : _loadFailed
              ? Center(
                  child: SingleChildScrollView(
                    child: StateView.offline(
                      title: l10n.couldNotLoadYourStoreSettings,
                      onAction: () {
                        setState(() => _loading = true);
                        _load();
                      },
                    ),
                  ),
                )
          : _page([
              if (!_unlocked)
                LockedFeatureCard(
                  title: l10n.storeCustomization2,
                  message: l10n.addAStoreBannerSetOpening,
                )
              else ...[
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.banner, style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: AppSpace.sm),
                    if (_bannerUrl != null && _bannerUrl!.isNotEmpty)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: Image.network(_bannerUrl!, frameBuilder: skeletonImageFrameBuilder, height: 110, width: double.infinity, fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink()),
                      )
                    else
                      Text(l10n.noBannerYet, style: TextStyle(color: AppColors.secondaryText)),
                    const SizedBox(height: AppSpace.sm),
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _editBanner,
                      icon: const Icon(Icons.image_outlined, size: 16),
                      label: Text(
                        _bannerUrl != null && _bannerUrl!.isNotEmpty ? l10n.changeBanner : l10n.uploadBanner,
                      ),
                    ),
                  ]),
                ),
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.openingHours, style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: AppSpace.sm),
                    Wrap(spacing: 8, children: [
                      OutlinedButton(
                        onPressed: () async {
                          final t = await showTimePicker(context: context, initialTime: _open ?? const TimeOfDay(hour: 6, minute: 0));
                          if (t != null) setState(() => _open = t);
                        },
                        child: Text(_open == null ? l10n.opens : l10n.opens2(_open!.format(context))),
                      ),
                      OutlinedButton(
                        onPressed: () async {
                          final t = await showTimePicker(context: context, initialTime: _close ?? const TimeOfDay(hour: 17, minute: 0));
                          if (t != null) setState(() => _close = t);
                        },
                        child: Text(_close == null ? l10n.closes : l10n.closes2(_close!.format(context))),
                      ),
                    ]),
                    const SizedBox(height: AppSpace.md),
                    Text(l10n.operatingDays, style: TextStyle(fontWeight: FontWeight.w700)),
                    Wrap(spacing: 6, children: [
                      for (final d in _days)
                        FilterChip(
                          label: Text(_dayLabel(d)),
                          selected: _selectedDays.contains(d),
                          selectedColor: AppColors.elevatedSurface,
                          onSelected: (v) => setState(() => v ? _selectedDays.add(d) : _selectedDays.remove(d)),
                        ),
                    ]),
                  ]),
                ),
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.delivery, style: TextStyle(fontWeight: FontWeight.w700)),
                    TextField(
                      controller: _capacity,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: l10n.maxDeliveryOrdersPerDayBlank),
                    ),
                    TextField(
                      controller: _deliveryNotes,
                      decoration: InputDecoration(labelText: l10n.deliveryNotesShownToBuyers),
                    ),
                  ]),
                ),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _saving ? null : _save,
                    style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
                    child: Text(_saving ? l10n.saving : l10n.save),
                  ),
                ),
              ],
            ]),
    );
  }
}

/// ============================================================================
/// LOCATIONS (Premium)
/// ============================================================================
class SellerLocationsScreen extends StatefulWidget {
  const SellerLocationsScreen({super.key});

  @override
  State<SellerLocationsScreen> createState() => _SellerLocationsScreenState();
}

class _SellerLocationsScreenState extends State<SellerLocationsScreen> {
  static Map<String, String> get _types => {
    'MAIN_FARM': l10n.mainFarm,
    'PICKUP_POINT': l10n.pickupPoint,
    'STORE': l10n.store,
    'SECONDARY_FARM': l10n.secondaryFarm,
    'WAREHOUSE': l10n.warehouse,
    'OTHER': l10n.other,
  };

  Map<String, dynamic> _data = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// The last load failed; the screen shows Try again instead of a form.
  bool _loadFailed = false;

  Future<void> _load() async {
    _loadFailed = false;
    try {
      _data = await sellerToolsService.myLocations();
    } catch (_) {
      _loadFailed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _add() async {
    // The dialog owns its text controllers: they must stay alive until its
    // exit animation ends, so they are disposed by the dialog's State rather
    // than here as soon as showDialog returns.
    final location = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _AddLocationDialog(types: _types),
    );
    if (location == null) return;
    try {
      await sellerToolsService.addLocation(location);
      await _load();
      subscriptionService.syncWithBackend();
    } catch (e) {
      if (mounted) await showSubscriptionErrorDialog(context, e, title: l10n.cannotAddLocation);
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = (_data['results'] as List? ?? const []).whereType<Map<String, dynamic>>().toList();
    final canManage = _data['can_manage'] == true;
    final limit = (_data['limit'] as num?)?.toInt() ?? 0;
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, l10n.storeLocations),
      floatingActionButton: canManage && results.length < limit
          ? FloatingActionButton.extended(
              onPressed: _add,
              backgroundColor: AppColors.primaryGreen,
              foregroundColor: AppColors.onPrimary,
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text(l10n.addLocation),
            )
          : null,
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          // A failed load shows the error instead of an empty form, so
          // saving can never overwrite real settings with blanks.
          : _loadFailed
              ? Center(
                  child: SingleChildScrollView(
                    child: StateView.offline(
                      title: l10n.couldNotLoadYourShopLocations,
                      onAction: () {
                        setState(() => _loading = true);
                        _load();
                      },
                    ),
                  ),
                )
          : _page([
              if (!canManage)
                LockedFeatureCard(
                  title: l10n.multipleLocations,
                  requiredPlan: 'Premium',
                  message: l10n.addUpTo10FarmsPickup,
                ),
              if (canManage) UsageMeter(label: l10n.locations, used: results.length, limit: limit),
              for (final loc in results)
                _card(
                  child: Row(children: [
                    Icon(Icons.place_outlined, color: AppColors.primaryGreen),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${loc['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('${loc['location_type_display']} · ${loc['address']}',
                            style: context.text.bodySmall),
                      ]),
                    ),
                    IconButton(
                      tooltip: l10n.remove,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await sellerToolsService.deleteLocation(loc['id'] as int);
                        _load();
                      },
                    ),
                  ]),
                ),
            ]),
    );
  }
}

/// "Add location" form. Pops the new location's fields, or nothing when
/// cancelled. Its controllers live exactly as long as its TextFields.
class _AddLocationDialog extends StatefulWidget {
  const _AddLocationDialog({required this.types});

  final Map<String, String> types;

  @override
  State<_AddLocationDialog> createState() => _AddLocationDialogState();
}

class _AddLocationDialogState extends State<_AddLocationDialog> {
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _lat = TextEditingController();
  final _lon = TextEditingController();
  final _contact = TextEditingController();
  String _type = 'PICKUP_POINT';

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _lat.dispose();
    _lon.dispose();
    _contact.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(l10n.addLocation),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: _name, decoration: InputDecoration(labelText: l10n.name)),
          DropdownButtonFormField<String>(
            initialValue: _type,
            items: [for (final e in widget.types.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _type = v ?? _type),
            decoration: InputDecoration(labelText: l10n.type),
          ),
          TextField(controller: _address, decoration: InputDecoration(labelText: l10n.address)),
          TextField(controller: _lat, decoration: InputDecoration(labelText: l10n.latitude), keyboardType: TextInputType.number),
          TextField(controller: _lon, decoration: InputDecoration(labelText: l10n.longitude), keyboardType: TextInputType.number),
          TextField(controller: _contact, decoration: InputDecoration(labelText: l10n.contactNumber)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, <String, dynamic>{
            'name': _name.text.trim(),
            'location_type': _type,
            'address': _address.text.trim(),
            'latitude': _lat.text.trim(),
            'longitude': _lon.text.trim(),
            'contact_number': _contact.text.trim(),
          }),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// ============================================================================
/// SALES REPORT (Premium)
/// ============================================================================
class SalesReportScreen extends StatefulWidget {
  const SalesReportScreen({super.key});

  @override
  State<SalesReportScreen> createState() => _SalesReportScreenState();
}

class _SalesReportScreenState extends State<SalesReportScreen> {
  DateTimeRange _range = DateTimeRange(
    start: DateTime.now().subtract(const Duration(days: 29)),
    end: DateTime.now(),
  );
  Map<String, dynamic>? _report;
  Object? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _preview();
  }

  Future<void> _preview() async {
    setState(() => _loading = true);
    try {
      _report = await sellerToolsService.salesReportPreview(start: _ymd(_range.start), end: _ymd(_range.end));
      _error = null;
    } catch (e) {
      _report = null;
      _error = e;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _download() async {
    try {
      final url = await sellerToolsService.salesReportDownloadUrl(start: _ymd(_range.start), end: _ymd(_range.end));
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      if (mounted) await showSubscriptionErrorDialog(context, e, title: l10n.cannotDownloadReport);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, l10n.salesReport),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          : _page([
              if (_error != null)
                LockedFeatureCard(
                  title: l10n.downloadableSalesReport,
                  requiredPlan: 'Premium',
                  message: SubscriptionErrors.describe(_error!),
                )
              else if (r != null) ...[
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDateRangePicker(
                          context: context,
                          firstDate: DateTime.now().subtract(const Duration(days: 365)),
                          lastDate: DateTime.now(),
                          initialDateRange: _range,
                        );
                        if (picked != null) {
                          _range = picked;
                          _preview();
                        }
                      },
                      icon: const Icon(Icons.date_range_outlined, size: 16),
                      label: Text(l10n.to(r['start_date'], r['end_date'])),
                    ),
                    const SizedBox(height: AppSpace.md),
                    Wrap(spacing: 28, runSpacing: 12, children: [
                      _stat(l10n.totalSales, _money(r['total_sales'])),
                      _stat(l10n.orders, '${r['total_orders']}'),
                      _stat(l10n.quantitySold, '${r['total_quantity_sold']}'),
                    ]),
                    const SizedBox(height: AppSpace.md),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _download,
                        icon: const Icon(Icons.download_outlined),
                        label: Text(l10n.downloadCsv),
                        style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
                      ),
                    ),
                  ]),
                ),
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.productsSold, style: TextStyle(fontWeight: FontWeight.w700)),
                    if ((r['products'] as List? ?? const []).isEmpty)
                      Text(l10n.noSalesInThisRange, style: TextStyle(color: AppColors.secondaryText)),
                    for (final p in (r['products'] as List? ?? const []).whereType<Map>())
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${p['product_name']}'),
                        subtitle: Text(l10n.sold(p['quantity_sold'])),
                        trailing: Text(_money(p['revenue'])),
                      ),
                  ]),
                ),
              ],
            ]),
    );
  }
}
