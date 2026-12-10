import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';

import '../../repositories/payment_repository.dart';
import '../../services/api_service.dart';

/// Shows where to send the money (account, number, QR), then takes the
/// reference number and a photo of the receipt. Staff confirm the payment.
class PayToAccountScreen extends StatefulWidget {
  const PayToAccountScreen({super.key, required this.payment, this.repository});

  /// The `payment` block from the server (payment_json).
  final Map<String, dynamic> payment;
  final PaymentRepository? repository;

  @override
  State<PayToAccountScreen> createState() => _PayToAccountScreenState();
}

class _PayToAccountScreenState extends State<PayToAccountScreen> {
  final _reference = TextEditingController();
  Uint8List? _receipt;
  bool _sending = false;
  String? _error;
  late Map<String, dynamic> _payment = widget.payment;

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() => _receipt = bytes);
  }

  Future<void> _send() async {
    final ref = _reference.text.trim();
    if (ref.isEmpty || _receipt == null) {
      setState(() => _error = ref.isEmpty ? l10n.payToAccountReferenceMissing : l10n.payToAccountReceiptMissing);
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final r = await (widget.repository ?? paymentRepository)
          .sendProof(int.parse('${_payment['id']}'), ref, _receipt!);
      if (!mounted) return;
      setState(() => _payment = Map<String, dynamic>.from(r['payment'] as Map));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final payTo = _payment['pay_to'] is Map ? Map<String, dynamic>.from(_payment['pay_to'] as Map) : null;
    final amount = double.tryParse('${_payment['amount']}') ?? 0;
    final checking = _payment['transfer_step'] == 'checking';
    final note = '${_payment['note'] ?? ''}';
    final expires = DateTime.tryParse('${_payment['expires_at'] ?? ''}')?.toLocal();
    final payBy = expires == null ? null : TimeOfDay.fromDateTime(expires).format(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.payToAccount)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpace.lg),
          children: [
            if (payTo != null) ...[
              Text(
                // Numbered: send, write the code, type the reference, add the receipt.
                '1. ${l10n.payToAccountSend(formatPeso(amount), '${payTo['account_name']}', '${payTo['account_number']}')}',
                key: const ValueKey('pay-to-line'),
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              if ((payTo['qr_url'] ?? '').toString().isNotEmpty) ...[
                const SizedBox(height: AppSpace.md),
                Center(child: Image.network('${payTo['qr_url']}', height: 220, errorBuilder: (_, _, _) => const SizedBox())),
              ],
              if ('${payTo['instructions'] ?? ''}'.isNotEmpty) ...[
                const SizedBox(height: AppSpace.sm),
                Text('${payTo['instructions']}', style: text.bodyMedium),
              ],
              const SizedBox(height: AppSpace.sm),
              _CopyRow(
                key: const ValueKey('pay-copy-number'),
                value: '${payTo['account_number']}',
                word: l10n.payToAccountNumberWord,
                style: text.titleMedium,
              ),
              const SizedBox(height: AppSpace.md),
              Text('2. ${l10n.payToAccountCodeLabel}', style: text.bodyMedium),
              _CopyRow(
                key: const ValueKey('pay-copy-code'),
                value: '${_payment['reference'] ?? ''}',
                word: l10n.payToAccountCodeWord,
                style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 0.5),
              ),
              if (payBy != null && !checking) ...[
                const SizedBox(height: AppSpace.sm),
                Text(l10n.payToAccountPayBy(payBy),
                    key: const ValueKey('pay-by'), style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: AppSpace.sm),
              Text('${payTo['collected_by'] ?? ''}',
                  style: text.bodySmall?.copyWith(fontStyle: FontStyle.italic)),
            ],
            if (note.isNotEmpty) ...[
              const SizedBox(height: AppSpace.md),
              Text(note, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: AppSpace.lg),
            if (checking)
              Text(
                // A SmartPath Delivery subscription is checked by SmartPath, not BagsakAni.
                _payment['checked_by'] == 'smartpath' ? l10n.payToAccountCheckingSmartPath : l10n.payToAccountChecking,
                key: const ValueKey('pay-checking'),
                style: text.titleMedium)
            else ...[
              // The label sits above the box: inside it, "Reference number on
              // your receipt" was cut short on a phone.
              Text('3. ${l10n.payToAccountReference}', style: text.titleSmall),
              const SizedBox(height: AppSpace.xs),
              TextField(
                key: const ValueKey('pay-reference'),
                controller: _reference,
                textInputAction: TextInputAction.done,
              ),
              const SizedBox(height: AppSpace.md),
              OutlinedButton.icon(
                key: const ValueKey('pay-receipt'),
                onPressed: _sending ? null : _pick,
                icon: Icon(_receipt == null ? Icons.add_a_photo_outlined : Icons.check_circle_outline),
                label: Text('4. ${l10n.payToAccountReceipt}'),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpace.sm),
                Text(_error!, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
              ],
              const SizedBox(height: AppSpace.lg),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  key: const ValueKey('pay-submit'),
                  onPressed: _sending ? null : _send,
                  child: Text(l10n.payToAccountSubmit),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A number or code with a Copy button, so nobody retypes it into GCash.
class _CopyRow extends StatelessWidget {
  const _CopyRow({super.key, required this.value, required this.word, this.style});
  final String value;
  final String word;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    // Never break a code mid-word ("BA-CA66...4A4" + "D" on its own line
    // reads as a shorter code): it stays on one line, shrinking if it must,
    // and the Copy button moves under it when both do not fit.
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: AppSpace.sm, children: [
      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: SelectableText(value, style: style, maxLines: 1)),
      TextButton.icon(
        onPressed: () {
          Clipboard.setData(ClipboardData(text: value));
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(l10n.copied(word))));
        },
        icon: const Icon(Icons.copy_rounded, size: 18),
        label: Text(l10n.copy(word)),
      ),
    ]);
  }
}
