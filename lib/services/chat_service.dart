import 'package:flutter/foundation.dart';
import '../models/chat_conversation.dart';
import '../models/chat_message.dart';
import 'api_service.dart';
import 'package:bagsak_ani/localization/l10n.dart';

class ChatService {
  static final ChatService _instance = ChatService._internal();
  factory ChatService() => _instance;
  ChatService._internal();

  final ApiService _api = ApiService();

  /// Retrieve list of all conversations for the authenticated user
  Future<List<ChatConversation>> getConversations({int page = 1}) async {
    try {
      final user = await _api.getUser();
      final currentUserId = user != null ? (user['id'] is int ? user['id'] as int : int.tryParse(user['id']?.toString() ?? '')) : null;

      final response = await _api.get('/api/chat/conversations/?page=$page');
      List<dynamic> results = [];
      if (response is Map<String, dynamic> && response.containsKey('results')) {
        results = response['results'] as List<dynamic>;
      } else if (response is List<dynamic>) {
        results = response;
      }

      return results
          .map((item) => ChatConversation.fromJson(item as Map<String, dynamic>, currentUserId: currentUserId))
          .toList();
    } catch (e) {
      debugPrint('[ChatService] getConversations error: $e');
      rethrow;
    }
  }

  /// Start or retrieve an existing conversation.
  ///
  /// The backend resolves the other participant from whichever identifier is
  /// supplied, and each one names a single ID space:
  ///   [participantId] - a User id (either role). Preferred and unambiguous.
  ///   [farmerId]      - a User id.
  ///   [sellerId]      - a SellerProfile id (what Product.sellerId holds).
  ///   [productId]     - resolves to the product owner's User.
  ///
  /// The call is idempotent: opening the same chat repeatedly returns the same
  /// conversation (200) rather than creating a new one (201 only on first open).
  Future<ChatConversation> getOrCreateConversation({
    int? participantId,
    int? sellerId,
    int? farmerId,
    int? productId,
  }) async {
    const endpoint = '/api/chat/conversations/';
    final user = await _api.getUser();
    final currentUserId = user != null
        ? (user['id'] is int ? user['id'] as int : int.tryParse(user['id']?.toString() ?? ''))
        : null;

    final body = <String, dynamic>{};
    if (participantId != null) body['participant_id'] = participantId;
    if (sellerId != null) body['seller_id'] = sellerId;
    if (farmerId != null) body['farmer_id'] = farmerId;
    if (productId != null) body['product_id'] = productId;

    // Development trace. No token or credential is ever written here.
    debugPrint('START CONVERSATION');
    debugPrint('  Current User ID: ${currentUserId ?? "unknown"}');
    debugPrint('  Target participant_id: ${participantId ?? "-"} '
        'farmer_id: ${farmerId ?? "-"} seller_id(profile): ${sellerId ?? "-"} '
        'product_id: ${productId ?? "-"}');
    debugPrint('  Request URL: ${ApiService.baseUrl}$endpoint');
    debugPrint('  Request Body: $body');

    if (body.isEmpty) {
      throw ApiException(
        l10n.noSellerOrParticipantWasSupplied,
        statusCode: 400,
      );
    }

    try {
      final response = await _api.post(endpoint, body: body);
      debugPrint('  Status Code: 2xx (success)');
      debugPrint('  Response: $response');

      if (response is Map<String, dynamic>) {
        return ChatConversation.fromJson(response, currentUserId: currentUserId);
      }
      throw ApiException(l10n.unexpectedResponseFormatWhenCreatingConversation);
    } on ApiException catch (e) {
      debugPrint('  Status Code: ${e.statusCode}');
      debugPrint('  Response: ${e.data ?? e.message}');
      debugPrint('  START CONVERSATION FAILED: ${e.message}');
      rethrow;
    } catch (e) {
      debugPrint('  START CONVERSATION FAILED (transport): $e');
      rethrow;
    }
  }

  /// Human-readable reason for a failed conversation start, derived from the
  /// HTTP status. The full backend payload is logged separately by
  /// [getOrCreateConversation]; this is what the UI is allowed to show.
  static String describeStartFailure(Object error) {
    if (error is NetworkException) {
      return l10n.noConnectionCheckYourInternetAnd;
    }
    if (error is ApiException) {
      switch (error.statusCode) {
        case 400:
          final detail = _firstDetail(error.data);
          return detail ?? l10n.unableToStartThisChatCheck;
        case 401:
          return l10n.yourSessionHasExpiredPleaseLog;
        case 403:
          return l10n.youAreNotAuthorizedToStart;
        case 404:
          return l10n.theSellerCouldNotBeFound;
        case 500:
        case 502:
        case 503:
          return l10n.serverErrorWhileCreatingConversationPlease;
      }
      if (error.message.isNotEmpty) return error.message;
    }
    return l10n.couldNotStartConversationPleaseTry;
  }

