import 'dart:async';
import 'dart:convert';

import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/chat_websocket_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// A SimpleJWT-shaped access token expiring at [exp] (the app only reads exp).
String jwt(String id, DateTime exp) {
  String part(Map<String, dynamic> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({
    'token_type': 'access',
    'user_id': 7,
    'jti': id,
    'exp': exp.millisecondsSinceEpoch ~/ 1000,
  })}.signature';
}

final DateTime inAnHour = DateTime.now().add(const Duration(hours: 1));
final DateTime anHourAgo = DateTime.now().subtract(const Duration(hours: 1));

/// One connection attempt, driven by the test as the server.
class _FakeSocket implements WebSocketChannel {
  _FakeSocket(this.uri);

  final Uri uri;
  final StreamController<dynamic> _incoming = StreamController<dynamic>();
  final List<Map<String, dynamic>> sent = [];
  int? _closeCode;
  late final _FakeSink _sink = _FakeSink(this);

  String? get token => uri.queryParameters['token'];

  void acceptHandshake() => serverSend({'type': 'connection', 'status': 'connected', 'user_id': 7});
  void serverSend(Map<String, dynamic> event) => _incoming.add(jsonEncode(event));
  void serverClose([int? code]) {
    _closeCode = code;
    _incoming.close();
  }

