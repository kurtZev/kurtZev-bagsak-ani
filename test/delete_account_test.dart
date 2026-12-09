import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/screens/auth/login_screen.dart';
import 'package:bagsak_ani/screens/profile/delete_account_screen.dart';
import 'package:bagsak_ani/screens/profile/settings_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/auth_provider.dart';
import 'package:bagsak_ani/services/cart_service.dart';
import 'package:bagsak_ani/services/supabase_auth_service.dart';
import 'package:bagsak_ani/services/notification_service.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/theme/theme_controller.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

import 'responsive_overflow_test.dart' show pumpAtWidth;

// ---------------------------------------------------------------------------
// AuthProvider.deleteAccount against a Supabase stand-in and a fake backend
// ---------------------------------------------------------------------------

class _FakeSupabase extends SupabaseAuthService {
  _FakeSupabase() : super();

  bool signedIn = true;
  bool googleOnly = false;
  final String password = 'Harvest2026x';
  final List<String> reauths = [];

  AuthServiceException _e(String code) =>
      AuthServiceException(SupabaseAuthService.messageForCode(code), code: code);

  @override
  bool get isSignedIn => signedIn;
  @override
  List<String> get signInProviders => googleOnly ? const ['google'] : const ['email'];

  @override
  Future<void> reauthenticateWithPassword(String currentPassword) async {
    reauths.add(currentPassword);
    if (currentPassword != password) throw _e('invalid-credential');
  }

  @override
  Future<String?> getAccessToken({bool forceRefresh = false}) async => signedIn ? 'fresh-token' : null;

  @override
  Future<void> logout() async => signedIn = false;
}

Map<String, dynamic> _user() => {
      'id': 7,
      'name': 'Juan',
      'email': 'juan@example.com',
      'role': 'BUYER',
      'is_verified': true,
      'is_seller': false,
      'has_seller_profile': false,
      'seller_status': 'NONE',
    };

// ---------------------------------------------------------------------------
// Delete account screen against a stand-in AuthProvider
// ---------------------------------------------------------------------------

class _FakeDeleteAuth extends AuthProvider {
  _FakeDeleteAuth({this.status = const {'can_delete': true, 'active_orders': 0, 'requires': 'supabase'}});

  Map<String, dynamic> status;
  Object? deleteError;
  final List<String> deletions = [];

  @override
  Future<Map<String, dynamic>> accountDeletionStatus() async => status;

  @override
  Future<void> deleteAccount({required String password}) async {
    if (deleteError != null) throw deleteError!;
    deletions.add(password);
  }
}

Widget _app(AuthProvider auth, {Widget home = const DeleteAccountScreen()}) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>.value(value: auth),
        ChangeNotifierProvider<CartService>.value(value: cartService),
        ChangeNotifierProvider<NotificationService>.value(value: notificationService),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        builder: (context, child) => AppToastHost(child: child ?? const SizedBox.shrink()),
        home: home,
      ),
    );

