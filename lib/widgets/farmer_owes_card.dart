import 'package:flutter/material.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/peso.dart';

import '../repositories/payment_repository.dart';
import '../screens/payments/pay_to_account_screen.dart';
import '../services/api_service.dart';

/// What the farmer owes BagsakAni from cash sales (the 10% fee on cash he
/// kept), whether his cash orders are paused, a Pay button, and one month of
/// BagsakAni Delivery. Hidden when he owes nothing and pays no seat.
class FarmerOwesCard extends StatefulWidget {
  const FarmerOwesCard({super.key, this.repository});
  final PaymentRepository? repository;

  @override
  State<FarmerOwesCard> createState() => _FarmerOwesCardState();
}

class _FarmerOwesCardState extends State<FarmerOwesCard> {
  Map<String, dynamic>? _status;
  bool _busy = false;
  String _vehicle = 'motorcycle';

  PaymentRepository get _repo => widget.repository ?? paymentRepository;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await _repo.owed();
    if (mounted) setState(() => _status = s);
  }

  Future<void> _open(Future<Map<String, dynamic>> Function() start) async {
    setState(() => _busy = true);
    try {
      final payment = await start();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PayToAccountScreen(payment: payment)));
      await _load();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    if (s == null) return const SizedBox.shrink();
    final owed = double.tryParse('${s['owed']}') ?? 0;
    final text = Theme.of(context).textTheme;
    return Container(
      key: const ValueKey('farmer-owes-card'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (owed > 0) ...[
          Text(l10n.farmerOwes(formatPeso(owed)), style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (s['blocked'] == true)
            Text(l10n.farmerOwesBlocked, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: AppSpace.sm),
          ElevatedButton(
            key: const ValueKey('farmer-pay-owed'),
            onPressed: _busy ? null : () => _open(_repo.payWhatIOwe),
            child: Text(l10n.farmerPayWhatIOwe),
          ),
          const SizedBox(height: AppSpace.md),
        ],
        Row(children: [
          DropdownButton<String>(
            value: _vehicle,
            onChanged: (v) => setState(() => _vehicle = v ?? 'motorcycle'),
            items: const [
              DropdownMenuItem(value: 'motorcycle', child: Text('Motorcycle')),
              DropdownMenuItem(value: 'tricycle', child: Text('Tricycle')),
              DropdownMenuItem(value: 'multicab', child: Text('Multicab')),
              DropdownMenuItem(value: 'truck', child: Text('Truck')),
            ],
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: OutlinedButton(
              key: const ValueKey('farmer-pay-seat'),
              onPressed: _busy ? null : () => _open(() => _repo.payDeliverySeat(_vehicle)),
              child: Text(l10n.seatPayMonth(formatPeso(double.tryParse('${s['seat_fee']}') ?? 300))),
            ),
          ),
        ]),
      ]),
    );
  }
}
