import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../services/api_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import '../utils/dates.dart';
import 'safe_network_image.dart';

/// One photo the rider took of the goods.
class GoodsPhoto {
  final String url;
  final DateTime? at;
  const GoodsPhoto({required this.url, this.at});

  static GoodsPhoto? fromJson(dynamic json) {
    if (json is! Map || (json['url']?.toString() ?? '').isEmpty) return null;
    return GoodsPhoto(url: json['url'].toString(), at: DateTime.tryParse(json['at']?.toString() ?? ''));
  }
}

/// The goods photos of one delivery, from `GET /api/delivery/orders/<id>/goods-photos/`.
class DeliveryGoodsPhotos {
  final GoodsPhoto? pickup;
  final GoodsPhoto? handover;

  /// The links stop working after this; fetch again to show them later.
  final DateTime? expiresAt;

  /// False when the delivery service could not be reached just now.
  final bool available;

  const DeliveryGoodsPhotos({this.pickup, this.handover, this.expiresAt, this.available = true});

  factory DeliveryGoodsPhotos.fromJson(Map<String, dynamic> json) => DeliveryGoodsPhotos(
        pickup: GoodsPhoto.fromJson(json['pickup']),
        handover: GoodsPhoto.fromJson(json['handover']),
        expiresAt: DateTime.tryParse(json['expires_at']?.toString() ?? ''),
        available: json['available'] != false,
      );

  static List<DeliveryGoodsPhotos> listFromJson(dynamic response) {
    final list = response is Map ? response['deliveries'] : null;
    if (list is! List) return const [];
    return [
      for (final d in list)
        if (d is Map) DeliveryGoodsPhotos.fromJson(Map<String, dynamic>.from(d)),
    ];
  }
}

/// Fetches the photos; null on any failure (the card then stays hidden).
Future<List<DeliveryGoodsPhotos>?> fetchGoodsPhotos(int orderId) async {
  try {
    final response = await ApiService().get('/api/delivery/orders/$orderId/goods-photos/');
    return DeliveryGoodsPhotos.listFromJson(response);
  } catch (_) {
    return null;
  }
}

/// "Picked up 2:14 PM" and "Handed over 3:02 PM" with the rider's photos of
/// the goods. For the buyer and the farmer on the order screen. Shows nothing
/// when the order has no delivery booked. Links are signed and short-lived,
/// so the card fetches them again once they have expired.
class GoodsPhotosCard extends StatefulWidget {
  final int orderId;

  /// For tests: replaces the server call.
  final Future<List<DeliveryGoodsPhotos>?> Function(int orderId)? load;

  const GoodsPhotosCard({super.key, required this.orderId, this.load});

  @override
  State<GoodsPhotosCard> createState() => _GoodsPhotosCardState();
}

class _GoodsPhotosCardState extends State<GoodsPhotosCard> {
  List<DeliveryGoodsPhotos> _deliveries = const [];

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    final result = await (widget.load ?? fetchGoodsPhotos)(widget.orderId);
    if (mounted && result != null) setState(() => _deliveries = result);
  }

  bool get _expired => _deliveries.any((d) => d.expiresAt != null && DateTime.now().isAfter(d.expiresAt!));

  static String _time(DateTime at) {
    final d = at.toLocal();
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final minute = d.minute.toString().padLeft(2, '0');
    final sameDay = DateUtils.isSameDay(d, DateTime.now());
    final clock = '$hour:$minute ${d.hour >= 12 ? l10n.timePm : l10n.timeAm}';
    return sameDay ? clock : '${formatShortDate(d)}, $clock';
  }

  void _openLarge(GoodsPhoto photo, String label) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Text(label, style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700)),
            ),
            InteractiveViewer(child: SafeNetworkImage(source: photo.url, fit: BoxFit.contain)),
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(l10n.close)),
          ],
        ),
      ),
    );
  }

  Widget _photo(GoodsPhoto? photo, String Function(String time) label, String waiting) {
    if (photo == null) {
      return Row(children: [
        Icon(Icons.photo_camera_outlined, size: 22, color: AppColors.secondaryText),
        const SizedBox(width: AppSpace.sm),
        Expanded(child: Text(waiting, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText))),
      ]);
    }
    final text = photo.at == null ? label('').trim() : label(_time(photo.at!));
    return InkWell(
      onTap: () {
        if (_expired) {
          _fetch();
          return;
        }
        _openLarge(photo, text);
      },
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Row(children: [
        SafeNetworkImage(
          source: photo.url,
          width: 88,
          height: 88,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Text(text,
              style: TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_deliveries.isEmpty) return const SizedBox.shrink();
    if (_expired) WidgetsBinding.instance.addPostFrameCallback((_) => _fetch());
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.goodsPhotosTitle,
              style: TextStyle(fontSize: AppTextSize.title, fontWeight: FontWeight.w700, color: AppColors.primaryGreen)),
          const SizedBox(height: AppSpace.xs),
          Text(l10n.goodsPhotosHint, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText)),
          for (final d in _deliveries) ...[
            const SizedBox(height: AppSpace.md),
            if (!d.available && d.pickup == null && d.handover == null)
              Text(l10n.goodsPhotosNotNow, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText))
            else ...[
              // Riders take one photo, at hand-over. A pickup photo shows only
              // if Delivery ever sends one; no "pickup photo: not yet" forever.
              if (d.pickup != null) ...[
                _photo(d.pickup, l10n.goodsPickedUpAt, l10n.goodsPickupPhotoWaiting),
                const SizedBox(height: AppSpace.md),
              ],
              _photo(d.handover, l10n.goodsHandedOverAt, l10n.goodsHandoverPhotoWaiting),
            ],
          ],
        ],
      ),
    );
  }
}
