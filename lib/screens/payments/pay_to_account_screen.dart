import 'dart:typed_data';

import 'package:flutter/material.dart';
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
      setState(() => _error = ref.isEmpty ? l10n.payToAccountReference : l10n.payToAccountReceipt);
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
    return Scaffold(
      appBar: AppBar(title: Text(l10n.payToAccount)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpace.lg),
          children: [
            if (payTo != null) ...[
              Text(
                l10n.payToAccountSend(formatPeso(amount), '${payTo['account_name']}', '${payTo['account_number']}'),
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
              Text('${payTo['collected_by'] ?? ''}',
                  style: text.bodySmall?.copyWith(fontStyle: FontStyle.italic)),
              const SizedBox(height: AppSpace.sm),
              SelectableText('${_payment['reference'] ?? ''}', style: text.bodySmall),
            ],
            if (note.isNotEmpty) ...[
              const SizedBox(height: AppSpace.md),
              Text(note, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: AppSpace.lg),
            if (checking)
              Text(l10n.payToAccountChecking, key: const ValueKey('pay-checking'), style: text.titleMedium)
            else ...[
              TextField(
                key: const ValueKey('pay-reference'),
                controller: _reference,
                decoration: InputDecoration(labelText: l10n.payToAccountReference),
              ),
              const SizedBox(height: AppSpace.md),
              OutlinedButton.icon(
                key: const ValueKey('pay-receipt'),
                onPressed: _sending ? null : _pick,
                icon: Icon(_receipt == null ? Icons.add_a_photo_outlined : Icons.check_circle_outline),
                label: Text(l10n.payToAccountReceipt),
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
