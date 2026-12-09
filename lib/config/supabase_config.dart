import 'package:flutter/foundation.dart' show kIsWeb;

/// Where BagsakAni accounts sign in: the "BagsakAni" Supabase project
/// (email + password and Google). The app trades the Supabase session for
/// the usual Django session at `/api/auth/supabase/`.
///
/// Both values are public (the anon/publishable key is meant to ship in the
/// app). Override them per build with
/// `--dart-define=SUPABASE_URL=...` and `--dart-define=SUPABASE_ANON_KEY=...`.
class SupabaseConfig {
  const SupabaseConfig._();

  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://hobfqgwsycffglgiqzin.supabase.co',
  );

  /// The project's publishable (anon) key: public and browser-safe. Empty
  /// would make sign-in say it is not ready yet.
  static const String anonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'sb_publishable_5zcsGDiC2eHoLqjSarOikQ_xX4BbqZl',
  );

  /// Where Google sign-in, the email confirmation link and the password
  /// reset link come back to on Android and iOS. Must be listed under
  /// Authentication -> URL Configuration -> Redirect URLs in Supabase, and
  /// matches the intent filter (Android) and URL type (iOS).
  static const String mobileRedirect = 'ph.bagsakani.app://login-callback';

  static bool get isConfigured => url.isNotEmpty && anonKey.isNotEmpty;

  /// The address links come back to: the site itself on the web, the app's
  /// own link on a phone.
  static String redirectUrl() => kIsWeb ? '${Uri.base.origin}/' : mobileRedirect;
}
