import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/api_service.dart';
import '../../utils/image_picking.dart';

import '../../services/seller_tools_service.dart';
import '../../services/subscription_service.dart';
import '../../utils/subscription_errors.dart';
import '../../widgets/subscription_widgets.dart';
import 'product_repository_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
String _money(dynamic v) {
  final d = double.tryParse(v?.toString() ?? '') ?? 0;
  return formatPeso(d);
}

String _date(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final l = d.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '${months[l.month - 1]} ${l.day}, $h:${l.minute.toString().padLeft(2, '0')} ${l.hour >= 12 ? 'PM' : 'AM'}';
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
      appBar: _appBar(context, 'Seller Tools'),
      body: _page([
        _tile(
          icon: Icons.insights_outlined,
          title: 'Sales & Store Analytics',
          subtitle: 'Sales summary for everyone; views, carts and peak hours on Pro.',
          screen: () => const SellerAnalyticsScreen(),
        ),
        _tile(
          icon: Icons.local_offer_outlined,
          title: 'Scheduled Bagsak Presyo',
          subtitle: 'Plan a sale that starts and ends on its own.',
          feature: PlanFeature.scheduledSale,
          screen: () => const ScheduledSalesScreen(),
        ),
        _tile(
          icon: Icons.palette_outlined,
          title: 'Store Customization',
          subtitle: 'Banner, operating days and delivery capacity.',
          feature: PlanFeature.storeCustomization,
          screen: () => const StoreCustomizationScreen(),
        ),
        _tile(
          icon: Icons.add_location_alt_outlined,
          title: 'Store Locations',
          subtitle: 'Farms, pickup points and warehouses (up to 10).',
          feature: PlanFeature.multipleLocations,
          requiredPlan: 'Premium',
          screen: () => const SellerLocationsScreen(),
        ),
        _tile(
          icon: Icons.download_outlined,
          title: 'Sales Report',
          subtitle: 'Download your sales for any date range.',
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
      appBar: _appBar(context, 'Analytics'),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          : RefreshIndicator(
              onRefresh: _load,
              child: _page([
                Text('Sales summary',
                    style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
                const SizedBox(height: AppSpace.sm),
                if (_error != null)
                  _card(child: Text(_error!, style: TextStyle(color: AppColors.error)))
                else if (s != null)
                  _card(
                    child: Wrap(spacing: 28, runSpacing: 12, children: [
                      _stat('Total sales', _money(s['total_sales'])),
                      _stat('Orders', '${s['total_orders'] ?? 0}'),
                      _stat('Completed', '${s['completed_orders'] ?? 0}'),
                      _stat('Last 30 days', _money((s['last_30_days'] as Map?)?['revenue'])),
                    ]),
                  ),
                const SizedBox(height: AppSpace.sm),
                Text('Store analytics (last 30 days)',
                    style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
                const SizedBox(height: AppSpace.sm),
                if (a == null)
                  LockedFeatureCard(
                    title: 'Advanced analytics',
                    message: _advancedError == null
                        ? 'Product views, add-to-cart vs orders, best sellers and peak buying hours.'
                        : SubscriptionErrors.describe(_advancedError!),
                  )
                else ...[
                  _card(
                    child: Wrap(spacing: 28, runSpacing: 12, children: [
                      _stat('Product views', '${a['product_views'] ?? 0}'),
                      _stat('Add to cart', '${a['add_to_cart'] ?? 0}'),
                      _stat('Orders', '${a['orders'] ?? 0}'),
                      _stat('Revenue', _money(a['revenue'])),
                      _stat('Cart → order', a['cart_to_order_rate'] == null ? '—' : '${a['cart_to_order_rate']}%'),
                    ]),
                  ),
                  _card(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Add to cart vs orders', style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: AppSpace.sm),
                      _bar('Add to cart', (a['add_to_cart'] as num?)?.toDouble() ?? 0, _maxOf(a)),
                      _bar('Orders', (a['orders'] as num?)?.toDouble() ?? 0, _maxOf(a)),
                    ]),
                  ),
                  _card(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Best-selling products', style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: AppSpace.sm),
                      if ((a['best_selling_products'] as List? ?? const []).isEmpty)
                        Text('No sales in this period yet.', style: TextStyle(color: AppColors.secondaryText)),
                      for (final row in (a['best_selling_products'] as List? ?? const []).whereType<Map>())
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${row['product_name']}'),
                          subtitle: Text('${row['quantity_sold']} sold · ${row['orders']} orders'),
                          trailing: Text(_money(row['revenue']), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ]),
                  ),
                  _card(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Peak buying hours', style: TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(height: AppSpace.sm),
                      if ((a['peak_buying_hours'] as List? ?? const []).isEmpty)
                        Text('No orders in this period yet.', style: TextStyle(color: AppColors.secondaryText)),
                      for (final h in (a['peak_buying_hours'] as List? ?? const []).whereType<Map>())
                        Text('${_hour(h['hour'])} — ${h['orders']} order(s)'),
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
      initialDate: current ?? now,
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
      _snack('Choose products, a discount, and the start and end time.');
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
      _snack('Sale scheduled. It will start and end automatically.');
      await _load();
    } catch (e) {
      if (mounted) await showSubscriptionErrorDialog(context, e, title: 'Cannot schedule sale');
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
      appBar: _appBar(context, 'Scheduled Sales'),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          // A failed load shows the error instead of an empty form, so
          // saving can never overwrite real settings with blanks.
          : _loadFailed
              ? Center(
                  child: SingleChildScrollView(
                    child: StateView.offline(
                      title: 'Could not load your scheduled sales',
                      onAction: () {
                        setState(() => _loading = true);
                        _load();
                      },
                    ),
                  ),
                )
          : _page([
              if (!_unlocked)
                const LockedFeatureCard(
                  title: 'Scheduled Bagsak Presyo',
                  message: 'Schedule discounts that start and end automatically, and notify buyers when they begin.',
                )
              else
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('New sale', style: TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.body)),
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
                      decoration: const InputDecoration(labelText: 'Discount (%)'),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final v = await _pick(_start);
                          if (v != null) setState(() => _start = v);
                        },
                        icon: const Icon(Icons.play_arrow_outlined, size: 16),
                        label: Text(_start == null ? 'Starts' : _date(_start!)),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final v = await _pick(_end ?? _start);
                          if (v != null) setState(() => _end = v);
                        },
                        icon: const Icon(Icons.stop_outlined, size: 16),
                        label: Text(_end == null ? 'Ends' : _date(_end!)),
                      ),
                    ]),
                    const SizedBox(height: AppSpace.md),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _saving ? null : _save,
                        style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
                        child: Text(_saving ? 'Saving…' : 'Schedule sale'),
                      ),
                    ),
                  ]),
                ),
              const Text('Your sales', style: TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.body)),
              const SizedBox(height: AppSpace.sm),
              if (_sales.isEmpty) Text('No scheduled sales yet.', style: TextStyle(color: AppColors.secondaryText)),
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
                        tooltip: 'Cancel sale',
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
  static const _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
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

  Future<void> _uploadBanner() async {
    final picked = await AppImagePicker.pick(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 900,
      onError: (m) => ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(content: Text(m), backgroundColor: AppColors.error)),
    );
    if (picked == null) return;
    setState(() => _saving = true);
    try {
      final response = await ApiService().multipartRequest(
        method: 'PATCH',
        endpoint: '/api/sellers/me/',
        fileField: 'banner_image',
        fileBytes: picked.bytes,
        fileName: picked.filename,
      );
      if (response is Map) _bannerUrl = response['banner_image']?.toString();
    } catch (e) {
      if (mounted) await showSubscriptionErrorDialog(context, e, title: 'Cannot upload banner');
    }
    if (mounted) setState(() => _saving = false);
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
            SnackBar(content: const Text('Store settings saved.'), backgroundColor: AppColors.primaryGreen));
      }
    } catch (e) {
      if (mounted) await showSubscriptionErrorDialog(context, e, title: 'Cannot save store settings');
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, 'Store Customization'),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          // A failed load shows the error instead of an empty form, so
          // saving can never overwrite real settings with blanks.
          : _loadFailed
              ? Center(
                  child: SingleChildScrollView(
                    child: StateView.offline(
                      title: 'Could not load your store settings',
                      onAction: () {
                        setState(() => _loading = true);
                        _load();
                      },
                    ),
                  ),
                )
          : _page([
              if (!_unlocked)
                const LockedFeatureCard(
                  title: 'Store customization',
                  message: 'Add a store banner, set opening hours and days, and cap daily deliveries.',
                )
              else ...[
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Banner', style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: AppSpace.sm),
                    if (_bannerUrl != null && _bannerUrl!.isNotEmpty)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: Image.network(_bannerUrl!, frameBuilder: skeletonImageFrameBuilder, height: 110, width: double.infinity, fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink()),
                      )
                    else
                      Text('No banner yet.', style: TextStyle(color: AppColors.secondaryText)),
                    const SizedBox(height: AppSpace.sm),
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _uploadBanner,
                      icon: const Icon(Icons.image_outlined, size: 16),
                      label: const Text('Upload banner'),
                    ),
                  ]),
                ),
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Opening hours', style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: AppSpace.sm),
                    Wrap(spacing: 8, children: [
                      OutlinedButton(
                        onPressed: () async {
                          final t = await showTimePicker(context: context, initialTime: _open ?? const TimeOfDay(hour: 6, minute: 0));
                          if (t != null) setState(() => _open = t);
                        },
                        child: Text(_open == null ? 'Opens' : 'Opens ${_open!.format(context)}'),
                      ),
                      OutlinedButton(
                        onPressed: () async {
                          final t = await showTimePicker(context: context, initialTime: _close ?? const TimeOfDay(hour: 17, minute: 0));
                          if (t != null) setState(() => _close = t);
                        },
                        child: Text(_close == null ? 'Closes' : 'Closes ${_close!.format(context)}'),
                      ),
                    ]),
                    const SizedBox(height: AppSpace.md),
                    const Text('Operating days', style: TextStyle(fontWeight: FontWeight.w700)),
                    Wrap(spacing: 6, children: [
                      for (final d in _days)
                        FilterChip(
                          label: Text(d),
                          selected: _selectedDays.contains(d),
                          selectedColor: AppColors.elevatedSurface,
                          onSelected: (v) => setState(() => v ? _selectedDays.add(d) : _selectedDays.remove(d)),
                        ),
                    ]),
                  ]),
                ),
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Delivery', style: TextStyle(fontWeight: FontWeight.w700)),
                    TextField(
                      controller: _capacity,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Max delivery orders per day (blank = no limit)'),
                    ),
                    TextField(
                      controller: _deliveryNotes,
                      decoration: const InputDecoration(labelText: 'Delivery notes shown to buyers'),
                    ),
                  ]),
                ),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _saving ? null : _save,
                    style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
                    child: Text(_saving ? 'Saving…' : 'Save'),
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
  static const _types = {
    'MAIN_FARM': 'Main farm',
    'PICKUP_POINT': 'Pickup point',
    'STORE': 'Store',
    'SECONDARY_FARM': 'Secondary farm',
    'WAREHOUSE': 'Warehouse',
    'OTHER': 'Other',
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
      builder: (_) => const _AddLocationDialog(types: _types),
    );
    if (location == null) return;
    try {
      await sellerToolsService.addLocation(location);
      await _load();
      subscriptionService.syncWithBackend();
    } catch (e) {
      if (mounted) await showSubscriptionErrorDialog(context, e, title: 'Cannot add location');
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = (_data['results'] as List? ?? const []).whereType<Map<String, dynamic>>().toList();
    final canManage = _data['can_manage'] == true;
    final limit = (_data['limit'] as num?)?.toInt() ?? 0;
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, 'Store Locations'),
      floatingActionButton: canManage && results.length < limit
          ? FloatingActionButton.extended(
              onPressed: _add,
              backgroundColor: AppColors.primaryGreen,
              foregroundColor: AppColors.onPrimary,
              icon: const Icon(Icons.add_location_alt_outlined),
              label: const Text('Add location'),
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
                      title: 'Could not load your shop locations',
                      onAction: () {
                        setState(() => _loading = true);
                        _load();
                      },
                    ),
                  ),
                )
          : _page([
              if (!canManage)
                const LockedFeatureCard(
                  title: 'Multiple locations',
                  requiredPlan: 'Premium',
                  message: 'Add up to 10 farms, pickup points, stores or warehouses. '
                      'Saved locations are kept if your plan changes.',
                ),
              if (canManage) UsageMeter(label: 'Locations', used: results.length, limit: limit),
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
                      tooltip: 'Remove',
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
      title: const Text('Add location'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
          DropdownButtonFormField<String>(
            initialValue: _type,
            items: [for (final e in widget.types.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _type = v ?? _type),
            decoration: const InputDecoration(labelText: 'Type'),
          ),
          TextField(controller: _address, decoration: const InputDecoration(labelText: 'Address')),
          TextField(controller: _lat, decoration: const InputDecoration(labelText: 'Latitude'), keyboardType: TextInputType.number),
          TextField(controller: _lon, decoration: const InputDecoration(labelText: 'Longitude'), keyboardType: TextInputType.number),
          TextField(controller: _contact, decoration: const InputDecoration(labelText: 'Contact number')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, <String, dynamic>{
            'name': _name.text.trim(),
            'location_type': _type,
            'address': _address.text.trim(),
            'latitude': _lat.text.trim(),
            'longitude': _lon.text.trim(),
            'contact_number': _contact.text.trim(),
          }),
          child: const Text('Save'),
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
      if (mounted) await showSubscriptionErrorDialog(context, e, title: 'Cannot download report');
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: _appBar(context, 'Sales Report'),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: AppColors.primaryGreen))
          : _page([
              if (_error != null)
                LockedFeatureCard(
                  title: 'Downloadable sales report',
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
                      label: Text('${r['start_date']} to ${r['end_date']}'),
                    ),
                    const SizedBox(height: AppSpace.md),
                    Wrap(spacing: 28, runSpacing: 12, children: [
                      _stat('Total sales', _money(r['total_sales'])),
                      _stat('Orders', '${r['total_orders']}'),
                      _stat('Quantity sold', '${r['total_quantity_sold']}'),
                    ]),
                    const SizedBox(height: AppSpace.md),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _download,
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('Download CSV'),
                        style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
                      ),
                    ),
                  ]),
                ),
                _card(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Products sold', style: TextStyle(fontWeight: FontWeight.w700)),
                    if ((r['products'] as List? ?? const []).isEmpty)
                      Text('No sales in this range.', style: TextStyle(color: AppColors.secondaryText)),
                    for (final p in (r['products'] as List? ?? const []).whereType<Map>())
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${p['product_name']}'),
                        subtitle: Text('${p['quantity_sold']} sold'),
                        trailing: Text(_money(p['revenue'])),
                      ),
                  ]),
                ),
              ],
            ]),
    );
  }
}
