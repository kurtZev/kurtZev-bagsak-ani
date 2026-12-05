class ChatMessage {
  final int id;
  final int conversationId;
  final int senderId;
  final String senderName;
  final String senderRole;
  final String? senderImage;
  final String messageType; // 'text' | 'image'
  final String content;
  final String? imageUrl;
  final bool isRead;
  final DateTime? readAt;
  final DateTime createdAt;
  final bool isMine;
  final bool isPending;
  final bool hasError;

  ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.senderName,
    this.senderRole = 'BUYER',
    this.senderImage,
    this.messageType = 'text',
    this.content = '',
    this.imageUrl,
    this.isRead = false,
    this.readAt,
    required this.createdAt,
    this.isMine = false,
    this.isPending = false,
    this.hasError = false,
  });

  bool get isImage => messageType == 'image';

  factory ChatMessage.fromJson(Map<String, dynamic> json, {int? currentUserId}) {
    final senderIdVal = json['sender_id'] is int
        ? json['sender_id'] as int
        : (int.tryParse(json['sender_id']?.toString() ?? '') ?? 0);

    bool isMineVal = false;
    if (json.containsKey('is_mine')) {
      isMineVal = json['is_mine'] == true;
    } else if (currentUserId != null) {
      isMineVal = senderIdVal == currentUserId;
    }

    DateTime parsedCreatedAt;
    try {
      parsedCreatedAt = json['created_at'] != null
          ? DateTime.parse(json['created_at'].toString())
          : DateTime.now();
    } catch (_) {
      parsedCreatedAt = DateTime.now();
    }

    DateTime? parsedReadAt;
    if (json['read_at'] != null) {
      try {
        parsedReadAt = DateTime.parse(json['read_at'].toString());
      } catch (_) {}
    }

    return ChatMessage(
      id: json['id'] is int ? json['id'] as int : (int.tryParse(json['id']?.toString() ?? '') ?? 0),
      conversationId: json['conversation_id'] is int
          ? json['conversation_id'] as int
          : (int.tryParse(json['conversation_id']?.toString() ?? '') ?? 0),
      senderId: senderIdVal,
      senderName: json['sender_name']?.toString() ?? 'User',
      senderRole: json['sender_role']?.toString() ?? 'BUYER',
      senderImage: json['sender_image']?.toString(),
      messageType: json['message_type']?.toString() ?? 'text',
      content: json['content']?.toString() ?? '',
      imageUrl: json['image']?.toString(),
      isRead: json['is_read'] == true,
      readAt: parsedReadAt,
      createdAt: parsedCreatedAt,
      isMine: isMineVal,
      isPending: false,
      hasError: false,
    );
  }

  ChatMessage copyWith({
    int? id,
    int? conversationId,
    int? senderId,
    String? senderName,
    String? senderRole,
    String? senderImage,
    String? messageType,
    String? content,
    String? imageUrl,
    bool? isRead,
    DateTime? readAt,
    DateTime? createdAt,
    bool? isMine,
    bool? isPending,
    bool? hasError,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      senderId: senderId ?? this.senderId,
      senderName: senderName ?? this.senderName,
      senderRole: senderRole ?? this.senderRole,
      senderImage: senderImage ?? this.senderImage,
      messageType: messageType ?? this.messageType,
      content: content ?? this.content,
      imageUrl: imageUrl ?? this.imageUrl,
      isRead: isRead ?? this.isRead,
      readAt: readAt ?? this.readAt,
      createdAt: createdAt ?? this.createdAt,
      isMine: isMine ?? this.isMine,
      isPending: isPending ?? this.isPending,
      hasError: hasError ?? this.hasError,
    );
  }
}
