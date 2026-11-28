import 'package:bagsak_ani/localization/l10n.dart';
class NotificationItem {
  final int id;
  final String title;
  final String message;
  final String notificationType;
  final Map<String, dynamic> data;
  final int? productId;
  final String? productName;
  final String? productImage;
  final int? relatedOrderId;
  final String? relatedOrderNumber;
  final int? relatedMessageId;
  final double? distanceKm;
  final String distanceTier;
  final int? interestScore;
  final bool isRead;
  final String pushStatus;
  final String timeAgo;
  final DateTime? createdAt;

  NotificationItem({
    required this.id,
    required this.title,
    required this.message,
    this.notificationType = 'PRODUCT_RECOMMENDATION',
    this.data = const {},
    this.productId,
    this.productName,
    this.productImage,
    this.relatedOrderId,
    this.relatedOrderNumber,
    this.relatedMessageId,
    this.distanceKm,
    this.distanceTier = '',
    this.interestScore,
    this.isRead = false,
    this.pushStatus = 'PENDING',
    this.timeAgo = '',
    this.createdAt,
  });

  String? get formattedDistance {
    if (distanceKm == null) return null;
    return l10n.kmAway(distanceKm!.toStringAsFixed(1));
  }

  bool get isBagsakPresyo => notificationType == 'BAGSAK_PRESYO';
  bool get isProductRecommendation => notificationType == 'PRODUCT_RECOMMENDATION';

  bool get isOrderNotification =>
      notificationType == 'ORDER_CONFIRMED' ||
      notificationType == 'ORDER_HARVESTED' ||
      notificationType == 'ORDER_SHIPPED' ||
      notificationType == 'ORDER_OUT_FOR_DELIVERY' ||
      notificationType == 'ORDER_DELIVERED' ||
      notificationType == 'ORDER_CANCELLED' ||
      notificationType == 'ORDER_UPDATE' ||
      notificationType == 'NEW_ORDER';

  bool get isSellerOrder => notificationType == 'NEW_ORDER';

  bool get isChatNotification => notificationType == 'NEW_CHAT_MESSAGE';

  bool get isSubscriptionNotification =>
      notificationType == 'SUBSCRIPTION_RENEWAL_REMINDER' ||
      notificationType == 'SUBSCRIPTION_RENEWED' ||
      notificationType == 'SUBSCRIPTION_EXPIRED';

  factory NotificationItem.fromJson(Map<String, dynamic> json) {
    double? dist;
    if (json['distance_km'] != null) {
      dist = double.tryParse(json['distance_km'].toString());
    }

    int? score;
    if (json['interest_score'] != null) {
      score = json['interest_score'] is int
          ? json['interest_score']
          : int.tryParse(json['interest_score'].toString());
    }

    DateTime? created;
    if (json['created_at'] != null) {
      created = DateTime.tryParse(json['created_at'].toString());
    }

    Map<String, dynamic> payloadData = {};
    if (json['data'] is Map) {
      payloadData = Map<String, dynamic>.from(json['data']);
    }

    return NotificationItem(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '') ?? 0,
      title: json['title']?.toString() ?? '',
      message: (json['body'] ?? json['message'] ?? '').toString(),
      notificationType: json['notification_type']?.toString() ?? 'PRODUCT_RECOMMENDATION',
      data: payloadData,
      productId: json['product_id'] is int ? json['product_id'] : int.tryParse(json['product_id']?.toString() ?? ''),
      productName: json['product_name']?.toString(),
      productImage: json['product_image']?.toString(),
      relatedOrderId: json['related_order_id'] is int
          ? json['related_order_id']
          : int.tryParse(json['related_order_id']?.toString() ?? ''),
      relatedOrderNumber: json['related_order_number']?.toString(),
      relatedMessageId: json['related_message_id'] is int
          ? json['related_message_id']
          : int.tryParse(json['related_message_id']?.toString() ?? ''),
      distanceKm: dist,
      distanceTier: json['distance_tier']?.toString() ?? '',
      interestScore: score,
      isRead: json['is_read'] == true,
      pushStatus: json['push_status']?.toString() ?? 'PENDING',
      timeAgo: json['time_ago']?.toString() ?? '',
      createdAt: created,
    );
  }
}

