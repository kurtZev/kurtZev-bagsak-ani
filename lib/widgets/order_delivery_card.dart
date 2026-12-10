import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/utils/peso.dart';

import '../guides/guides.dart';
import '../guides/tour_target.dart';
import '../repositories/delivery_repository.dart';
import '../screens/payments/pay_to_account_screen.dart';
import '../theme/app_colors.dart';
import 'app_snackbar.dart';

/// The words for who brings a farm's goods.
String deliveredByText(DeliveredBy? by) {
  if (by == null) return l10n.cfByRider;
  switch (by.kind) {
    case 'farmer':
      return l10n.cfByFarmer;
    case 'group':
      return by.name.isEmpty ? l10n.cfByRider : l10n.cfByGroup(by.name);
    default:
      return l10n.cfByRider;
  }
}

/// Confirm first, pay, then the rider (owner 2026-12-10), as the buyer sees it:
/// "Waiting for the delivery to be confirmed (by 3:30 PM)", then each farm's
/// time and rider, "Pay now" once every delivery is decided, and "I'll pick
/// it up at the farm instead" until she pays.
class OrderDeliveryCard extends StatefulWidget {
  const OrderDeliveryCard({super.key, required this.orderId, this.repository, this.onChanged});

  final String orderId;
  final DeliveryRepository? repository;

  /// After a change (pick up instead), so the screen can reload the order.
  final VoidCallback? onChanged;

  @override
  State<OrderDeliveryCard> createState() => _OrderDeliveryCardState();
}

