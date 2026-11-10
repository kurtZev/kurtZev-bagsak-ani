import 'package:flutter/foundation.dart';

import '../models/ai_chat.dart';
import 'api_service.dart';

/// A failed AI request, with a message that is safe to show as-is.
class AiChatException implements Exception {
  final String message;

  /// Machine-readable reason from the backend (`AI_BUSY`, `MESSAGE_TOO_LONG`, ...)
  /// or a local one (`NETWORK`, `SESSION_EXPIRED`, `RATE_LIMITED`).
  final String code;

  /// Whether trying the same message again may work.
  final bool retryable;

  const AiChatException(this.message, {this.code = 'AI_ERROR', this.retryable = true});

  @override
  String toString() => message;
}

/// Talks to the Django AI API (`/api/ai/...`) through the shared [ApiService],
/// so requests use the existing base URL, the JWT from secure storage and the
/// app's usual token refresh / session-lost handling.
///
/// The app never holds an AI provider key: the server owns all AI credentials.
class AiChatService {
  AiChatService({ApiService? api}) : _api = api ?? ApiService();

  static final AiChatService instance = AiChatService();

  final ApiService _api;

  /// AI answers can take several seconds, and a sleeping Render free instance
  /// needs up to about a minute to wake. The server caps its own AI work at
  /// AI_CHAT_TIME_BUDGET_SECONDS (75 s) and answers with AI_TIMEOUT before this.
  static const Duration chatTimeout = Duration(seconds: 120);

  /// POST /api/ai/chat/
  Future<AiChatReply> send(String message, {String? conversationId}) async {
    try {
      final response = await _api.post(
        '/api/ai/chat/',
        body: {
          'message': message,
          if (conversationId != null && conversationId.isNotEmpty) 'conversation_id': conversationId,
        },
        timeout: chatTimeout,
      );
      if (response is Map<String, dynamic>) return AiChatReply.fromJson(response);
      throw const AiChatException('The assistant sent an unexpected reply. Please try again.');
    } catch (error) {
      throw _translate(error);
    }
  }

  /// GET /api/ai/conversations/?page=N — the user's conversations, newest activity first.
  Future<AiConversationPage> listConversations({int page = 1}) async {
    try {
      final response = await _api.get('/api/ai/conversations/', queryParams: {'page': '$page'});
      final rows = response is Map<String, dynamic> ? response['results'] : response;
      final items = rows is List
          ? rows.whereType<Map<String, dynamic>>().map(AiConversationSummary.fromJson).toList()
          : <AiConversationSummary>[];
      final hasMore = response is Map<String, dynamic> && response['next'] != null;
      return AiConversationPage(items: items, hasMore: hasMore);
    } catch (error) {
      throw _translate(error);
    }
  }

  /// Messages per page when opening or scrolling back through a conversation.
  static const int messagePageSize = 30;

  /// GET /api/ai/conversations/{id}/messages/ — newest page, or the page before [before].
  Future<AiMessagePage> loadMessages(String id, {int? before, int limit = messagePageSize}) async {
    try {
      final response = await _api.get('/api/ai/conversations/$id/messages/', queryParams: {
        'limit': '$limit',
        if (before != null) 'before': '$before',
      });
      if (response is! Map<String, dynamic>) return const AiMessagePage(messages: [], hasMore: false);
      final rows = response['results'];
      return AiMessagePage(
        messages: rows is List
            ? rows.whereType<Map<String, dynamic>>().map(AiChatMessage.fromHistoryJson).toList()
            : const [],
        hasMore: response['has_more'] == true,
        nextBefore: int.tryParse(response['next_before']?.toString() ?? ''),
      );
    } catch (error) {
      throw _translate(error);
    }
  }

  /// PATCH /api/ai/conversations/{id}/ — returns the saved (server-cleaned) title.
  Future<AiConversationSummary> renameConversation(String id, String title) async {
    try {
      final response = await _api.patch('/api/ai/conversations/$id/', body: {'title': title});
      if (response is Map<String, dynamic>) return AiConversationSummary.fromJson(response);
      throw const AiChatException('Could not rename this conversation. Please try again.');
    } catch (error) {
      throw _translate(error);
    }
  }

  /// DELETE /api/ai/conversations/{id}/
  Future<void> deleteConversation(String id) async {
    try {
      await _api.delete('/api/ai/conversations/$id/');
    } on ApiException catch (error) {
      if (error.statusCode == 404) return; // already gone
      throw _translate(error);
    } catch (error) {
      throw _translate(error);
    }
  }

  @visibleForTesting
  static AiChatException translate(Object error) => _translate(error);

  static AiChatException _translate(Object error) {
    if (error is AiChatException) return error;
    if (error is UnauthorizedException) {
      // ApiService has already tried to refresh the session and, if that
      // failed, notified the app (which returns the user to the login screen).
      return const AiChatException('Your session has expired. Please log in again.',
          code: 'SESSION_EXPIRED', retryable: false);
    }
    if (error is NetworkException) {
      return AiChatException(error.message, code: 'NETWORK');
    }
    if (error is ApiException) {
      final data = error.data;
      final status = error.statusCode ?? 0;
      if (status == 429) {
        return const AiChatException(
            "You're sending messages quickly. Please wait a moment and try again.",
            code: 'RATE_LIMITED');
      }
      if (data is Map && data['error'] is String && (data['error'] as String).isNotEmpty) {
        final code = (data['code'] ?? 'AI_ERROR').toString();
        // 4xx are about the request itself; sending the same text again won't help,
        // except when the conversation vanished (a new one will be started).
        final retryable = status >= 500 || code == 'CONVERSATION_NOT_FOUND';
        return AiChatException(data['error'] as String, code: code, retryable: retryable);
      }
      return AiChatException(
        status >= 500
            ? 'The assistant could not answer right now. Please try again.'
            : 'Something went wrong. Please try again.',
        retryable: status >= 500 || status == 0,
      );
    }
    return const AiChatException('Something went wrong. Please try again.');
  }
}
