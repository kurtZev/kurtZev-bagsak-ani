import 'package:flutter/foundation.dart';

import 'connectivity/browser_connectivity_stub.dart'
    if (dart.library.js_interop) 'connectivity/browser_connectivity_web.dart' as browser;

/// Online / offline state for the Flutter Web (PWA) build.
///
/// Uses the browser's `navigator.onLine` and its `online` / `offline` events,
/// so no extra package is needed. On Android and iOS the app is always
/// treated as online and behaves exactly as before.
class ConnectivityService extends ChangeNotifier {
  bool _online = true;
  bool _started = false;

  bool get isOnline => _online;
  bool get isOffline => !_online;

  /// Starts listening. Safe to call more than once; does nothing off the web.
  void start() {
    if (_started || !kIsWeb) return;
    _started = true;
    _online = browser.browserIsOnline();
    browser.listenToBrowserConnectivity(_set);
  }

  void _set(bool online) {
    if (online == _online) return;
    _online = online;
    notifyListeners();
  }

  @visibleForTesting
  void debugSetOnline(bool online) => _set(online);
}

final connectivityService = ConnectivityService();
