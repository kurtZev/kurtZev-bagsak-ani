import 'package:flutter/foundation.dart';

import '../models/ai_chat.dart';
import 'ai_chat_service.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// State of the AI chat screen: the current conversation, the request in
/// flight and failures. One request at a time — repeated taps on Send while a
/// reply is loading are ignored, so a message is never sent twice.
class AiChatController extends ChangeNotifier {
  AiChatController({AiChatService? service}) : _service = service ?? AiChatService.instance;

  final AiChatService _service;

  /// Same limit as the server (AI_ASSISTANT_MAX_MESSAGE_CHARS).
  static const int maxMessageLength = 1000;

  final List<AiChatMessage> _messages = [];
  List<AiChatMessage> get messages => List.unmodifiable(_messages);

  String? _conversationId;
  String? get conversationId => _conversationId;

  bool _isSending = false;
  bool get isSending => _isSending;

  bool _isLoadingConversation = false;
  bool get isLoadingConversation => _isLoadingConversation;

  /// A problem loading a saved conversation (shown in place of the messages).
  String? _loadError;
  String? get loadError => _loadError;
  String? _failedLoadId;

  bool _disposed = false;
  int _localCounter = 0;

  bool get isEmpty => _messages.isEmpty;
  bool get canSend => !_isSending && !_isLoadingConversation;

  String _nextLocalId() => 'local-${DateTime.now().microsecondsSinceEpoch}-${_localCounter++}';

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Sends [text]. Returns false when nothing was sent (empty, too long, or a
  /// reply is still loading).
  Future<bool> send(String text) async {
    final message = text.trim();
    if (message.isEmpty || message.length > maxMessageLength || !canSend) return false;
    final pending = AiChatMessage(
      localId: _nextLocalId(),
      role: AiMessageRole.user,
      text: message,
      createdAt: DateTime.now(),
      delivery: AiDeliveryState.sending,
    );
    _messages.add(pending);
    await _deliver(pending);
    return true;
  }

  /// Sends a failed message again (same bubble, no duplicate).
  Future<void> retry(AiChatMessage failed) async {
    if (!canSend || !failed.isUser || !failed.isFailed) return;
    final index = _messages.indexWhere((m) => m.localId == failed.localId);
    if (index < 0) return;
    final again = failed.copyWith(delivery: AiDeliveryState.sending, clearError: true);
    _messages[index] = again;
    await _deliver(again);
  }

  Future<void> _deliver(AiChatMessage pending) async {
    _isSending = true;
    _notify();
    try {
      AiChatReply reply;
      try {
        reply = await _service.send(pending.text, conversationId: _conversationId);
      } on AiChatException catch (error) {
        if (error.code != 'CONVERSATION_NOT_FOUND') rethrow;
        // The conversation was deleted elsewhere or expired: continue in a new one.
        _conversationId = null;
        reply = await _service.send(pending.text);
      }
      if (_disposed) return;
      if (_conversationId == null && reply.conversationId.isNotEmpty) {
        // A new conversation is titled by the server from this first question.
        _title = null;
      }
      _conversationId = reply.conversationId.isNotEmpty ? reply.conversationId : _conversationId;
      _replace(pending.localId, pending.copyWith(delivery: AiDeliveryState.sent, clearError: true));
      _messages.add(reply.message);
    } on AiChatException catch (error) {
      _replace(pending.localId, pending.copyWith(delivery: AiDeliveryState.failed, errorMessage: error.message));
    } catch (_) {
      _replace(pending.localId, pending.copyWith(
          delivery: AiDeliveryState.failed, errorMessage: l10n.somethingWentWrongPleaseTryAgain));
    } finally {
      _isSending = false;
      _notify();
    }
  }

  void _replace(String localId, AiChatMessage message) {
    final index = _messages.indexWhere((m) => m.localId == localId);
    if (index >= 0) _messages[index] = message;
  }

  /// Title of the open conversation (from the history list or a rename).
  String? _title;
  String? get title => _title;

  // Older messages are fetched a page at a time, never the whole history.
  int? _nextBefore;
  bool _hasEarlier = false;
  bool get hasEarlier => _hasEarlier;
  bool _isLoadingEarlier = false;
  bool get isLoadingEarlier => _isLoadingEarlier;
  String? _earlierError;
  String? get earlierError => _earlierError;

  /// Opens a saved conversation from the history list (its newest page).
  Future<void> openConversation(String id, {String? title}) async {
    if (_isSending) return;
    _isLoadingConversation = true;
    _loadError = null;
    _failedLoadId = null;
    _earlierError = null;
    _messages.clear();
    _conversationId = id;
    _title = title;
    _hasEarlier = false;
    _nextBefore = null;
    _notify();
    try {
      final page = await _service.loadMessages(id);
      if (_disposed) return;
      _messages.addAll(page.messages);
      _hasEarlier = page.hasMore;
      _nextBefore = page.nextBefore;
    } on AiChatException catch (error) {
      _loadError = error.message;
      _failedLoadId = id;
      _conversationId = null;
    } finally {
      _isLoadingConversation = false;
      _notify();
    }
  }

  Future<void> retryLoad() async {
    final id = _failedLoadId;
    if (id != null) await openConversation(id, title: _title);
  }

  /// Prepends the page of messages before the oldest one shown.
  /// Returns how many messages were added.
  Future<int> loadEarlier() async {
    final id = _conversationId;
    if (id == null || !_hasEarlier || _isLoadingEarlier || _nextBefore == null) return 0;
    _isLoadingEarlier = true;
    _earlierError = null;
    _notify();
    try {
      final page = await _service.loadMessages(id, before: _nextBefore);
      if (_disposed || id != _conversationId) return 0;
      _messages.insertAll(0, page.messages);
      _hasEarlier = page.hasMore;
      _nextBefore = page.nextBefore;
      return page.messages.length;
    } on AiChatException catch (error) {
      _earlierError = error.message;
      return 0;
    } finally {
      _isLoadingEarlier = false;
      _notify();
    }
  }

  /// Renames a conversation; the server returns the cleaned title.
  Future<AiConversationSummary> rename(String id, String title) async {
    final saved = await _service.renameConversation(id, title.trim());
    if (id == _conversationId) {
      _title = saved.title;
      _notify();
    }
    return saved;
  }

  /// Starts over without deleting anything on the server.
  void startNewConversation() {
    if (_isSending) return;
    _messages.clear();
    _conversationId = null;
    _title = null;
    _hasEarlier = false;
    _nextBefore = null;
    _earlierError = null;
    _loadError = null;
    _failedLoadId = null;
    _notify();
  }

  /// Deletes the current conversation on the server, then starts over.
  /// Throws [AiChatException] if the server refused; the chat is kept then.
  Future<void> clearConversation() async {
    if (_isSending) return;
    final id = _conversationId;
    if (id != null) await _service.deleteConversation(id);
    startNewConversation();
  }

  Future<AiConversationPage> loadHistory({int page = 1}) => _service.listConversations(page: page);

  Future<void> deleteFromHistory(String id) async {
    await _service.deleteConversation(id);
    if (id == _conversationId) startNewConversation();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
