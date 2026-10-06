import 'package:bagsak_ani/services/api_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secure = FlutterSecureStorage();

  test('new tokens go to secure storage, not SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});

    await ApiService().saveTokens(accessToken: 'access-1', refreshToken: 'refresh-1');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('auth_access_token'), isNull);
    expect(prefs.getString('auth_refresh_token'), isNull);
    expect(await secure.read(key: 'auth_access_token'), 'access-1');
    expect(await secure.read(key: 'auth_refresh_token'), 'refresh-1');
    expect(await ApiService().getAccessToken(), 'access-1');
  });

  test('tokens saved by an older build are moved over without signing out', () async {
    SharedPreferences.setMockInitialValues({
      'auth_access_token': 'old-access',
      'auth_refresh_token': 'old-refresh',
    });
    FlutterSecureStorage.setMockInitialValues({});

    expect(await ApiService().getAccessToken(), 'old-access');
    expect(await ApiService().getRefreshToken(), 'old-refresh');
    expect(await ApiService().isAuthenticated(), isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('auth_access_token'), isNull);
    expect(prefs.getString('auth_refresh_token'), isNull);
    expect(await secure.read(key: 'auth_access_token'), 'old-access');
    expect(await secure.read(key: 'auth_refresh_token'), 'old-refresh');
  });

  test('logout clears both stores', () async {
    SharedPreferences.setMockInitialValues({'auth_refresh_token': 'legacy'});
    FlutterSecureStorage.setMockInitialValues({'auth_access_token': 'secure'});

    await ApiService().clearTokens();

    expect(await ApiService().getAccessToken(), isNull);
    expect(await ApiService().getRefreshToken(), isNull);
    expect(await ApiService().isAuthenticated(), isFalse);
  });
}
