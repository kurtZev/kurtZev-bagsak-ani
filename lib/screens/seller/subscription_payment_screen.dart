import 'package:flutter/material.dart';
import 'package:bagsak_ani/widgets/motion.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/api_service.dart';
import '../../services/subscription_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/image_picking.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/gcash_account_card.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// ============================================================================
/// PRO / PREMIUM GCASH PAYMENT
///
/// 1. Send the plan price to the GCash account the admin configured (read
///    from the backend on every visit, never built into the app).
/// 2. Enter the GCash reference number, amount and date, and upload the
///    receipt GCash gave you (both the reference and receipt are required).
/// 3. Submit — the payment waits for admin verification. Nothing is
///    activated until an admin approves it.
/// ============================================================================
class SubscriptionPaymentScreen extends StatefulWidget {
  final SubscriptionPlan plan;
  final SubscriptionService? service;

  /// A receipt already chosen, so tests can skip the platform image picker.
  @visibleForTesting
  final PickedImage? initialReceipt;

  const SubscriptionPaymentScreen({super.key, required this.plan, this.service, this.initialReceipt});

  @override
  State<SubscriptionPaymentScreen> createState() => _SubscriptionPaymentScreenState();
}

class _SubscriptionPaymentScreenState extends State<SubscriptionPaymentScreen> {
  late final SubscriptionService _service = widget.service ?? subscriptionService;
  final TextEditingController _referenceController = TextEditingController();
  final TextEditingController _amountController = TextEditingController();

  SubscriptionPaymentSettings? _settings;
  String? _loadError;
  bool _isLoading = true;

  late PickedImage? _receipt = widget.initialReceipt;
  DateTime _paymentDate = DateTime.now();
  bool _isSubmitting = false;
  double _progress = 0;

  static List<String> get _months => [
    l10n.monthJan, l10n.monthFeb, l10n.monthMar, l10n.monthApr, l10n.monthMay, l10n.monthJun,
    l10n.monthJul, l10n.monthAug, l10n.monthSep, l10n.monthOct, l10n.monthNov, l10n.monthDec,
  ];

  @override
  void initState() {
    super.initState();
    _referenceController.addListener(_onFieldChanged);
    _amountController.addListener(_onFieldChanged);
    _loadSettings();
  }

