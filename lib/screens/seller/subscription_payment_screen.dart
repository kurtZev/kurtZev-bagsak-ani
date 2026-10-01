import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/api_service.dart';
import '../../services/subscription_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/image_picking.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/gcash_account_card.dart';

/// ============================================================================
/// PRO / PREMIUM GCASH PAYMENT
///
/// 1. Send the plan price to the GCash account the admin configured (read
///    from the backend on every visit, never built into the app).
/// 2. Enter the GCash reference number (required), amount and date, and
///    optionally attach a screenshot of the receipt GCash gave you.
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

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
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
        _loadError = _friendly(e, fallback: 'Could not load the GCash payment details. Please try again.');
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not load the GCash payment details. Please try again.';
        _isLoading = false;
      });
    }
  }

  double? get _expectedPrice => _settings?.priceFor(widget.plan.id);

  static String _peso(double value) =>
      value == value.roundToDouble() ? '₱${value.toInt()}' : '₱${value.toStringAsFixed(2)}';

  String _formatDate(DateTime date) => '${_months[date.month - 1]} ${date.day}, ${date.year}';

  /// A message a user can act on: the server's own wording, never a field
  /// name, status code or stack trace.
  static String _friendly(ApiException e, {String fallback = 'Could not send your payment. Please try again.'}) {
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
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 16, bottom: 4),
              child: Text('GCash receipt', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
              title: const Text('Choose screenshot from gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: Icon(Icons.photo_camera_outlined, color: AppColors.primaryGreen),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            const SizedBox(height: 8),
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
      helpText: 'When did you pay?',
    );
    if (picked != null && mounted) setState(() => _paymentDate = picked);
  }

  String get _reference => _referenceController.text.replaceAll(RegExp(r'[\s-]'), '');

  double? get _amount => double.tryParse(_amountController.text.trim().replaceAll(',', ''));

  /// The first thing still missing, or null when the form is complete. The
  /// receipt is optional and never listed here.
  String? get _missing {
    if (_reference.isEmpty) return 'Please enter the GCash reference number.';
    if (!RegExp(r'^\d{8,20}$').hasMatch(_reference)) {
      return 'Enter the reference number exactly as GCash shows it (numbers only).';
    }
    final amount = _amount;
    if (amount == null || amount <= 0) return 'Please enter the amount you paid.';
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Submit payment?',
          style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Plan: ${widget.plan.name}\n'
              'Amount paid: ${_peso(amount)}\n'
              'GCash reference: $_reference\n'
              'Receipt: ${_receipt != null ? 'Attached' : 'Not uploaded'}\n'
              'Paid to: ${settings.accountName} · ${settings.accountNumber}',
              style: TextStyle(color: AppColors.primaryText, fontSize: 15, height: 1.45),
            ),
            if (mismatch) ...[
              const SizedBox(height: 12),
              Text(
                'The ${widget.plan.name} price is ${_peso(expected)}. A payment for a different amount '
                'cannot be approved.',
                style: TextStyle(color: AppColors.error, fontSize: 14, fontWeight: FontWeight.w600, height: 1.4),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'An admin will check your payment. Your plan becomes active only after it is approved.',
              style: TextStyle(color: AppColors.secondaryText, fontSize: 13.5, height: 1.4),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Go back', style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryGreen,
              foregroundColor: AppColors.onPrimary,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Submit', style: TextStyle(fontWeight: FontWeight.bold)),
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
      final receipt = _receipt;
      final message = await _service.submitPayment(
        plan: widget.plan,
        receiptBytes: receipt?.bytes,
        receiptFileName: receipt?.filename ?? 'receipt.jpg',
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
      _message('Could not send your payment. Please try again.', isError: true);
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
                        const SizedBox(width: 4),
                        IconButton(
                          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                          tooltip: 'Back',
                          icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'Pay with GCash',
                            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.primaryGreen),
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
        title: 'Payment details unavailable',
        message: _loadError ?? 'Could not load the GCash payment details. Please try again.',
        showRetry: true,
      );
    }
    if (!settings.isAvailable) {
      return _buildNotice(
        icon: Icons.pause_circle_outline_rounded,
        title: 'GCash payments are paused',
        message: 'Subscription payments are not being accepted right now. Please try again later.',
        showRetry: true,
      );
    }
    final expected = _expectedPrice;
    if (expected == null) {
      return _buildNotice(
        icon: Icons.info_outline_rounded,
        title: 'Plan unavailable',
        message: 'This plan cannot be paid for right now. Please try again later.',
        showRetry: true,
      );
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 30),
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
                      Text('Plan', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.secondaryText)),
                      const SizedBox(height: 4),
                      Text('BagSakAni ${widget.plan.name}',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppColors.primaryText)),
                    ],
                  ),
                ),
                Text(
                  '${_peso(expected)} / ${widget.plan.durationLabel}',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          _buildHowToPay(expected),
          const SizedBox(height: 18),

          // Step 1 — where to send it
          _stepTitle('1', 'Send exactly ${_peso(expected)} to'),
          const SizedBox(height: 10),
          GCashAccountCard(
            accountName: settings.accountName!,
            accountNumber: settings.accountNumber!,
            qrUrl: settings.qrUrl,
            instructions: settings.instructions,
          ),
          const SizedBox(height: 22),

          // Step 2 — payment details
          _stepTitle('2', 'Enter your payment details'),
          const SizedBox(height: 10),
          _label('GCash reference number (required)'),
          TextField(
            key: const ValueKey('payment_reference'),
            controller: _referenceController,
            enabled: !_isSubmitting,
            maxLength: 30,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]'))],
            style: const TextStyle(fontSize: 17),
            decoration: _inputDecoration(hint: 'e.g. 1234 567 890123'),
          ),
          Text(
            'Find it on the confirmation GCash shows after you pay ("Ref No.").',
            style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
          ),
          const SizedBox(height: 4),
          _label('Amount paid (₱)'),
          TextField(
            key: const ValueKey('amount_paid'),
            controller: _amountController,
            enabled: !_isSubmitting,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            style: const TextStyle(fontSize: 17),
            decoration: _inputDecoration(hint: 'e.g. ${expected.toStringAsFixed(2)}'),
          ),
          const SizedBox(height: 14),
          _label('Payment date'),
          InkWell(
            onTap: _isSubmitting ? null : _pickDate,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
              decoration: BoxDecoration(
                color: AppColors.inputBackground,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.calendar_today_rounded, size: 20, color: AppColors.primaryGreen),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(_formatDate(_paymentDate),
                        style: TextStyle(fontSize: 17, color: AppColors.primaryText)),
                  ),
                  Text('Change', style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),

          // Step 3 — optional receipt
          _stepTitle('3', 'Upload GCash Receipt (Optional)'),
          const SizedBox(height: 6),
          Text(
            'The receipt comes from GCash. A screenshot is optional and only helps the admin '
            'find your payment — your reference number is what matters.',
            style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText, height: 1.35),
          ),
          const SizedBox(height: 10),
          _buildReceiptPicker(),
          const SizedBox(height: 26),

          SizedBox(
            width: double.infinity,
            height: 56,
            child: ElevatedButton(
              key: const ValueKey('submit_payment'),
              onPressed: _isSubmitting || _missing != null ? null : _confirmAndSubmit,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryGreen,
                foregroundColor: AppColors.onPrimary,
                disabledBackgroundColor: AppColors.border,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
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
                        const SizedBox(width: 10),
                        const Text('Submitting…', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                      ],
                    )
                  : const Text('Submit Payment', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            ),
          ),
          if (!_isSubmitting && _missing != null) ...[
            const SizedBox(height: 8),
            Text(_missing!, style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText)),
          ],
          const SizedBox(height: 10),
          Text(
            'Your plan becomes active only after an admin verifies your payment.',
            style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText),
          ),
        ],
      ),
    );
  }

  Widget _buildHowToPay(double expected) {
    final steps = [
      'Open GCash.',
      'Send exactly ${_peso(expected)} to the GCash account shown below.',
      'Complete the payment.',
      'Copy your GCash reference number.',
      'Enter the reference number below.',
      'You may optionally upload your GCash receipt.',
      'Submit the payment for admin verification.',
      'Wait for admin approval.',
    ];
    return _section(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('How to pay', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
          const SizedBox(height: 8),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text('${i + 1}.',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.primaryGreen)),
                  ),
                  Expanded(
                    child: Text(steps[i], style: TextStyle(fontSize: 15, color: AppColors.primaryText, height: 1.35)),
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
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: AppColors.secondaryText),
            const SizedBox(height: 12),
            Text(title,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
            const SizedBox(height: 8),
            Text(message,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: AppColors.secondaryText, height: 1.4)),
            if (showRetry) ...[
              const SizedBox(height: 18),
              SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _loadSettings,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryGreen,
                    foregroundColor: AppColors.onPrimary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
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
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: AppColors.border),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.primaryText)),
      );

  Widget _stepTitle(String number, String title) {
    return Row(
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppColors.primaryGreen, shape: BoxShape.circle),
          child: Text(number, style: TextStyle(color: AppColors.onPrimary, fontWeight: FontWeight.bold, fontSize: 14)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(title, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
        ),
      ],
    );
  }

  Widget _section({required Widget child, bool filled = false}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: filled ? AppColors.elevatedSurface : AppColors.surface,
        borderRadius: BorderRadius.circular(14),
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
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 28),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.primaryGreen.withValues(alpha: 0.5), width: 1.4),
          ),
          child: Column(
            children: [
              Icon(Icons.upload_file_rounded, size: 38, color: AppColors.primaryGreen),
              const SizedBox(height: 8),
              Text('Upload Receipt (Optional)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.primaryGreen)),
              const SizedBox(height: 4),
              Text('Screenshot of the GCash receipt (JPG, PNG or WEBP, under 5MB)',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppColors.secondaryText)),
            ],
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.brightAccent, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: Center(child: Image.memory(receipt.bytes, fit: BoxFit.contain)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.check_circle_rounded, size: 18, color: AppColors.brightAccent),
              const SizedBox(width: 6),
              Expanded(
                child: Text('Receipt added',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: AppColors.primaryText)),
              ),
              TextButton(
                onPressed: _isSubmitting ? null : _chooseReceipt,
                child: Text('Change', style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: _isSubmitting ? null : () => setState(() => _receipt = null),
                child: Text('Remove', style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
