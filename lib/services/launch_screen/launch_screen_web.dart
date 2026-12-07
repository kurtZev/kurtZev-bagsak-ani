import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// The web build shows an HTML launch screen (web/index.html) while the
/// engine loads. These two calls let the app's splash screen take over from
/// it at the right moment. Both are safe if the page does not define them.

/// How much longer the HTML logo animation still needs to finish.
Duration browserLaunchScreenRemaining() {
  try {
    if (!globalContext.has('bagsakaniLaunchRemainingMs')) return Duration.zero;
    final value = globalContext.callMethod<JSNumber?>('bagsakaniLaunchRemainingMs'.toJS);
    final ms = value?.toDartDouble ?? 0;
    return Duration(milliseconds: ms.isFinite ? ms.clamp(0, 2000).round() : 0);
  } catch (_) {
    return Duration.zero;
  }
}

/// Removes the HTML launch screen, revealing the app underneath.
void hideBrowserLaunchScreen() {
  try {
    if (globalContext.has('bagsakaniHideLaunch')) {
      globalContext.callMethod<JSAny?>('bagsakaniHideLaunch'.toJS);
    }
  } catch (_) {
    // The page removes it by itself after a short wait.
  }
}