  @override
  void dispose() {
    _referenceController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSettings() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      final settings = await _service.fetchPaymentSettings();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = _friendly(e, fallback: l10n.couldNotLoadTheGcashPayment);
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError = l10n.couldNotLoadTheGcashPayment;
        _isLoading = false;
      });
    }
  }

  double? get _expectedPrice => _settings?.priceFor(widget.plan.id);

  static String _peso(double value) =>
      value == value.roundToDouble() ? formatPeso(value) : formatPeso(value);

  String _formatDate(DateTime date) => '${_months[date.month - 1]} ${date.day}, ${date.year}';

  /// A message a user can act on: the server's own wording, never a field
  /// name, status code or stack trace.
  static String _friendly(ApiException e, {String? fallback}) {
    fallback ??= l10n.couldNotSendYourPaymentPlease;
    if (e is NetworkException || e is UnauthorizedException) return e.message;
    final status = e.statusCode ?? 0;
    if (status >= 500 && e.errorCode == null) return fallback;
    final data = e.data;
    if (data is Map) {
      for (final key in const ['detail', 'message']) {
        final value = data[key];
        if (value is String && value.trim().isNotEmpty) return value;
      }
      for (final value in data.values) {
        if (value is List && value.isNotEmpty) return value.first.toString();
        if (value is String && value.trim().isNotEmpty) return value;
      }
    }
    return e.message.isNotEmpty ? e.message : fallback;
  }

  void _message(String text, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: isError ? AppColors.error : AppColors.primaryGreen,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _chooseReceipt() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.only(top: AppSpace.lg, bottom: AppSpace.xs),
              child: Text(l10n.gcashReceipt, style: TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.title)),
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
              title: Text(l10n.chooseScreenshotFromGallery),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: Icon(Icons.photo_camera_outlined, color: AppColors.primaryGreen),
              title: Text(l10n.takeAPhoto),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            const SizedBox(height: AppSpace.sm),
          ],
        ),
      ),
    );
    if (source == null) return;

    // Receipts need legible text, so keep more resolution than a product photo.
    final picked = await AppImagePicker.pick(
      source: source,
      maxWidth: 2000,
      maxHeight: 2000,
      imageQuality: 90,
      onError: (msg) => _message(msg, isError: true),
    );
    if (picked != null && mounted) setState(() => _receipt = picked);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _paymentDate,
      firstDate: now.subtract(const Duration(days: 90)),
      lastDate: now,
      helpText: l10n.whenDidYouPay,
    );
    if (picked != null && mounted) setState(() => _paymentDate = picked);
  }

  String get _reference => _referenceController.text.replaceAll(RegExp(r'[\s-]'), '');

  double? get _amount => double.tryParse(_amountController.text.trim().replaceAll(',', ''));

  /// The first thing still missing, or null when the form is complete.
  String? get _missing {
    if (_reference.isEmpty) return l10n.pleaseEnterTheGcashReferenceNumber;
    if (!RegExp(r'^\d{8,20}$').hasMatch(_reference)) {
      return l10n.enterTheReferenceNumberExactlyAs;
    }
    final amount = _amount;
    if (amount == null || amount <= 0) return l10n.pleaseEnterTheAmountYouPaid;
    if (_receipt == null) return l10n.pleaseUploadYourGcashPaymentReceipt;
    return null;
  }

  Future<void> _confirmAndSubmit() async {
    final problem = _missing;
    if (problem != null) {
      _message(problem, isError: true);
      return;
    }
    final settings = _settings!;
    final expected = _expectedPrice;
    final amount = _amount!;
    final mismatch = expected != null && (amount - expected).abs() > 0.001;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
        title: Text(
          l10n.submitPayment,
          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.planAmountPaidGcashReferenceReceipt(widget.plan.name, _peso(amount), _reference, settings.accountName, settings.accountNumber),
              style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.45),
            ),
            if (mismatch) ...[
              const SizedBox(height: AppSpace.md),
              Text(
                l10n.thePriceIsAPaymentFor(widget.plan.name, _peso(expected)),
                style: TextStyle(color: AppColors.error, fontSize: AppTextSize.body, fontWeight: FontWeight.w600, height: 1.4),
              ),
            ],
            const SizedBox(height: AppSpace.md),
            Text(
              l10n.anAdminWillCheckYourPayment,
              style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.small, height: 1.4),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.goBack, style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.submit, style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _isSubmitting) return;

    setState(() {
      _isSubmitting = true;
      _progress = 0;
    });
    try {
      final receipt = _receipt!;
      final message = await _service.submitPayment(
        plan: widget.plan,
        receiptBytes: receipt.bytes,
        receiptFileName: receipt.filename,
        reference: _reference,
        amountPaid: amount.toStringAsFixed(2),
        paymentDate: _paymentDate,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      _message(message);
      Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _message(_friendly(e), isError: true);
      // e.g. payments switched off, or one already sent from another device.
      if (e.errorCode == 'PAYMENT_ACCOUNT_UNAVAILABLE') await _loadSettings();
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      _message(l10n.couldNotSendYourPaymentPlease, isError: true);
    }
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSubmitting,
      child: Scaffold(
        backgroundColor: AppColors.primaryBackground,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Column(
                children: [
                  Container(
                    height: 58,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border(bottom: BorderSide(color: AppColors.border, width: 1)),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: AppSpace.xs),
                        IconButton(
                          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                          tooltip: l10n.back,
                          icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
                        ),
                        const SizedBox(width: AppSpace.xs),
                        Flexible(
                          child: Text(
                            l10n.payWithGcash,
                            style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(child: _buildBody()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return Center(child: CircularProgressIndicator(color: AppColors.primaryGreen));
    }
    final settings = _settings;
    if (_loadError != null || settings == null) {
      return _buildNotice(
        icon: Icons.wifi_off_rounded,
        title: l10n.paymentDetailsUnavailable,
        message: _loadError ?? l10n.couldNotLoadTheGcashPayment,
        showRetry: true,
      );
    }
    if (!settings.isAvailable) {
      return _buildNotice(
        icon: Icons.pause_circle_outline_rounded,
        title: l10n.gcashPaymentsArePaused,
        message: l10n.subscriptionPaymentsPausedTryLater,
        showRetry: true,
      );
    }
    final expected = _expectedPrice;
    if (expected == null) {
      return _buildNotice(
        icon: Icons.info_outline_rounded,
        title: l10n.planUnavailable,
        message: l10n.thisPlanCannotBePaidFor,
        showRetry: true,
      );
    }

    return Entrance(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xl, AppSpace.lg, AppSpace.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Plan summary
          _section(
            filled: true,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.plan, style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w600, color: AppColors.secondaryText)),
                      const SizedBox(height: AppSpace.xs),
                      Text('BagsakAni ${widget.plan.name}',
                          style: context.text.titleMedium),
                    ],
                  ),
                ),
                Text(
                  '${_peso(expected)} / ${widget.plan.durationLabel}',
                  style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.lg),

          _buildHowToPay(expected),
          const SizedBox(height: AppSpace.lg),

          // Step 1 — where to send it
          _stepTitle('1', l10n.sendExactlyTo(_peso(expected))),
          const SizedBox(height: AppSpace.md),
          GCashAccountCard(
            accountName: settings.accountName!,
            accountNumber: settings.accountNumber!,
            qrUrl: settings.qrUrl,
            instructions: settings.instructions,
          ),
          const SizedBox(height: AppSpace.xl),

          // Step 2 — payment details
          _stepTitle('2', l10n.enterYourPaymentDetails),
          const SizedBox(height: AppSpace.md),
          _label(l10n.gcashReferenceNumberRequired),
          TextField(
            key: const ValueKey('payment_reference'),
            controller: _referenceController,
            enabled: !_isSubmitting,
            maxLength: 30,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]'))],
            style: const TextStyle(fontSize: AppTextSize.bodyLarge),
            decoration: _inputDecoration(hint: 'e.g. 1234 567 890123'),
          ),
          Text(
            l10n.findItOnTheConfirmationGcash,
            style: context.text.bodySmall,
          ),
          const SizedBox(height: AppSpace.xs),
          _label(l10n.amountPaid),
          TextField(
            key: const ValueKey('amount_paid'),
            controller: _amountController,
            enabled: !_isSubmitting,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            style: const TextStyle(fontSize: AppTextSize.bodyLarge),
            decoration: _inputDecoration(hint: 'e.g. ${expected.toStringAsFixed(2)}'),
          ),
          const SizedBox(height: AppSpace.lg),
          _label(l10n.paymentDate),
          InkWell(
            onTap: _isSubmitting ? null : _pickDate,
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
              decoration: BoxDecoration(
                color: AppColors.inputBackground,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.calendar_today_rounded, size: 20, color: AppColors.primaryGreen),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Text(_formatDate(_paymentDate),
                        style: context.text.bodyLarge),
                  ),
                  Text(l10n.change, style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpace.xl),

          // Step 3 — receipt (required)
          _stepTitle('3', l10n.gcashReceipt2),
          const SizedBox(height: AppSpace.sm),
          Text(
            l10n.requiredUploadAScreenshotOfThe,
            style: TextStyle(fontSize: AppTextSize.small, color: AppColors.secondaryText, height: 1.35),
          ),
          const SizedBox(height: AppSpace.md),
          _buildReceiptPicker(),
          const SizedBox(height: AppSpace.xl),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              key: const ValueKey('submit_payment'),
              onPressed: _isSubmitting || _missing != null ? null : _confirmAndSubmit,
              style: ElevatedButton.styleFrom(
                disabledBackgroundColor: AppColors.border,
              ),
              child: _isSubmitting
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            value: _progress > 0 && _progress < 1 ? _progress : null,
                            color: AppColors.onPrimary,
                          ),
                        ),
                        const SizedBox(width: AppSpace.md),
                        Text(l10n.submitting, style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold)),
                      ],
                    )
                  : Text(l10n.submitPayment2, style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold)),
            ),
          ),
          if (!_isSubmitting && _missing != null) ...[
            const SizedBox(height: AppSpace.sm),
            Text(_missing!, style: context.text.bodySmall),
          ],
          const SizedBox(height: AppSpace.md),
          Text(
            l10n.yourPlanBecomesActiveOnlyAfter,
            style: context.text.bodySmall,
          ),
        ],
      ),
    ));
  }

  Widget _buildHowToPay(double expected) {
    final steps = [
      l10n.openGcash,
      l10n.sendExactlyToTheGcashAccount(_peso(expected)),
      l10n.completeTheTransaction,
      l10n.saveYourGcashReceipt,
      l10n.copyYourGcashReferenceNumber,
      l10n.enterTheReferenceNumberBelow,
      l10n.uploadYourGcashReceipt,
      l10n.submitThePaymentForAdminVerification,
    ];
    return _section(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.howToPay, style: context.text.titleMedium),
          const SizedBox(height: AppSpace.sm),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text('${i + 1}.',
                        style: TextStyle(fontSize: AppTextSize.body, fontWeight: FontWeight.w700, color: AppColors.primaryGreen)),
                  ),
                  Expanded(
                    child: Text(steps[i], style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, height: 1.35)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNotice({
    required IconData icon,
    required String title,
    required String message,
    bool showRetry = false,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: AppColors.secondaryText),
            const SizedBox(height: AppSpace.md),
            Text(title,
                textAlign: TextAlign.center,
                style: context.text.titleLarge),
            const SizedBox(height: AppSpace.sm),
            Text(message,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText, height: 1.4)),
            if (showRetry) ...[
              const SizedBox(height: AppSpace.lg),
              SizedBox(
                child: ElevatedButton.icon(
                  onPressed: _loadSettings,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(l10n.tryAgain2, style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({required String hint}) {
    return InputDecoration(
      hintText: hint,
      counterText: '',
      filled: true,
      fillColor: AppColors.inputBackground,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: AppColors.border),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.sm),
        child: Text(text, style: context.text.titleSmall),
      );

  Widget _stepTitle(String number, String title) {
    return Row(
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppColors.primaryGreen, shape: BoxShape.circle),
          child: Text(number, style: TextStyle(color: AppColors.onPrimary, fontWeight: FontWeight.bold, fontSize: AppTextSize.body)),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Text(title, style: context.text.titleMedium),
        ),
      ],
    );
  }

  Widget _section({required Widget child, bool filled = false}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: filled ? AppColors.elevatedSurface : AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }

  Widget _buildReceiptPicker() {
    final receipt = _receipt;
    if (receipt == null) {
      return InkWell(
        onTap: _isSubmitting ? null : _chooseReceipt,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: AppSpace.xl),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.5), width: 1.4),
          ),
          child: Column(
            children: [
              Icon(Icons.upload_file_rounded, size: 38, color: AppColors.primaryGreen),
              const SizedBox(height: AppSpace.sm),
              Text(l10n.uploadReceipt,
                  style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700, color: AppColors.primaryGreen)),
              const SizedBox(height: AppSpace.xs),
              Text(l10n.screenshotOfTheGcashReceiptJpg,
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall),
            ],
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.brightAccent, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: Center(child: Image.memory(receipt.bytes, fit: BoxFit.contain)),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 18, color: AppColors.brightAccent),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(l10n.receiptAdded,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium),
              ),
              TextButton(
                onPressed: _isSubmitting ? null : _chooseReceipt,
                child: Text(l10n.change, style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: _isSubmitting ? null : () => setState(() => _receipt = null),
                child: Text(l10n.remove, style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
