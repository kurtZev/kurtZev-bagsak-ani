import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/config/feature_flags.dart';

/// Runs around every test file. Each test starts with an empty in-memory
/// secure storage, so the Django tokens never reach the real platform store
/// (Windows DPAPI files, Keychain) and never carry over from another test.
/// Tests seed a session through SharedPreferences, as an older build saved
/// it; ApiService moves it into secure storage on first read.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  // The AI freshness tests exercise the feature; pay_to_account_test checks it off.
  setUp(() => FeatureFlags.aiFreshness = true);
  await testMain();
}
