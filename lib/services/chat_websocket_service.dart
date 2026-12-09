import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/status.dart' as status;
import '../models/chat_message.dart';
import 'api_service.dart';

/// Connects to the chat WebSocket with the Django access token (`?token=`),
/// exactly as `chat/middleware.py` expects -- the same token whether the user
/// logged in through Firebase or with a Django password.
class ChatWebSocketService {
  /// Close codes `chat/consumers.py` uses when it refuses a connection.
  static const int closeUnauthenticated = 4401;
  static const int closeNotParticipant = 4403;

  final int conversationId;
  final int? currentUserId;
  final WebSocketChannel Function(Uri uri) _connector;
  final Duration Function(int attempt) _reconnectDelay;

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _reconnectTimer;

  bool _isDisposed = false;
  bool _isConnected = false;
  int _reconnectAttempts = 0;
  static const int _maxReconnectDelaySeconds = 10;

  /// One session renewal per authentication failure; a second refusal right
  /// after it stops reconnecting instead of looping.
  bool _authRenewalUsed = false;
  bool _stopped = false;

  // Stream Controllers
  final _messageController = StreamController<ChatMessage>.broadcast();
  final _typingController = StreamController<Map<String, dynamic>>.broadcast();
  final _readController = StreamController<List<int>>.broadcast();
  final _connectionStateController = StreamController<bool>.broadcast();
  final _noticeController = StreamController<String>.broadcast();

  Stream<ChatMessage> get messageStream => _messageController.stream;
  Stream<Map<String, dynamic>> get typingStream => _typingController.stream;
  Stream<List<int>> get readStream => _readController.stream;
  Stream<bool> get connectionStateStream => _connectionStateController.stream;

  /// Server notices meant only for this sender, by code (e.g. CONTACT_HIDDEN).
  Stream<String> get noticeStream => _noticeController.stream;

  bool get isConnected => _isConnected;

  /// True once the server refused the connection for good (not a
  /// participant, or still unauthenticated after renewing the session).
  /// Messages keep going through the REST fallback.
  bool get isStopped => _stopped;

  ChatWebSocketService({
    required this.conversationId,
    this.currentUserId,
    @visibleForTesting WebSocketChannel Function(Uri uri)? connector,
    @visibleForTesting Duration Function(int attempt)? reconnectDelay,
  })  : _connector = connector ?? WebSocketChannel.connect,
        _reconnectDelay = reconnectDelay ??
            ((attempt) => Duration(seconds: (attempt * 2).clamp(1, _maxReconnectDelaySeconds)));

  /// Connect to the Django Channels WebSocket endpoint
  Future<void> connect() async {
    if (_isDisposed || _stopped) return;

    // The socket cannot renew its own token, so make sure the stored Django
    // access token is still valid (renewed through the usual refresh, or the
    // Firebase session) before handing it over.
    final token = await ApiService().getValidAccessToken();
    if (_isDisposed) return;
    if (token == null || token.isEmpty) {
      debugPrint('[ChatWS] Cannot connect: not logged in.');
      _updateConnectionState(false);
      return;
    }

    // Convert http/https base url to ws/wss
    String wsBaseUrl = ApiService.baseUrl.replaceFirst(RegExp(r'^http'), 'ws');
    final wsUri = Uri.parse('$wsBaseUrl/ws/chat/$conversationId/?token=$token');

    try {
      // Never log the token.
      debugPrint('[ChatWS] Connecting to conversation $conversationId...');
      await _subscription?.cancel();
      _channel = _connector(wsUri);

      _subscription = _channel!.stream.listen(
        _onDataReceived,
        onDone: _onDone,
        onError: _onError,
        cancelOnError: false,
      );
      // Connected only once the server confirms (the 'connection' event):
      // until then messages go through REST instead of a socket that may be
      // about to be refused.
    } catch (e) {
      debugPrint('[ChatWS] Connection failed: $e');
      _updateConnectionState(false);
      _scheduleReconnect();
    }
  }

