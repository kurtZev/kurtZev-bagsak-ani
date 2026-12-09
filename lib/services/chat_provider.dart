import 'dart:async';
import 'package:flutter/material.dart';
import '../models/chat_conversation.dart';
import '../models/chat_message.dart';
import 'chat_service.dart';
import 'chat_websocket_service.dart';
import 'package:bagsak_ani/localization/l10n.dart';

class ChatProvider extends ChangeNotifier {
  final int conversationId;
  final int? currentUserId;

  ChatConversation? _conversation;
  List<ChatMessage> _messages = [];
  bool _isLoading = true;
  bool _isConnected = false;
  bool _isOtherUserTyping = false;
  String? _typingUserName;
  String? _errorMessage;

  ChatWebSocketService? _wsService;
  StreamSubscription? _msgSub;
  StreamSubscription? _typingSub;
  StreamSubscription? _readSub;
  StreamSubscription? _connSub;
  StreamSubscription? _noticeSub;

  /// True once the server hid contact details the user typed (no paid order
  /// yet). The screen shows one gentle line; nothing is blocked.
  bool _contactHidden = false;
  bool get contactHidden => _contactHidden;

  void _markContactHidden() {
    if (_contactHidden) return;
    _contactHidden = true;
    notifyListeners();
  }

  Timer? _typingDebounceTimer;
  Timer? _remoteTypingTimeoutTimer;
  bool _isLocallyTyping = false;

  ChatConversation? get conversation => _conversation;
  List<ChatMessage> get messages => _messages;
  bool get isLoading => _isLoading;
  bool get isConnected => _isConnected;
  bool get isOtherUserTyping => _isOtherUserTyping;
  String? get typingUserName => _typingUserName;
  String? get errorMessage => _errorMessage;

  ChatProvider({
    required this.conversationId,
    this.currentUserId,
  }) {
    _initialize();
  }

  Future<void> _initialize() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      // 1. Fetch conversation details & initial history via REST
      final results = await Future.wait([
        chatService.getConversation(conversationId),
        chatService.getMessages(conversationId, currentUserId: currentUserId),
      ]);

      _conversation = results[0] as ChatConversation;
      _messages = results[1] as List<ChatMessage>;

