import 'package:bagsak_ani/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A backend that lacks an endpoint answers with Django's HTML "Not Found"
/// page; users must get a readable message, never a bare status code, while
/// JSON messages from the backend (validation, 409 duplicates) still win.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<Object?> errorFor(int status, String body, {String? contentType}) async {
    final client = MockClient((_) async => http.Response(body, status,
        headers: {'content-type': contentType ?? 'application/json'}));
    try {
      await http.runWithClient(
          () => apiService.registerWithFirebase(
            name: 'Ana', email: 'new@example.com', password: 'Harvest2026x',
            passwordConfirm: 'Harvest2026x', role: 'BUYER', birthDate: '1990-05-17'),
          () => client);
    } catch (e) {
      return e;
    }
    return null;
  }

  test('HTML 404 gives a service-unavailable message, not a status code', () async {
    final e = await errorFor(404, '<!doctype html><h1>Not Found</h1>', contentType: 'text/html');
    expect(e, isA<ApiException>());
    final ex = e as ApiException;
    expect(ex.statusCode, 404);
    expect(ex.message, contains('currently unavailable'));
    expect(ex.message, isNot(contains('Status code')));
  });

  test('HTML 500 gives a server-error message', () async {
    final e = await errorFor(500, '<h1>Server Error</h1>', contentType: 'text/html') as ApiException;
    expect(e.message, contains('server ran into a problem'));
  });

  test('backend JSON message is still shown for 409 duplicates', () async {
    final e = await errorFor(409,
            '{"detail": "This email is already registered.", "error_code": "EMAIL_ALREADY_REGISTERED"}')
        as ApiException;
    expect(e.message, 'This email is already registered.');
    expect(e.errorCode, 'EMAIL_ALREADY_REGISTERED');
  });
}
