import 'dart:js_interop';

/// The browser's own view: false means there is definitely no network.
@JS('navigator.onLine')
external bool get _navigatorOnLine;

@JS('window.addEventListener')
external void _addWindowListener(String type, JSFunction listener);

bool browserIsOnline() => _navigatorOnLine;

void listenToBrowserConnectivity(void Function(bool online) onChange) {
  _addWindowListener('online', ((JSAny? _) => onChange(true)).toJS);
  _addWindowListener('offline', ((JSAny? _) => onChange(false)).toJS);
}