  /// Pull the first readable validation string out of a DRF error body, which
  /// is either {"field": ["msg"]} or {"non_field_errors": ["msg"]}.
  static String? _firstDetail(dynamic data) {
    if (data is Map) {
      for (final value in data.values) {
        if (value is List && value.isNotEmpty) return value.first.toString();
        if (value is String && value.isNotEmpty) return value;
      }
    }
    if (data is String && data.isNotEmpty) return data;
    return null;
  }

  /// Retrieve conversation detail by ID
  Future<ChatConversation> getConversation(int conversationId) async {
    try {
      final user = await _api.getUser();
      final currentUserId = user != null ? (user['id'] is int ? user['id'] as int : int.tryParse(user['id']?.toString() ?? '')) : null;

      final response = await _api.get('/api/chat/conversations/$conversationId/');
      if (response is Map<String, dynamic>) {
        return ChatConversation.fromJson(response, currentUserId: currentUserId);
      }
      throw ApiException(l10n.unexpectedResponseFormatWhenFetchingConversation);
    } catch (e) {
      debugPrint('[ChatService] getConversation error: $e');
      rethrow;
    }
  }

  /// Retrieve paginated messages for a conversation
  Future<List<ChatMessage>> getMessages(int conversationId, {int page = 1, int? currentUserId}) async {
    try {
      int? resolvedUserId = currentUserId;
      if (resolvedUserId == null) {
        final user = await _api.getUser();
        resolvedUserId = user != null ? (user['id'] is int ? user['id'] as int : int.tryParse(user['id']?.toString() ?? '')) : null;
      }

      final response = await _api.get('/api/chat/conversations/$conversationId/messages/?page=$page');
      List<dynamic> results = [];
      if (response is Map<String, dynamic> && response.containsKey('results')) {
        results = response['results'] as List<dynamic>;
      } else if (response is List<dynamic>) {
        results = response;
      }

      return results
          .map((item) => ChatMessage.fromJson(item as Map<String, dynamic>, currentUserId: resolvedUserId))
          .toList();
    } catch (e) {
      debugPrint('[ChatService] getMessages error: $e');
      rethrow;
    }
  }

  /// Send a text message via REST API
  /// [onContactHidden] runs when the server hid contact details in this
  /// message (no paid order yet) and asks the app to say so, once.
  Future<ChatMessage> sendTextMessage(int conversationId, String content,
      {int? currentUserId, void Function()? onContactHidden}) async {
    try {
      int? resolvedUserId = currentUserId;
      if (resolvedUserId == null) {
        final user = await _api.getUser();
        resolvedUserId = user != null ? (user['id'] is int ? user['id'] as int : int.tryParse(user['id']?.toString() ?? '')) : null;
      }

      final response = await _api.post(
        '/api/chat/conversations/$conversationId/messages/',
        body: {
          'message_type': 'text',
          'content': content.trim(),
        },
      );

      if (response is Map<String, dynamic>) {
        final warning = response['contact_warning']?.toString() ?? '';
        if (warning.isNotEmpty) onContactHidden?.call();
        return ChatMessage.fromJson(response, currentUserId: resolvedUserId);
      }
      throw ApiException(l10n.unexpectedResponseFormatWhenSendingMessage);
    } catch (e) {
      debugPrint('[ChatService] sendTextMessage error: $e');
      rethrow;
    }
  }

  /// Upload an image attachment message via multipart REST
  Future<ChatMessage> sendImageMessage(
    int conversationId,
    String imagePath, {
    String? caption,
    int? currentUserId,
  }) async {
    try {
      int? resolvedUserId = currentUserId;
      if (resolvedUserId == null) {
        final user = await _api.getUser();
        resolvedUserId = user != null ? (user['id'] is int ? user['id'] as int : int.tryParse(user['id']?.toString() ?? '')) : null;
      }

      final fields = <String, String>{
        'message_type': 'image',
      };
      if (caption != null && caption.trim().isNotEmpty) {
        fields['content'] = caption.trim();
      }

      final response = await _api.multipartRequest(
        method: 'POST',
        endpoint: '/api/chat/conversations/$conversationId/messages/',
        fields: fields,
        fileField: 'image',
        filePath: imagePath,
      );

      if (response is Map<String, dynamic>) {
        return ChatMessage.fromJson(response, currentUserId: resolvedUserId);
      }
      throw ApiException(l10n.unexpectedResponseFormatWhenSendingImage);
    } catch (e) {
      debugPrint('[ChatService] sendImageMessage error: $e');
      rethrow;
    }
  }

  /// Mark messages as read in conversation
  Future<void> markMessagesAsRead(int conversationId, List<int> messageIds) async {
    if (messageIds.isEmpty) return;
    try {
      await _api.post(
        '/api/chat/conversations/$conversationId/read/',
        body: {'message_ids': messageIds},
      );
    } catch (e) {
      debugPrint('[ChatService] markMessagesAsRead error: $e');
    }
  }
}

final chatService = ChatService();
