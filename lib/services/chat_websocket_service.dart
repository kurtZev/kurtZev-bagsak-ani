import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_socket_channel/status.dart' as status;
import '../models/chat_message.dart';
import 'api_service.dart';

class ChatWebSocketService {
  final int conversationId;
  final int? currentUserId;

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _reconnectTimer;

  bool _isDisposed = false;
  bool _isConnected = false;
  int _reconnectAttempts = 0;
  static const int _maxReconnectDelaySeconds = 10;

  // Stream Controllers
  final _messageController = StreamController<ChatMessage>.broadcast();
  final _typingController = StreamController<Map<String, dynamic>>.broadcast();
  final _readController = StreamController<List<int>>.broadcast();
  final _connectionStateController = StreamController<bool>.broadcast();

  Stream<ChatMessage> get messageStream => _messageController.stream;
  Stream<Map<String, dynamic>> get typingStream => _typingController.stream;
  Stream<List<int>> get readStream => _readController.stream;
  Stream<bool> get connectionStateStream => _connectionStateController.stream;

  bool get isConnected => _isConnected;

  ChatWebSocketService({
    required this.conversationId,
    this.currentUserId,
  });

  /// Connect to the Django Channels WebSocket endpoint
  Future<void> connect() async {
    if (_isDisposed) return;

    final token = await ApiService().getAccessToken();
    if (token == null || token.isEmpty) {
      debugPrint('[ChatWS] Cannot connect: No access token found.');
      _updateConnectionState(false);
      return;
    }

    // Convert http/https base url to ws/wss
    String wsBaseUrl = ApiService.baseUrl.replaceFirst(RegExp(r'^http'), 'ws');
    final wsUri = Uri.parse('$wsBaseUrl/ws/chat/$conversationId/?token=$token');

    try {
      debugPrint('[ChatWS] Connecting to $wsUri...');
      _channel = WebSocketChannel.connect(wsUri);

      _subscription = _channel!.stream.listen(
        _onDataReceived,
        onDone: _onDone,
        onError: _onError,
        cancelOnError: false,
      );

      _updateConnectionState(true);
      _reconnectAttempts = 0;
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
      } else if (type == 'connection') {
        debugPrint('[ChatWS] Handshake established: $data');
        _updateConnectionState(true);
      }
    } catch (e) {
      debugPrint('[ChatWS] Error parsing message: $e');
    }
  }

  void _onDone() {
    debugPrint('[ChatWS] Connection closed.');
    _updateConnectionState(false);
    if (!_isDisposed) {
      _scheduleReconnect();
    }
  }

  void _onError(dynamic error) {
    debugPrint('[ChatWS] Error occurred: $error');
    _updateConnectionState(false);
    if (!_isDisposed) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_isDisposed) return;
    _reconnectTimer?.cancel();

    _reconnectAttempts++;
    final delaySeconds = (_reconnectAttempts * 2).clamp(1, _maxReconnectDelaySeconds);
    debugPrint('[ChatWS] Reconnecting in $delaySeconds seconds (attempt $_reconnectAttempts)...');

    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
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
  }
}
