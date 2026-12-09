import 'package:bagsak_ani/utils/peso.dart';

class ChatConversation {
  final int id;
  final int otherUserId;
  final String otherUserName;
  final String? otherUserImage;
  final String otherUserRole;
  final String? shopName;
  final int? productId;
  final String? productName;
  final String? productPrice;
  final String? productImage;
  final String? latestMessageContent;
  final String? latestMessageType;
  final DateTime? latestMessageTime;
  final int unreadCount;
  final DateTime updatedAt;

  /// False until the two have a paid order together; until then the server
  /// hides phone numbers and emails in messages.
  final bool contactsVisible;

  ChatConversation({
    required this.id,
    required this.otherUserId,
    required this.otherUserName,
    this.otherUserImage,
    this.otherUserRole = 'SELLER',
    this.shopName,
    this.productId,
    this.productName,
    this.productPrice,
    this.productImage,
    this.latestMessageContent,
    this.latestMessageType,
    this.latestMessageTime,
    this.unreadCount = 0,
    required this.updatedAt,
    this.contactsVisible = true,
  });

  String get displayName => (shopName != null && shopName!.isNotEmpty) ? shopName! : otherUserName;

  factory ChatConversation.fromJson(Map<String, dynamic> json, {int? currentUserId}) {
    final int id = json['id'] is int ? json['id'] as int : (int.tryParse(json['id']?.toString() ?? '') ?? 0);

    // Determine the other participant
    Map<String, dynamic>? otherMap = json['other_participant'] as Map<String, dynamic>?;
    if (otherMap == null) {
      final buyer = json['buyer'] as Map<String, dynamic>?;
      final farmer = json['farmer'] as Map<String, dynamic>?;
      if (currentUserId != null && buyer != null && buyer['id'] == currentUserId) {
        otherMap = farmer;
      } else {
        otherMap = buyer ?? farmer;
      }
    }

    final otherUserId = otherMap != null
        ? (otherMap['id'] is int ? otherMap['id'] as int : int.tryParse(otherMap['id']?.toString() ?? '') ?? 0)
        : 0;
    final otherUserName = otherMap?['name']?.toString() ?? 'User';
    final otherUserImage = otherMap?['profile_image']?.toString();
    final otherUserRole = otherMap?['role']?.toString() ?? 'SELLER';
    final shopName = otherMap?['shop_name']?.toString();

    // Product info if present
    final productMap = json['product'] as Map<String, dynamic>?;
    final int? productId = productMap != null
        ? (productMap['id'] is int ? productMap['id'] as int : int.tryParse(productMap['id']?.toString() ?? ''))
        : null;
    final String? productName = productMap?['name']?.toString();
    final rawPrice = double.tryParse(productMap?['price']?.toString() ?? '');
    final String? productPrice = rawPrice != null ? formatPeso(rawPrice) : null;
    final String? productImage = productMap?['image']?.toString();

    // Latest message
    final latestMsgMap = json['latest_message'] as Map<String, dynamic>?;
    final String? latestMessageContent = latestMsgMap?['content']?.toString();
    final String? latestMessageType = latestMsgMap?['message_type']?.toString();
    DateTime? latestMessageTime;
    if (latestMsgMap?['created_at'] != null) {
      try {
        latestMessageTime = DateTime.parse(latestMsgMap!['created_at'].toString());
      } catch (_) {}
    }

    final unreadCount = json['unread_count'] is int
        ? json['unread_count'] as int
        : (int.tryParse(json['unread_count']?.toString() ?? '') ?? 0);

    DateTime updatedAt;
    try {
      updatedAt = json['updated_at'] != null ? DateTime.parse(json['updated_at'].toString()) : DateTime.now();
    } catch (_) {
      updatedAt = DateTime.now();
    }

    return ChatConversation(
      id: id,
      otherUserId: otherUserId,
      otherUserName: otherUserName,
      otherUserImage: otherUserImage,
      otherUserRole: otherUserRole,
      shopName: shopName,
      productId: productId,
      productName: productName,
      productPrice: productPrice,
      productImage: productImage,
      latestMessageContent: latestMessageContent,
      latestMessageType: latestMessageType,
      latestMessageTime: latestMessageTime,
      unreadCount: unreadCount,
      updatedAt: updatedAt,
      contactsVisible: json['contacts_visible'] != false,
    );
  }
}
