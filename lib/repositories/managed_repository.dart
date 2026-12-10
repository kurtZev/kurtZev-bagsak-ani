import 'package:flutter/foundation.dart';

import '../services/api_service.dart';
import '../utils/image_picking.dart';

/// Managed by SmartPath (the farmer's side): SmartPath staff post and run his
/// store for him, never with his password. Everything they do shows here.
class ManagedRepository {
  ManagedRepository({ApiService? api}) : _api = api;
  final ApiService? _api;
  ApiService get _a => _api ?? ApiService();

  static Map<String, dynamic> _map(dynamic r) => Map<String, dynamic>.from(r as Map);

  static List<Map<String, dynamic>> _rows(dynamic r) => [
        for (final x in ((r is Map ? r['results'] : null) as List? ?? const []))
          Map<String, dynamic>.from(x as Map),
      ];

  /// GET /api/managed/ -> {enabled, plans, consent_version, store, charge, payment_id, pending_approvals}.
  /// Null when the server cannot be reached (the card then stays hidden).
  Future<Map<String, dynamic>?> status() async {
    try {
      final r = await _a.get('/api/managed/');
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } on ApiException {
      return null;
    }
  }

  /// POST /api/managed/start/ {plan, consent: true} -> status.
  Future<Map<String, dynamic>> start(String plan) async =>
      _map(await _a.post('/api/managed/start/', body: {'plan': plan, 'consent': true}));

  /// POST /api/managed/pay/ -> {payment}: this month's fee, paid to SmartPath's account.
  Future<Map<String, dynamic>> pay() async {
    final r = await _a.post('/api/managed/pay/', body: const {});
    return Map<String, dynamic>.from((r as Map)['payment'] as Map);
  }

  Future<Map<String, dynamic>> pause() async => _map(await _a.post('/api/managed/pause/', body: const {}));
  Future<Map<String, dynamic>> resume() async => _map(await _a.post('/api/managed/resume/', body: const {}));
  Future<Map<String, dynamic>> stop() async => _map(await _a.post('/api/managed/stop/', body: const {}));

  Future<List<Map<String, dynamic>>> activity() async => _rows(await _a.get('/api/managed/activity/'));
  Future<List<Map<String, dynamic>>> access() async => _rows(await _a.get('/api/managed/access/'));
  Future<List<Map<String, dynamic>>> approvals() async => _rows(await _a.get('/api/managed/approvals/'));

  /// POST /api/managed/approvals/`id`/approve|decline/ -> the answered request.
  Future<Map<String, dynamic>> decide(int id, bool ok) async =>
      _map(await _a.post('/api/managed/approvals/$id/${ok ? 'approve' : 'decline'}/', body: const {}));

  /// POST /api/managed/send/ (note, photos): "Send to my manager".
  Future<void> send(String note, List<PickedImage> photos) async {
    await _a.multipartRequestMulti(
      method: 'POST',
      endpoint: '/api/managed/send/',
      fields: {'note': note},
      files: [for (final p in photos) MultipartFileData(field: 'photos', bytes: p.bytes, fileName: p.filename)],
    );
  }
}

final ManagedRepository managedRepository = ManagedRepository();

/// True once the server said BagsakAni switched Managed by SmartPath on
/// (its guide is listed only then; nothing is offered while it is off).
final ValueNotifier<bool> managedServiceOn = ValueNotifier<bool>(false);