class _OrderDeliveryCardState extends State<OrderDeliveryCard> {
  DeliveryRepository get _repo => widget.repository ?? deliveryRepository;
  Map<String, dynamic>? _order;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final o = await _repo.order(widget.orderId);
    if (mounted) setState(() => _order = o);
  }

  List<OrderFarmDelivery> get _farms => [
        for (final f in (_order?['delivery_farms'] as List? ?? const []))
          if (f is Map) OrderFarmDelivery(Map<String, dynamic>.from(f)),
      ];

  bool get _awaiting => _order?['awaiting_delivery'] == true;
  bool get _payable => _order?['payable'] == true;

  String _time(Object? iso) {
    final t = DateTime.tryParse('${iso ?? ''}')?.toLocal();
    return t == null ? '' : formatShortDateTime(t);
  }

  Future<void> _pickupInstead(OrderFarmDelivery f) async {
    setState(() => _busy = true);
    try {
      await _repo.pickupInstead(widget.orderId, f.sellerId);
      await _load();
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(content: Text(friendlyError(e, l10n.cfLinkFailed))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pay() async {
    setState(() => _busy = true);
    try {
      final payment = await _repo.checkout(widget.orderId);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PayToAccountScreen(payment: payment)));
      await _load();
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(content: Text(friendlyError(e, l10n.cfLinkFailed))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _stateText(OrderFarmDelivery f) {
    switch (f.state) {
      case 'booking':
      case 'waiting':
        return l10n.cfWaitingTitle;
      case 'confirmed':
        final from = f.windowFrom, to = f.windowTo;
        final window = from == null ? '' : '${formatShortDateTime(from)}${to == null ? '' : ' - ${formatShortDateTime(to)}'}';
        return l10n.cfAccepted(window);
      case 'released':
        switch (f.bookingStatus) {
          case 'at_pickup':
            return l10n.cfRiderAtFarm;
          case 'picked_up':
            return l10n.cfOnTheWayToYou;
          case 'delivered':
            return l10n.cfDeliveredToYou;
          default:
            return l10n.cfSentToRider;
        }
      case 'pickup':
        return f.note.isEmpty ? l10n.cfBecamePickup : '${l10n.cfBecamePickup}. ${f.note}';
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final farms = _farms.where((f) => f.isDelivery || f.wasDelivery).toList();
    if (_order == null || (farms.isEmpty && !_payable)) return const SizedBox.shrink();
    final total = double.tryParse('${_order?['total_amount'] ?? ''}') ?? 0;
    return Card(
      key: const Key('order-delivery-card'),
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: _awaiting ? AppColors.warning : AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_awaiting) ...[
              Text(
                _order?['waiting_delivery_until'] == null
                    ? l10n.cfWaitingTitle
                    : l10n.cfWaitingBy(_time(_order?['waiting_delivery_until'])),
                style: context.text.titleSmall,
              ),
              const SizedBox(height: AppSpace.xs),
              Text(l10n.cfWaitingHelp, style: context.text.bodySmall),
              const SizedBox(height: AppSpace.sm),
            ],
            for (final f in farms) ...[
              Text(f.shopName, style: context.text.titleSmall),
              if (f.isDelivery) Text('${deliveredByText(f.deliveredBy)} - ${formatPeso(f.fee)}', style: context.text.bodySmall),
              Text(_stateText(f), style: context.text.bodyMedium),
              if (f.riderName.isNotEmpty && f.state != 'pickup')
                Text(l10n.cfRider(f.riderName), style: context.text.bodySmall),
              // The rider finishes only with this code: without it the goods cannot be handed over.
              if (f.state == 'released' && f.bookingStatus != 'delivered' && f.pin.isNotEmpty)
                Container(
                  key: Key('handover-pin-${f.sellerId}'),
                  margin: const EdgeInsets.only(top: AppSpace.xs),
                  padding: const EdgeInsets.all(AppSpace.sm),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.cfHandoverCode, style: context.text.bodyMedium),
                    Text(f.pin, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 4)),
                  ]),
                ),
              if (f.state == 'released' && f.bookingStatus != 'delivered' && f.pinFor == 'recipient' && f.pinSmsLink.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('handover-pin-sms-${f.sellerId}'),
                    onPressed: () => launchUrl(Uri.parse(f.pinSmsLink)),
                    icon: const Icon(Icons.sms_outlined),
                    label: Text(l10n.cfTextCodeTo(f.recipientName)),
                  ),
                ),
              if (f.canSwitchToPickup && _order?['status'] != 'TO_SHIP')
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: Key('pickup-instead-${f.sellerId}'),
                    onPressed: _busy ? null : () => _pickupInstead(f),
                    child: Text(l10n.cfPickupInstead),
                  ),
                ),
              const SizedBox(height: AppSpace.sm),
            ],
            if (_payable) ...[
              FilledButton(
                key: const Key('order-pay-now'),
                onPressed: _busy ? null : _pay,
                child: Text(l10n.cfPayNow(formatPeso(total))),
              ),
              if (_order?['pay_by'] != null) ...[
                const SizedBox(height: AppSpace.xs),
                Text(l10n.cfPayBy(_time(_order?['pay_by'])), style: context.text.bodySmall),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// Farmer with an own-vehicle seat: "Open my deliveries" opens the
/// BagsakAni Delivery website (one-time sign-in link), where he accepts his
/// deliveries and sets the time. Nothing shows without a seat.
class MyDeliveriesButton extends StatefulWidget {
  const MyDeliveriesButton({super.key, this.repository, this.open});

  final DeliveryRepository? repository;

  /// Opens the link (url_launcher in the app; replaced in tests).
  final Future<bool> Function(String url)? open;

  @override
  State<MyDeliveriesButton> createState() => _MyDeliveriesButtonState();
}

class _MyDeliveriesButtonState extends State<MyDeliveriesButton> {
  DeliveryRepository get _repo => widget.repository ?? deliveryRepository;
  Map<String, dynamic>? _status;
  bool _busy = false;
  String? _riderCode;

  Future<void> _getRiderCode() async {
    setState(() => _busy = true);
    final code = await _repo.riderCode();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _riderCode = code;
    });
    if (code == null) {
      ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(content: Text(l10n.cfRiderCodeFailed)));
    }
  }

  @override
  void initState() {
    super.initState();
    _repo.myDeliveries().then((s) {
      if (mounted) setState(() => _status = s);
    });
  }

  Future<void> _open() async {
    setState(() => _busy = true);
    final url = await _repo.myDeliveriesLink();
    var ok = false;
    if (url != null && widget.open != null) ok = await widget.open!(url);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showAppSnackBar(SnackBar(content: Text(l10n.cfLinkFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_status?['available'] != true) return const SizedBox.shrink();
    final waiting = int.tryParse('${_status?['to_accept'] ?? 0}') ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // First visit with an own-vehicle seat: offer the deliveries guide.
      if (_status?['has_seat'] == true) const GuideOfferCard(role: 'own_vehicle'),
      TourTarget(id: 'my-deliveries', child: _card(waiting)),
    ]);
  }

  Widget _card(int waiting) {
    return Card(
      key: const Key('my-deliveries-card'),
      elevation: 0,
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: waiting > 0 ? AppColors.warning : AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.cfMyDeliveriesHelp, style: context.text.bodyMedium),
            if (waiting > 0) Text(l10n.cfToAccept('$waiting'), style: context.text.titleSmall),
            const SizedBox(height: AppSpace.sm),
            FilledButton.icon(
              key: const Key('open-my-deliveries'),
              onPressed: _busy ? null : _open,
              icon: const Icon(Icons.local_shipping_outlined),
              label: Text(l10n.cfMyDeliveries),
            ),
            if (_status?['has_seat'] == true) ...[
              const SizedBox(height: AppSpace.xs),
              if (_riderCode != null)
                SelectableText(l10n.cfRiderCodeIs(_riderCode!), key: const Key('rider-code'))
              else
                TextButton.icon(
                  key: const Key('get-rider-code'),
                  onPressed: _busy ? null : _getRiderCode,
                  icon: const Icon(Icons.badge_outlined),
                  label: Text(l10n.cfRiderCode),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