      // Mark existing unread messages as read
      _markIncomingAsRead();
    } catch (e) {
      debugPrint('[ChatProvider] Init error: $e');
      _errorMessage = l10n.failedToLoadConversationMessages;
    } finally {
      _isLoading = false;
      notifyListeners();
    }

    // 2. Connect WebSocket
    _setupWebSocket();
  }

  void _setupWebSocket() {
    _wsService?.dispose();
    _wsService = ChatWebSocketService(
      conversationId: conversationId,
      currentUserId: currentUserId,
    );

    // Message stream
    _msgSub = _wsService!.messageStream.listen(_handleIncomingMessage);

    _noticeSub?.cancel();
    _noticeSub = _wsService!.noticeStream.listen((code) {
      if (code == 'CONTACT_HIDDEN') _markContactHidden();
    });

    // Typing stream
    _typingSub = _wsService!.typingStream.listen(_handleIncomingTyping);

    // Read stream
    _readSub = _wsService!.readStream.listen(_handleIncomingRead);

    // Connection state
    _connSub = _wsService!.connectionStateStream.listen((connected) {
      _isConnected = connected;
      notifyListeners();
      if (connected) {
        // Re-sync messages when reconnected to guarantee no missed events
        _syncLatestMessages();
      }
    });

    _wsService!.connect();
  }

  void _handleIncomingMessage(ChatMessage msg) {
    final existingIndex = _messages.indexWhere((m) => m.id == msg.id);
    if (existingIndex >= 0) {
      // Message already exists, update in-place
      _messages[existingIndex] = msg;
    } else {
      // Check if this confirms an optimistic pending message
      final pendingIndex = _messages.indexWhere(
        (m) => m.isPending && m.isMine && m.content == msg.content && m.messageType == msg.messageType,
      );
      if (pendingIndex >= 0) {
        _messages[pendingIndex] = msg;
      } else {
        _messages.add(msg);
      }
    }

    // If message is from other user, automatically mark as read
    if (!msg.isMine) {
      _wsService?.sendReadReceipt([msg.id]);
      chatService.markMessagesAsRead(conversationId, [msg.id]);
    }

    notifyListeners();
  }

  void _handleIncomingTyping(Map<String, dynamic> data) {
    final isTyping = data['is_typing'] == true;
    _typingUserName = data['sender_name']?.toString();
    _isOtherUserTyping = isTyping;

    _remoteTypingTimeoutTimer?.cancel();
    if (isTyping) {
      // Safety auto-clear typing after 4 seconds
      _remoteTypingTimeoutTimer = Timer(const Duration(seconds: 4), () {
        _isOtherUserTyping = false;
        notifyListeners();
      });
    }

    notifyListeners();
  }

  void _handleIncomingRead(List<int> messageIds) {
    bool updated = false;
    for (int i = 0; i < _messages.length; i++) {
      if (messageIds.contains(_messages[i].id) && !_messages[i].isRead) {
        _messages[i] = _messages[i].copyWith(
          isRead: true,
          readAt: DateTime.now(),
        );
        updated = true;
      }
    }
    if (updated) {
      notifyListeners();
    }
  }

  Future<void> _syncLatestMessages() async {
    try {
      final latest = await chatService.getMessages(conversationId, currentUserId: currentUserId);
      for (final msg in latest) {
        final idx = _messages.indexWhere((m) => m.id == msg.id);
        if (idx >= 0) {
          _messages[idx] = msg;
        } else {
          _messages.add(msg);
        }
      }
      _messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      _markIncomingAsRead();
      notifyListeners();
    } catch (_) {}
  }

  void _markIncomingAsRead() {
    final unreadOtherIds = _messages
        .where((m) => !m.isMine && !m.isRead && m.id > 0)
        .map((m) => m.id)
        .toList();

    if (unreadOtherIds.isNotEmpty) {
      _wsService?.sendReadReceipt(unreadOtherIds);
      chatService.markMessagesAsRead(conversationId, unreadOtherIds);
    }
  }

  // ============================================================
  // CLIENT TYPING DETECTION & DEBOUNCE
  // ============================================================

  void onInputChanged(String text) {
    if (text.trim().isNotEmpty) {
      if (!_isLocallyTyping) {
        _isLocallyTyping = true;
        _wsService?.sendTyping(true);
      }

      _typingDebounceTimer?.cancel();
      _typingDebounceTimer = Timer(const Duration(milliseconds: 1500), () {
        _isLocallyTyping = false;
        _wsService?.sendTyping(false);
      });
    } else {
      if (_isLocallyTyping) {
        _isLocallyTyping = false;
        _typingDebounceTimer?.cancel();
        _wsService?.sendTyping(false);
      }
    }
  }

  // ============================================================
  // SENDING MESSAGES
  // ============================================================

  Future<void> sendText(String content) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return;

    // Reset local typing indicator
    _isLocallyTyping = false;
    _typingDebounceTimer?.cancel();
    _wsService?.sendTyping(false);

    // Optimistic pending message
    final tempId = -DateTime.now().millisecondsSinceEpoch;
    final optimisticMsg = ChatMessage(
      id: tempId,
      conversationId: conversationId,
      senderId: currentUserId ?? 0,
      senderName: l10n.you,
      messageType: 'text',
      content: trimmed,
      createdAt: DateTime.now(),
      isMine: true,
      isPending: true,
      hasError: false,
    );

    _messages.add(optimisticMsg);
    notifyListeners();

    // Prefer WebSocket if connected; fallback to REST
    bool sentViaWs = false;
    if (_isConnected && _wsService != null) {
      sentViaWs = _wsService!.sendTextMessage(trimmed);
    }

    if (!sentViaWs) {
      try {
        final serverMsg = await chatService.sendTextMessage(
          conversationId,
          trimmed,
          currentUserId: currentUserId,
          onContactHidden: _markContactHidden,
        );
        final idx = _messages.indexWhere((m) => m.id == tempId);
        if (idx >= 0) {
          _messages[idx] = serverMsg;
        } else {
          _messages.add(serverMsg);
        }
        notifyListeners();
      } catch (e) {
        debugPrint('[ChatProvider] Send text failed: $e');
        final idx = _messages.indexWhere((m) => m.id == tempId);
        if (idx >= 0) {
          _messages[idx] = _messages[idx].copyWith(isPending: false, hasError: true);
          notifyListeners();
        }
      }
    }
  }

  Future<void> sendImage(String imagePath, {String? caption}) async {
    final tempId = -DateTime.now().millisecondsSinceEpoch;
    final optimisticMsg = ChatMessage(
      id: tempId,
      conversationId: conversationId,
      senderId: currentUserId ?? 0,
      senderName: l10n.you,
      messageType: 'image',
      content: caption ?? '',
      imageUrl: imagePath,
      createdAt: DateTime.now(),
      isMine: true,
      isPending: true,
      hasError: false,
    );

    _messages.add(optimisticMsg);
    notifyListeners();

    try {
      final serverMsg = await chatService.sendImageMessage(
        conversationId,
        imagePath,
        caption: caption,
        currentUserId: currentUserId,
      );
      final idx = _messages.indexWhere((m) => m.id == tempId);
      if (idx >= 0) {
        _messages[idx] = serverMsg;
      } else {
        _messages.add(serverMsg);
      }
      notifyListeners();
    } catch (e) {
      debugPrint('[ChatProvider] Send image failed: $e');
      final idx = _messages.indexWhere((m) => m.id == tempId);
      if (idx >= 0) {
        _messages[idx] = _messages[idx].copyWith(isPending: false, hasError: true);
        notifyListeners();
      }
    }
  }

  void retryMessage(ChatMessage message) {
    _messages.removeWhere((m) => m.id == message.id);
    notifyListeners();
    if (message.isImage && message.imageUrl != null) {
      sendImage(message.imageUrl!, caption: message.content);
    } else {
      sendText(message.content);
    }
  }

  @override
  void dispose() {
    _typingDebounceTimer?.cancel();
    _remoteTypingTimeoutTimer?.cancel();
    _msgSub?.cancel();
    _typingSub?.cancel();
    _readSub?.cancel();
    _connSub?.cancel();
    _noticeSub?.cancel();
    _wsService?.dispose();
    super.dispose();
  }
}