  void _onDataReceived(dynamic rawData) {
    try {
      final Map<String, dynamic> data = jsonDecode(rawData.toString());
      final String? type = data['type']?.toString();

      if (type == 'message') {
        final msgMap = data['message'] as Map<String, dynamic>?;
        if (msgMap != null) {
          final msg = ChatMessage.fromJson(msgMap, currentUserId: currentUserId);
          _messageController.add(msg);
        }
      } else if (type == 'typing') {
        _typingController.add({
          'sender_id': data['sender_id'],
          'sender_name': data['sender_name'],
          'is_typing': data['is_typing'] == true,
        });
      } else if (type == 'read') {
        final List<dynamic>? rawIds = data['message_ids'] as List<dynamic>?;
        if (rawIds != null) {
          final List<int> ids = rawIds
              .map((id) => int.tryParse(id.toString()) ?? 0)
              .where((id) => id > 0)
              .toList();
          _readController.add(ids);
        }
      } else if (type == 'notice') {
        final code = data['code']?.toString();
        if (code != null && code.isNotEmpty) _noticeController.add(code);
      } else if (type == 'connection') {
        debugPrint('[ChatWS] Connected to conversation $conversationId.');
        _reconnectAttempts = 0;
        _authRenewalUsed = false;
        _updateConnectionState(true);
      }
    } catch (e) {
      debugPrint('[ChatWS] Error parsing message: $e');
    }
  }

  void _onDone() {
    final closeCode = _channel?.closeCode;
    debugPrint('[ChatWS] Connection closed (code $closeCode).');
    _updateConnectionState(false);
    if (_isDisposed) return;

    if (closeCode == closeNotParticipant) {
      // Not this user's conversation: retrying cannot help.
      _stop();
    } else if (closeCode == closeUnauthenticated) {
      _renewAndReconnect();
    } else {
      _scheduleReconnect();
    }
  }

  /// The server refused the token: renew the session once, then retry.
  Future<void> _renewAndReconnect() async {
    if (_authRenewalUsed) {
      _stop();
      return;
    }
    _authRenewalUsed = true;
    final token = await ApiService().forceRenewAccessToken();
    if (_isDisposed) return;
    if (token == null) {
      _stop(); // Logged out: the session could not be renewed.
      return;
    }
    _scheduleReconnect();
  }

  void _stop() {
    _stopped = true;
    _reconnectTimer?.cancel();
    debugPrint('[ChatWS] Not reconnecting to conversation $conversationId.');
  }

  void _onError(dynamic error) {
    debugPrint('[ChatWS] Error occurred: $error');
    _updateConnectionState(false);
    if (!_isDisposed) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_isDisposed || _stopped) return;
    _reconnectTimer?.cancel();

    _reconnectAttempts++;
    final delay = _reconnectDelay(_reconnectAttempts);
    debugPrint('[ChatWS] Reconnecting in ${delay.inSeconds} seconds (attempt $_reconnectAttempts)...');

    _reconnectTimer = Timer(delay, () {
      if (!_isDisposed) {
        connect();
      }
    });
  }

  void _updateConnectionState(bool connected) {
    _isConnected = connected;
    if (!_connectionStateController.isClosed) {
      _connectionStateController.add(connected);
    }
  }

  /// Send a text message via WebSocket
  bool sendTextMessage(String text) {
    if (!_isConnected || _channel == null) return false;

    try {
      final payload = jsonEncode({
        'type': 'message',
        'message_type': 'text',
        'content': text.trim(),
      });
      _channel!.sink.add(payload);
      return true;
    } catch (e) {
      debugPrint('[ChatWS] Failed to send message: $e');
      return false;
    }
  }

  /// Send a typing event (debounced on client)
  void sendTyping(bool isTyping) {
    if (!_isConnected || _channel == null) return;

    try {
      final payload = jsonEncode({
        'type': 'typing',
        'is_typing': isTyping,
      });
      _channel!.sink.add(payload);
    } catch (e) {
      debugPrint('[ChatWS] Failed to send typing: $e');
    }
  }

  /// Send a read receipt event
  void sendReadReceipt(List<int> messageIds) {
    if (!_isConnected || _channel == null || messageIds.isEmpty) return;

    try {
      final payload = jsonEncode({
        'type': 'read',
        'message_ids': messageIds,
      });
      _channel!.sink.add(payload);
    } catch (e) {
      debugPrint('[ChatWS] Failed to send read receipt: $e');
    }
  }

  /// Dispose and close connection
  void dispose() {
    _isDisposed = true;
    _reconnectTimer?.cancel();
    _subscription?.cancel();
    try {
      _channel?.sink.close(status.goingAway);
    } catch (_) {}
    _messageController.close();
    _typingController.close();
    _readController.close();
    _connectionStateController.close();
    _noticeController.close();
  }
}
