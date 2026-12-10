import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';

/// Which "How it works" guides a person finished and which first-visit
/// offers they put off. Saved on the account (GET/POST /api/users/me/guides/)
/// and on the phone, so it still works offline or before sign-in.
class GuideProgress extends ChangeNotifier {
  GuideProgress({ApiService? api, this.offline = false}) : _api = api;

  final ApiService? _api;

  /// Tests: never call the server.
  final bool offline;

  static const _doneKey = 'guides_done';
  static const _laterKey = 'guides_later';

  final Set<String> done = {};
  final Set<String> later = {};
  bool _loaded = false;

  bool get loaded => _loaded;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      done.addAll(prefs.getStringList(_doneKey) ?? const []);
      later.addAll(prefs.getStringList(_laterKey) ?? const []);
    } catch (_) {}
    if (!offline) {
      try {
        final r = await (_api ?? ApiService()).get('/api/users/me/guides/');
        if (r is Map) {
          done.addAll(((r['done'] as Map?) ?? const {}).keys.map((k) => '$k'));
          later.addAll(((r['later'] as Map?) ?? const {}).keys.map((k) => '$k'));
          await _saveLocal();
        }
      } catch (_) {
        // Signed out or offline: the phone's copy is enough.
      }
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _saveLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_doneKey, done.toList());
      await prefs.setStringList(_laterKey, later.toList());
    } catch (_) {}
  }

  Future<void> _send(Map<String, String> body) async {
    if (offline) return;
    try {
      await (_api ?? ApiService()).post('/api/users/me/guides/', body: body);
    } catch (_) {}
  }

  Future<void> markDone(String guideId) async {
    done.add(guideId);
    notifyListeners();
    await _saveLocal();
    await _send({'done': guideId});
  }

  Future<void> markLater(String role) async {
    later.add(role);
    notifyListeners();
    await _saveLocal();
    await _send({'later': role});
  }

  /// The first-visit card for this role: until he finished one of its guides or tapped Later.
  bool shouldOffer(String role, Iterable<String> roleGuides) =>
      _loaded && !later.contains(role) && !roleGuides.any(done.contains);
}

final GuideProgress guideProgress = GuideProgress();