  @override
  Stream get stream => _incoming.stream;
  @override
  WebSocketSink get sink => _sink;
  @override
  int? get closeCode => _closeCode;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSink implements WebSocketSink {
  _FakeSink(this.socket);
  final _FakeSocket socket;

  @override
  void add(dynamic data) => socket.sent.add(jsonDecode(data as String) as Map<String, dynamic>);
  @override
  Future close([int? closeCode, String? closeReason]) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late List<_FakeSocket> sockets;
  late List<String> backendCalls;
  late bool refreshAccepted;
  late List<String> logs;
  DebugPrintCallback? originalDebugPrint;

  late final MockClient backend = MockClient((request) async {
    backendCalls.add(request.url.path);
    if (request.url.path == '/api/auth/token/refresh/') {
      return refreshAccepted
          ? http.Response(jsonEncode({'access': jwt('renewed', inAnHour)}), 200)
          : http.Response(jsonEncode({'detail': 'Token is invalid or expired'}), 401);
    }
    return http.Response('{}', 200);
  });

  setUp(() {
    sockets = [];
    backendCalls = [];
    refreshAccepted = true;
    logs = [];
    originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => logs.add(message ?? '');
  });

  tearDown(() => debugPrint = originalDebugPrint!);

  Future<void> savedSession(String access) async {
    // Saved by a build that predates secure storage; moved over on first read.
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'auth_access_token': access,
      'auth_refresh_token': 'django-refresh',
    });
  }

  ChatWebSocketService service() => ChatWebSocketService(
        conversationId: 12,
        currentUserId: 7,
        connector: (uri) {
          final socket = _FakeSocket(uri);
          sockets.add(socket);
          return socket;
        },
        reconnectDelay: (_) => const Duration(milliseconds: 1),
      );

  Future<T> withBackend<T>(Future<T> Function() body) => http.runWithClient(body, () => backend);
  Future<void> settle() => withBackend(() => Future<void>.delayed(const Duration(milliseconds: 30)));

  test('connects with the stored Django access token, same as before Firebase', () async {
    final access = jwt('from-firebase-login', inAnHour);
    await savedSession(access);
    final ws = service();
    await withBackend(ws.connect);

    final socket = sockets.single;
    expect(socket.uri.path, '/ws/chat/12/');
    expect(socket.token, access);
    expect(backendCalls, isEmpty, reason: 'a valid token is used as is');
    ws.dispose();
  });

  test('the token never reaches the log', () async {
    final access = jwt('secret', inAnHour);
    await savedSession(access);
    final ws = service();
    await withBackend(ws.connect);
    sockets.single.acceptHandshake();
    await settle();
    expect(logs.where((l) => l.contains(access)), isEmpty);
    expect(logs.where((l) => l.contains('token=')), isEmpty);
    ws.dispose();
  });

  test('connected only after the server handshake; sending falls back until then', () async {
    await savedSession(jwt('a', inAnHour));
    final ws = service();
    final states = <bool>[];
    ws.connectionStateStream.listen(states.add);
    await withBackend(ws.connect);

    expect(ws.isConnected, isFalse);
    expect(ws.sendTextMessage('before handshake'), isFalse, reason: 'goes through REST instead');

    sockets.single.acceptHandshake();
    await settle();
    expect(ws.isConnected, isTrue);
    expect(states, [true]);
    expect(ws.sendTextMessage('  Is the rice fresh?  '), isTrue);
    expect(sockets.single.sent.single, {'type': 'message', 'message_type': 'text', 'content': 'Is the rice fresh?'});
    ws.dispose();
  });

  test('receives messages from the other participant', () async {
    await savedSession(jwt('a', inAnHour));
    final ws = service();
    final received = ws.messageStream.first;
    await withBackend(ws.connect);
    sockets.single
      ..acceptHandshake()
      ..serverSend({
        'type': 'message',
        'message': {
          'id': 55,
          'conversation': 12,
          'sender_id': 8,
          'sender_name': 'Maria',
          'content': 'Yes, harvested today.',
          'message_type': 'text',
          'is_read': false,
          'created_at': '2026-09-26T08:00:00Z',
        },
      });
    final message = await received.timeout(const Duration(seconds: 2));
    expect(message.id, 55);
    expect(message.content, 'Yes, harvested today.');
    ws.dispose();
  });

  test('an expired access token is renewed before connecting', () async {
    await savedSession(jwt('expired', anHourAgo));
    final ws = service();
    await withBackend(ws.connect);

    expect(backendCalls, ['/api/auth/token/refresh/']);
    expect(sockets.single.token, jwt('renewed', inAnHour));
    expect(await ApiService().getAccessToken(), sockets.single.token);
    ws.dispose();
  });

  test('a network drop reconnects, with a fresh token each time', () async {
    await savedSession(jwt('a', inAnHour));
    final ws = service();
    await withBackend(ws.connect);
    sockets.single.acceptHandshake();
    await settle();

    sockets.single.serverClose(); // connection lost, no close code
    await settle();
    expect(ws.isConnected, isFalse);
    expect(sockets, hasLength(2));
    sockets.last.acceptHandshake();
    await settle();
    expect(ws.isConnected, isTrue);
    expect(ws.isStopped, isFalse);
    ws.dispose();
  });

  test('refused as unauthenticated (4401): renews once, then reconnects', () async {
    await savedSession(jwt('revoked-by-server', inAnHour));
    final ws = service();
    await withBackend(ws.connect);

    sockets.single.serverClose(ChatWebSocketService.closeUnauthenticated);
    await settle();
    expect(backendCalls, contains('/api/auth/token/refresh/'));
    expect(sockets, hasLength(2));
    expect(sockets.last.token, jwt('renewed', inAnHour));

    sockets.last.acceptHandshake();
    await settle();
    expect(ws.isConnected, isTrue);
    ws.dispose();
  });

  test('refused again right after renewing: stops instead of looping', () async {
    await savedSession(jwt('a', inAnHour));
    final ws = service();
    await withBackend(ws.connect);

    sockets.single.serverClose(ChatWebSocketService.closeUnauthenticated);
    await settle();
    sockets.last.serverClose(ChatWebSocketService.closeUnauthenticated);
    await settle();

    expect(ws.isStopped, isTrue);
    expect(sockets, hasLength(2));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(sockets, hasLength(2), reason: 'no further attempts');
    ws.dispose();
  });

  test('session cannot be renewed (logged out): stops, no reconnect', () async {
    await savedSession(jwt('a', inAnHour));
    refreshAccepted = false;
    final ws = service();
    await withBackend(ws.connect);

    sockets.single.serverClose(ChatWebSocketService.closeUnauthenticated);
    await settle();
    expect(ws.isStopped, isTrue);
    expect(sockets, hasLength(1));
    ws.dispose();
  });

  test('not a participant (4403): never retried', () async {
    await savedSession(jwt('a', inAnHour));
    final ws = service();
    await withBackend(ws.connect);

    sockets.single.serverClose(ChatWebSocketService.closeNotParticipant);
    await settle();
    expect(ws.isStopped, isTrue);
    expect(sockets, hasLength(1));
    expect(backendCalls, isEmpty);
    ws.dispose();
  });

  test('logged out: no connection attempt at all', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final ws = service();
    await withBackend(ws.connect);
    expect(sockets, isEmpty);
    expect(ws.isConnected, isFalse);
    ws.dispose();
  });

  test('offline while the token needs renewing: still tries with the current token', () async {
    final expired = jwt('expired', anHourAgo);
    await savedSession(expired);
    final offline = MockClient((_) async => throw http.ClientException('Connection refused'));
    final ws = service();
    await http.runWithClient(ws.connect, () => offline);
    expect(sockets.single.token, expired);
    expect(await ApiService().getAccessToken(), expired, reason: 'the session is kept');
    ws.dispose();
  });

  test('reads the expiry of real SimpleJWT-shaped tokens', () {
    final exp = DateTime.fromMillisecondsSinceEpoch((inAnHour.millisecondsSinceEpoch ~/ 1000) * 1000);
    expect(ApiService.jwtExpiry(jwt('a', inAnHour)), exp);
    expect(ApiService.jwtExpiry('not-a-jwt'), isNull);
  });
}