Future<void> _fillAndDelete(WidgetTester tester, {bool tick = true}) async {
  await tester.scrollUntilVisible(find.byKey(const ValueKey('delete-account-submit')), 200);
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('delete-account-password')), 'Harvest2026x');
  if (tick) {
    await tester.ensureVisible(find.byKey(const ValueKey('delete-account-understood')));
    await tester.tap(find.byKey(const ValueKey('delete-account-understood')));
    await tester.pump();
  }
  await tester.ensureVisible(find.byKey(const ValueKey('delete-account-submit')));
  await tester.tap(find.byKey(const ValueKey('delete-account-submit')));
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('AuthProvider.deleteAccount', () {
    late _FakeSupabase supabase;
    late AuthProvider auth;
    late List<http.Request> requests;
    late Map<String, dynamic> status;

    Future<T> backend<T>(Future<T> Function() body) => http.runWithClient(
          body,
          () => MockClient((request) async {
            requests.add(request);
            final body = request.method == 'GET' ? status : {'deleted': true};
            return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
          }),
        );

    List<Map<String, dynamic>> posts() => [
          for (final r in requests)
            if (r.method == 'POST') jsonDecode(r.body) as Map<String, dynamic>,
        ];

    setUp(() {
      supabase = _FakeSupabase();
      auth = AuthProvider(authService: supabase)..debugSeedUserData(_user());
      requests = [];
      status = {'can_delete': true, 'active_orders': 0, 'requires': 'supabase'};
    });

    test('signs in to Supabase again, sends the fresh token, then signs out', () async {
      await backend(() => auth.deleteAccount(password: 'Harvest2026x'));

      expect(supabase.reauths, ['Harvest2026x']);
      expect(posts(), [
        {'confirm': 'DELETE', 'access_token': 'fresh-token'},
      ]);
      expect(requests.last.url.path, '/api/users/me/delete/');
      expect(auth.isLoggedIn, isFalse);
      expect(supabase.signedIn, isFalse);
    });

    test('a wrong password deletes nothing', () async {
      await expectLater(
        backend(() => auth.deleteAccount(password: 'wrong')),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', 'That password is not correct.')),
      );
      expect(posts(), isEmpty);
      expect(auth.isLoggedIn, isTrue);
    });

    test('a Google-only account sends its current sign-in, no password check', () async {
      supabase.googleOnly = true;
      await backend(() => auth.deleteAccount(password: ''));
      expect(supabase.reauths, isEmpty);
      expect(posts(), [
        {'confirm': 'DELETE', 'access_token': 'fresh-token'},
      ]);
    });

    test('an account only in Django sends its password to the server', () async {
      status = {'can_delete': true, 'active_orders': 0, 'requires': 'password'};
      await backend(() => auth.deleteAccount(password: 'Harvest2026x'));
      expect(supabase.reauths, isEmpty);
      expect(posts(), [
        {'confirm': 'DELETE', 'password': 'Harvest2026x'},
      ]);
    });

    test('refused up front while orders are in progress', () async {
      status = {
        'can_delete': false,
        'active_orders': 2,
        'reason': 'You have 2 order(s) in progress.',
        'error_code': 'ACTIVE_ORDERS',
        'requires': 'supabase',
      };
      await expectLater(backend(() => auth.deleteAccount(password: 'Harvest2026x')), throwsA(isA<ApiException>()));
      expect(supabase.reauths, isEmpty);
      expect(posts(), isEmpty);
    });
  });

  group('Delete account screen', () {
    tearDown(() => themeController.setDark(false));

    testWidgets('explains what is deleted and kept, then deletes after both confirmations', (tester) async {
      final auth = _FakeDeleteAuth();
      await pumpAtWidth(tester, _app(auth), width: 360, height: 800);
      await tester.pumpAndSettle();

      expect(find.textContaining('permanent'), findsWidgets);
      expect(find.text('What will be deleted'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('What we keep'), 200);
      expect(find.text('What we keep'), findsOneWidget);

      // Not ticked: nothing happens.
      await _fillAndDelete(tester, tick: false);
      expect(find.text('Please tick the box to confirm you understand.'), findsOneWidget);
      expect(auth.deletions, isEmpty);

      await _tapKey(tester, 'delete-account-understood');
      await _tapKey(tester, 'delete-account-submit');
      // Final dialog: Keep account cancels.
      await tester.tap(find.text('Keep account'));
      await tester.pumpAndSettle();
      expect(auth.deletions, isEmpty);

      await _tapKey(tester, 'delete-account-submit');
      await tester.tap(find.byKey(const ValueKey('delete-account-confirm')));
      await tester.pumpAndSettle();

      expect(auth.deletions, ['Harvest2026x']);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('Your account has been deleted.'), findsOneWidget);
    });

    testWidgets('orders in progress: shows the reason and no delete button', (tester) async {
      final auth = _FakeDeleteAuth(status: {
        'can_delete': false,
        'active_orders': 1,
        'reason': 'You have 1 order(s) in progress. Complete or cancel them before deleting your account.',
        'error_code': 'ACTIVE_ORDERS',
      });
      await pumpAtWidth(tester, _app(auth), width: 360, height: 800);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const ValueKey('delete-account-blocked')), 200);
      expect(find.textContaining('1 order(s) in progress'), findsOneWidget);
      expect(find.byKey(const ValueKey('delete-account-submit')), findsNothing);
    });

    testWidgets('a refused deletion shows the server message and stays', (tester) async {
      final auth = _FakeDeleteAuth()..deleteError = ApiException('That password is not correct.', statusCode: 400);
      await pumpAtWidth(tester, _app(auth), width: 360, height: 800);
      await tester.pumpAndSettle();
      await _fillAndDelete(tester);
      await tester.tap(find.byKey(const ValueKey('delete-account-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('That password is not correct.'), findsOneWidget);
      expect(find.byType(DeleteAccountScreen), findsOneWidget);
    });

    testWidgets('fits a small phone with large text in dark mode', (tester) async {
      await themeController.setDark(true);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpAtWidth(tester, _app(_FakeDeleteAuth()), width: 320, height: 568);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const ValueKey('delete-account-submit')), 300);
      expect(tester.takeException(), isNull);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, AppPalette.dark.primaryBackground);
    });
  });

  group('Settings entry', () {
    testWidgets('Delete account is under Account & data when signed in', (tester) async {
      final auth = _FakeDeleteAuth()..debugSeedUserData(_user());
      await pumpAtWidth(tester, _app(auth, home: const SettingsScreen()), width: 360, height: 900);
      await tester.ensureVisible(find.text('Delete account'));
      expect(find.text('Account & data'), findsOneWidget);
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(find.byType(DeleteAccountScreen), findsOneWidget);
    });

    testWidgets('hidden when signed out', (tester) async {
      await pumpAtWidth(tester, _app(_FakeDeleteAuth(), home: const SettingsScreen()), width: 360, height: 900);
      expect(find.text('Delete account'), findsNothing);
    });
  });
}
