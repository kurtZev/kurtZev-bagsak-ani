import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/localization/error_codes.dart';
import 'package:bagsak_ani/services/connectivity_service.dart';

/// The app language code sent as `Accept-Language` on every request.
String get appLanguageCode => localeController.language.code;

class ApiException implements Exception {
  /// The message as the server (or the app) wrote it, usually English.
  final String rawMessage;
  final int? statusCode;
  final dynamic data;

  ApiException(String message, {this.statusCode, this.data}) : rawMessage = message;

  /// What to show the person. In English the server's own wording is kept
  /// (it can be more specific); in Filipino or Hiligaynon a known backend
  /// `error_code` is shown in that language instead.
  String get message {
    if (localeController.language.code == LocaleController.english.code) return rawMessage;
    return localizedErrorCode(errorCode, data) ?? rawMessage;
  }

  /// Machine-readable reason from the backend, e.g. `PRODUCT_LIMIT_REACHED`.
  String? get errorCode {
    final body = data;
    if (body is Map && body['error_code'] != null) {
      return body['error_code'].toString();
    }
    return null;
  }

  @override
  String toString() => message;
}

class UnauthorizedException extends ApiException {
  static const String _default = 'Session expired. Please log in again.';

  UnauthorizedException([super.message = _default]) : super(statusCode: 401);

  @override
  String get message => rawMessage == _default ? l10n.errSessionExpired : super.message;
}

class NetworkException extends ApiException {
  static const String _default = 'Network error. Please check your connection.';

  NetworkException([super.message = _default, this.timedOut = false]);

  /// The server was reached too slowly rather than not at all.
  final bool timedOut;

  @override
  String get message => rawMessage == _default ? l10n.errNetwork : super.message;
}

/// One in-memory file destined for a multipart request. Bytes rather than a
/// path, so the same payload works on Flutter Web and on Android/iOS.
class MultipartFileData {
  final String field;
  final Uint8List bytes;
  final String fileName;

  const MultipartFileData({
    required this.field,
    required this.bytes,
    this.fileName = 'upload.jpg',
  });
}

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  /// The hosted backend on Render, used by every build unless overridden.
  static const String hostedBaseUrl = 'https://bagsakani-backend.onrender.com';

  /// Set at build time. Production and development values live in
  /// dart_defines/prod.json and dart_defines/dev.json:
  ///   flutter build web --release --dart-define-from-file=dart_defines/prod.json
  ///   flutter run --dart-define-from-file=dart_defines/dev.json
  /// A one-off value also works, e.g. a LAN server for a physical device:
  ///   flutter run --dart-define=API_BASE_URL=http://192.168.1.5:8000
  /// (Physical devices can also use `adb reverse tcp:8000 tcp:8000` with
  /// API_BASE_URL=http://127.0.0.1:8000.)
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static String get defaultBaseUrl {
    final url = _envBaseUrl.trim().isNotEmpty ? _envBaseUrl.trim() : hostedBaseUrl;
    _requireHttpsInRelease(url);
    return url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  }

  /// A release build must talk to the API over HTTPS: tokens travel in the
  /// Authorization header, and an HTTPS-served PWA cannot call an http:// API
  /// anyway (mixed content). Loopback stays allowed so a release build can be
  /// tried against a local Django server.
  static void _requireHttpsInRelease(String url) {
    if (!kReleaseMode) return;
    final uri = Uri.tryParse(url);
    final isLoopback = uri != null &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1' || uri.host == '[::1]' || uri.host == '::1');
    if (uri == null || (uri.scheme != 'https' && !isLoopback)) {
      throw StateError(
        'API_BASE_URL must be an https:// URL in release builds (got "$url").',
      );
    }
  }

  static String baseUrl = defaultBaseUrl;

  /// One HTTP client reused for every request, so the TCP + TLS connection
  /// to the backend stays open between calls (HTTP keep-alive). The
  /// top-level `http.get`/`http.post` helpers open and close a fresh
  /// connection each time, which on mobile data costs several round trips
  /// before every request.
  ///
  /// Kept per [Zone] because tests substitute the client with
  /// `http.runWithClient`, which only applies to clients created inside that
  /// zone; the running app uses a single zone and therefore a single client.
  static final Expando<http.Client> _clients = Expando<http.Client>();
  http.Client get _client => _clients[Zone.current] ??= http.Client();

  /// Login/register are often the first request a user makes, so they may hit
  /// a sleeping Render instance that needs close to a minute to wake up.
  static const Duration _authTimeout = Duration(seconds: 60);

  static const String _keyAccessToken = 'auth_access_token';
  static const String _keyRefreshToken = 'auth_refresh_token';

  static const String _keyUser = 'auth_user_data';

  // ==========================================
  // TOKEN & USER STORAGE
  // ==========================================

  // The Django tokens live in secure storage (Android Keystore, iOS
  // Keychain). Builds before this kept them in SharedPreferences; a token
  // found there is moved over on first read, so nobody is signed out by the
  // update. Where secure storage is unavailable (or fails), the token stays
  // in SharedPreferences exactly as before rather than being lost.
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

  Future<bool> _secureWrite(String key, String value) async {
    try {
      await _secureStorage.write(key: key, value: value);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _secureDelete(String key) async {
    try {
      await _secureStorage.delete(key: key);
    } catch (_) {}
  }

  Future<void> _storeToken(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    if (await _secureWrite(key, value)) {
      await prefs.remove(key);
    } else {
      // Never leave an older secure copy that would shadow this one.
      await _secureDelete(key);
      await prefs.setString(key, value);
    }
  }

  Future<String?> _readToken(String key) async {
    try {
      final secure = await _secureStorage.read(key: key);
      if (secure != null && secure.isNotEmpty) return secure;
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(key);
    if (legacy != null && legacy.isNotEmpty && await _secureWrite(key, legacy)) {
      await prefs.remove(key);
    }
    return legacy;
  }

  Future<void> saveTokens({required String accessToken, String? refreshToken}) async {
    await _storeToken(_keyAccessToken, accessToken);
    if (refreshToken != null) {
      await _storeToken(_keyRefreshToken, refreshToken);
    }
  }

  Future<void> saveUser(Map<String, dynamic> user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyUser, jsonEncode(user));
  }

  Future<Map<String, dynamic>?> getUser() async {
    final prefs = await SharedPreferences.getInstance();
    final userStr = prefs.getString(_keyUser);
    if (userStr != null && userStr.isNotEmpty) {
      try {
        return jsonDecode(userStr) as Map<String, dynamic>;
      } catch (_) {}
    }
    return null;
  }

  Future<String?> getAccessToken() => _readToken(_keyAccessToken);

  Future<String?> getRefreshToken() => _readToken(_keyRefreshToken);

  Future<void> clearTokens() async {
    await _secureDelete(_keyAccessToken);
    await _secureDelete(_keyRefreshToken);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyAccessToken);
    await prefs.remove(_keyRefreshToken);
    await prefs.remove(_keyUser);
  }

  Future<bool> isAuthenticated() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }

  // ==========================================
  // AUTHENTICATION METHODS
  // ==========================================

  /// Login with email/gmail and password against backend
  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    final response = await post(
      '/api/auth/login/',
      body: {
        'email': email.trim().toLowerCase(),
        'password': password,
      },
      timeout: _authTimeout,
    );

    if (response is Map<String, dynamic>) {
      final access = response['access']?.toString();
      final refresh = response['refresh']?.toString();
      final user = response['user'] as Map<String, dynamic>?;

      if (access != null) {
        await saveTokens(accessToken: access, refreshToken: refresh);
      }
      if (user != null) {
        await saveUser(user);
      }
      return response;
    }

    throw ApiException(l10n.invalidResponseReceivedFromServerDuring);
  }

  /// Exchanges a Firebase ID token for the usual Django JWT session.
  ///
  /// The backend (`POST /api/auth/firebase/`) expects the token in the body.
  /// [linkPassword] is the account's Django password, sent only for the
  /// one-time link of an existing account whose Firebase email is not
  /// verified yet -- the backend's proof of ownership. It is only placed in
  /// this request body: never stored, logged or kept afterwards. With
  /// [persistSession] the returned Django tokens and user are stored exactly
  /// like [login] does; without it this only links.
  Future<Map<String, dynamic>> loginWithFirebase(
    String idToken, {
    bool persistSession = true,
    bool renewOnUnauthorized = true,
    String? linkPassword,
  }) async {
    final response = await _post(
      '/api/auth/firebase/',
      body: {
        'id_token': idToken,
        if (linkPassword != null && linkPassword.isNotEmpty) 'password': linkPassword,
      },
      timeout: _authTimeout,
      renewOnUnauthorized: renewOnUnauthorized,
    );

    if (response is Map<String, dynamic>) {
      final access = response['access']?.toString();
      final refresh = response['refresh']?.toString();
      final user = response['user'] as Map<String, dynamic>?;

      if (persistSession) {
        if (access != null) {
          await saveTokens(accessToken: access, refreshToken: refresh);
        }
        if (user != null) {
          await saveUser(user);
        }
      }
      return response;
    }

    throw ApiException(l10n.invalidResponseReceivedFromServerDuring);
  }

  /// Sign-up pre-check: completes when [email] can register; throws
  /// [ApiException] with `EMAIL_ALREADY_REGISTERED` (409) when it cannot.
  Future<void> checkEmailAvailable(String email) async {
    await post(
      '/api/auth/check-email/',
      body: {'email': email.trim().toLowerCase()},
      timeout: _authTimeout,
    );
  }

  // ------------------------------------------------------------------
  // Forgot password (emailed 6-digit code)
  // ------------------------------------------------------------------

  /// Step 1: emails a reset code to the account using [email], if there is
  /// one; the answer is the same either way. Returns the backend's
  /// `expires_in` and `resend_cooldown` (seconds). Throws [ApiException]
  /// `RESEND_COOLDOWN` (429, with `retry_after`) when asked again too soon.
  Future<Map<String, dynamic>> requestPasswordResetCode(String email) async {
    try {
      final response = await post(
        '/api/auth/password-reset/request/',
        body: {'email': email.trim().toLowerCase()},
        timeout: _authTimeout,
      );
      return response is Map<String, dynamic> ? response : const {};
    } on ApiException catch (e) {
      // An older backend still answers 404 for an email with no account.
      // Treat it as sent, so the app never tells who is registered.
      if (e.errorCode == 'EMAIL_NOT_FOUND') return const {};
      rethrow;
    }
  }

  /// Step 2: checks [code] on the backend and returns the single-use
  /// `reset_token` step 3 needs.
  Future<String> verifyPasswordResetCode({required String email, required String code}) async {
    final response = await post(
      '/api/auth/password-reset/verify/',
      body: {'email': email.trim().toLowerCase(), 'code': code.trim()},
      timeout: _authTimeout,
    );
    final token = response is Map ? response['reset_token']?.toString() : null;
    if (token == null || token.isEmpty) {
      throw ApiException(l10n.invalidResponseReceivedFromServer);
    }
    return token;
  }

  /// Step 3: sets the new password. Signs out every device; the user then
  /// logs in normally (no session is returned).
  Future<void> confirmPasswordReset({
    required String email,
    required String resetToken,
    required String newPassword,
    required String newPasswordConfirm,
  }) async {
    await post(
      '/api/auth/password-reset/confirm/',
      body: {
        'email': email.trim().toLowerCase(),
        'reset_token': resetToken,
        'new_password': newPassword,
        'new_password_confirm': newPasswordConfirm,
      },
      timeout: _authTimeout,
    );
  }

  /// Register new buyer or seller account. [role] is the account type the
  /// user picked (`BUYER` or `SELLER`); the backend rejects anything else.
  /// [emailVerificationToken] is the backend's email-code proof
  /// (`/api/auth/register/verify-code/`), which this endpoint requires.
  Future<Map<String, dynamic>> register({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
    String? phone,
    required String role,
    required String birthDate,
    required String emailVerificationToken,
  }) async {
    final response = await post(
      '/api/auth/register/',
      body: {
        'name': name.trim(),
        'email': email.trim().toLowerCase(),
        'password': password,
        'password_confirm': passwordConfirm,
        if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
        'role': role,
        'birth_date': birthDate,
        'email_verification_token': emailVerificationToken,
      },
      timeout: _authTimeout,
    );

    if (response is Map<String, dynamic>) {
      return response;
    }

    throw ApiException(l10n.invalidResponseReceivedFromServerDuring2);
  }

  /// Sign-up through Firebase Authentication: same body and validation as
  /// [register], but Django creates the Firebase account and the Django user
  /// linked to it (`POST /api/auth/firebase/register/`). Returns no tokens.
  /// Without [emailVerificationToken] the account starts unverified and the
  /// email is proven by Firebase's verification link.
  Future<Map<String, dynamic>> registerWithFirebase({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
    required String role,
    required String birthDate,
    String? emailVerificationToken,
  }) async {
    final response = await post(
      '/api/auth/firebase/register/',
      body: {
        'name': name.trim(),
        'email': email.trim().toLowerCase(),
        'password': password,
        'password_confirm': passwordConfirm,
        'role': role,
        'birth_date': birthDate,
        'email_verification_token': ?emailVerificationToken,
      },
      timeout: _authTimeout,
    );

    if (response is Map<String, dynamic>) {
      return response;
    }

    throw ApiException(l10n.invalidResponseReceivedFromServerDuring2);
  }

  /// Logout and clear stored session
  Future<void> logout() async {
    await clearTokens();
  }

  /// Whether the signed-in account can be deleted now
  /// (`GET /api/users/me/delete/`): `can_delete`, `active_orders`, `reason`,
  /// `error_code` and `requires` (`firebase` or `password`).
  Future<Map<String, dynamic>> accountDeletionStatus() async {
    final response = await get('/api/users/me/delete/');
    if (response is Map<String, dynamic>) return response;
    throw ApiException(l10n.invalidResponseReceivedFromServer);
  }

  /// Permanently deletes the signed-in account (`POST /api/users/me/delete/`).
  /// [idToken] is a Firebase ID token from a sign-in moments ago; [password]
  /// is used instead for an account not linked to Firebase.
  Future<void> deleteAccount({String? idToken, String? password}) async {
    await post('/api/users/me/delete/', body: {
      'confirm': 'DELETE',
      'id_token': ?idToken,
      'password': ?password,
    });
  }

  // ==========================================
  // HEADERS & URL HELPERS
  // ==========================================

  Future<Map<String, String>> _getHeaders({bool isJson = true}) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      // Settings → Language: the backend writes AI answers, help answers and
      // freshness-scan text in this language (en / fil / hil).
      'Accept-Language': appLanguageCode,
    };
    if (isJson) {
      headers['Content-Type'] = 'application/json; charset=UTF-8';
    }

    final token = await getAccessToken();
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Uri _buildUri(String endpoint, [Map<String, dynamic>? queryParams]) {
    String cleanBase = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    String cleanEndpoint = endpoint.startsWith('/') ? endpoint : '/$endpoint';
    String fullUrl = '$cleanBase$cleanEndpoint';

    if (queryParams != null && queryParams.isNotEmpty) {
      final stringParams = <String, String>{};
      queryParams.forEach((key, value) {
        if (value != null) {
          stringParams[key] = value.toString();
        }
      });
      return Uri.parse(fullUrl).replace(queryParameters: stringParams);
    }
    return Uri.parse(fullUrl);
  }

  // ==========================================
  // TOKEN REFRESH
  // ==========================================

  /// Gets a new access token with the stored refresh token.
  ///
  /// Returns false -- and clears the session -- only when the server rejects
  /// the refresh token. A network failure, timeout or server error throws a
  /// [NetworkException] and keeps the tokens: being offline for a moment
  /// must not log anyone out.
  Future<bool> _refreshToken() async {
    final refreshToken = await getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      await clearTokens();
      return false;
    }

    final http.Response response;
    try {
      final uri = _buildUri('/api/auth/token/refresh/');
      response = await _client
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh': refreshToken}),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      throw NetworkException(l10n.errCannotConnect);
    }

    if (response.statusCode >= 500) {
      throw NetworkException(l10n.errServerSlow, true);
    }

    if (response.statusCode == 200) {
      try {
        final data = jsonDecode(response.body);
        final newAccess = data['access']?.toString();
        if (newAccess != null) {
          await saveTokens(accessToken: newAccess);
          return true;
        }
      } catch (_) {}
    }

    // Only if nothing replaced the session meanwhile (e.g. a login).
    if (await getRefreshToken() == refreshToken) {
      await clearTokens();
    }
    return false;
  }

  /// The stored access token, renewed first when it expires within
  /// [leeway] -- for connections that cannot renew themselves, like the chat
  /// WebSocket. Returns null when there is no session (or it could not be
  /// renewed). When offline, returns the current token unchanged.
  Future<String?> getValidAccessToken({
    Duration leeway = const Duration(seconds: 60),
  }) async {
    final token = await getAccessToken();
    if (token == null || token.isEmpty) return null;
    final expiry = jwtExpiry(token);
    if (expiry != null && expiry.isAfter(DateTime.now().add(leeway))) return token;
    return _renewedAccessToken(fallback: token);
  }

  /// Renews the session even though the token looks valid -- after the
  /// server rejected it. Same result contract as [getValidAccessToken].
  Future<String?> forceRenewAccessToken() async {
    final token = await getAccessToken();
    if (token == null || token.isEmpty) return null;
    return _renewedAccessToken(fallback: token);
  }

  Future<String?> _renewedAccessToken({required String fallback}) async {
    try {
      return await _renewSession() ? await getAccessToken() : null;
    } on NetworkException {
      return fallback;
    }
  }

  /// The `exp` claim of a JWT, or null if it cannot be read. Only used to
  /// decide when to renew; the server still verifies every token.
  @visibleForTesting
  static DateTime? jwtExpiry(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final exp = payload is Map ? payload['exp'] : null;
      return exp is num ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000) : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool>? _renewInFlight;

  /// Django refresh, then the Firebase session when that is refused -- run
  /// once at a time: parallel requests that all hit an expired token wait for
  /// the same renewal instead of racing (one clearing what another saved).
  Future<bool> _renewSession() {
    return _renewInFlight ??= () async {
      try {
        return await _refreshToken() || await _recoverSession();
      } finally {
        _renewInFlight = null;
      }
    }();
  }

  // ==========================================
  // SESSION RECOVERY
  // ==========================================

  /// Set by AuthProvider: re-creates the Django session from the Firebase
  /// session when the Django refresh token is no longer accepted. Returns
  /// true when new Django tokens were stored.
  Future<bool> Function()? sessionRecovery;

  /// Set by AuthProvider: called when a request was refused and neither the
  /// refresh token nor the Firebase session could renew it -- the session
  /// ended elsewhere (e.g. a password reset signed every device out).
  Future<void> Function()? onSessionLost;

  /// Runs [sessionRecovery] (only ever inside [_renewSession], so once at a
  /// time). Its Firebase exchange is sent with `renewOnUnauthorized: false`,
  /// so a failing recovery cannot start another one.
  Future<bool> _recoverSession() async {
    final recovery = sessionRecovery;
    if (recovery == null) return false;
    try {
      return await recovery();
    } on NetworkException {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  // ==========================================
  // HTTP METHODS
  // ==========================================

  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint, queryParams);
      final headers = await _getHeaders();
      final response = await _client.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      return _processResponse(response);
    });
  }

  Future<dynamic> post(
    String endpoint, {
    dynamic body,
    Duration timeout = const Duration(seconds: 15),
  }) =>
      _post(endpoint, body: body, timeout: timeout);

  /// [post], optionally without renewing the session on a 401 (for the
  /// session recovery's own request).
  Future<dynamic> _post(
    String endpoint, {
    dynamic body,
    Duration timeout = const Duration(seconds: 15),
    bool renewOnUnauthorized = true,
  }) async {
    return _executeWithRetry(renew: renewOnUnauthorized, () async {
      final uri = _buildUri(endpoint);
      final headers = await _getHeaders();
      final response = await _client
          .post(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(timeout);
      return _processResponse(response);
    });
  }

  Future<dynamic> put(String endpoint, {dynamic body}) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint);
      final headers = await _getHeaders();
      final response = await _client
          .put(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 15));
      return _processResponse(response);
    });
  }

  Future<dynamic> patch(String endpoint, {dynamic body}) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint);
      final headers = await _getHeaders();
      final response = await _client
          .patch(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 15));
      return _processResponse(response);
    });
  }

  Future<dynamic> delete(String endpoint, {dynamic body}) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint);
      final headers = await _getHeaders();
      final response = await _client
          .delete(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 15));
      return _processResponse(response);
    });
  }

  // ==========================================
  // MULTIPART FILE UPLOADS
  // ==========================================

  /// Sends a multipart/form-data request.
  ///
  /// Prefer [fileBytes] (+ optional [fileName]) — in-memory bytes work on
  /// both Flutter Web (no filesystem access) and Android/iOS. [filePath] is
  /// kept for existing non-product callers that still resolve a `dart:io`
  /// file path on mobile; it is ignored when [fileBytes] is also provided.
  Future<dynamic> multipartRequest({
    required String method,
    required String endpoint,
    Map<String, String>? fields,
    String? fileField,
    Uint8List? fileBytes,
    String? fileName,
    String? filePath,
  }) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint);
      final request = http.MultipartRequest(method, uri);

      final token = await getAccessToken();
      if (token != null && token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      request.headers['Accept'] = 'application/json';
      request.headers['Accept-Language'] = appLanguageCode;

      if (fields != null) {
        request.fields.addAll(fields);
      }

      if (fileField != null && fileBytes != null && fileBytes.isNotEmpty) {
        request.files.add(
          http.MultipartFile.fromBytes(
            fileField,
            fileBytes,
            filename: (fileName != null && fileName.isNotEmpty) ? fileName : 'upload.jpg',
          ),
        );
      } else if (fileField != null && filePath != null && filePath.isNotEmpty && kIsWeb) {
        // Flutter Web has no filesystem: image_picker's path is a blob: URL,
        // which XFile reads back through the browser.
        final bytes = await XFile(filePath).readAsBytes();
        if (bytes.isNotEmpty) {
          request.files.add(
            http.MultipartFile.fromBytes(
              fileField,
              bytes,
              filename: (fileName != null && fileName.isNotEmpty) ? fileName : 'upload.jpg',
            ),
          );
        }
      } else if (fileField != null && filePath != null && filePath.isNotEmpty) {
        final file = File(filePath);
        if (await file.exists()) {
          request.files.add(await http.MultipartFile.fromPath(fileField, filePath));
        }
      }

      final streamedResponse = await _client.send(request).timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamedResponse);
      return _processResponse(response);
    });
  }

  /// Sends a multipart/form-data request carrying any number of files, which
  /// may repeat the same field name (e.g. several `photos` entries).
  ///
  /// Files are always passed as in-memory bytes so the same call works on
  /// Flutter Web and on Android/iOS. [onProgress] reports 0.0-1.0 so callers
  /// can show a real upload state instead of an open-ended spinner.
  Future<dynamic> multipartRequestMulti({
    required String method,
    required String endpoint,
    Map<String, String>? fields,
    List<MultipartFileData> files = const [],
    void Function(double progress)? onProgress,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint);
      final request = http.MultipartRequest(method, uri);

      final token = await getAccessToken();
      if (token != null && token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      request.headers['Accept'] = 'application/json';
      request.headers['Accept-Language'] = appLanguageCode;

      if (fields != null) {
        request.fields.addAll(fields);
      }

      for (final file in files) {
        if (file.bytes.isEmpty) continue;
        request.files.add(
          http.MultipartFile.fromBytes(
            file.field,
            file.bytes,
            filename: file.fileName.isNotEmpty ? file.fileName : 'upload.jpg',
          ),
        );
      }

      onProgress?.call(0.05);
      final streamedResponse = await _client.send(request).timeout(timeout);

      // The request is on the wire; what remains is the server writing the
      // files and replying.
      onProgress?.call(0.9);
      final response = await http.Response.fromStream(streamedResponse);
      onProgress?.call(1.0);
      return _processResponse(response);
    });
  }

  // ==========================================
  // RETRY & RESPONSE PROCESSING
  // ==========================================

  Future<T> _executeWithRetry<T>(Future<T> Function() action, {bool renew = true}) async {
    // Web (PWA) only: the browser reports no network at all, so say so
    // straight away instead of waiting for a request that cannot succeed.
    // Screens with saved data (home feed, viewed listings) fall back to it on
    // this NetworkException exactly as they do for any connection failure.
    // Always online on Android, which keeps its existing behaviour.
    if (connectivityService.isOffline) {
      throw NetworkException(l10n.offlineNeedsInternet);
    }
    try {
      return await action();
    } on UnauthorizedException {
      // The recovery's own Firebase exchange opts out: it would wait on itself.
      if (!renew) rethrow;
      // Django refresh first; the Firebase session only when that is refused.
      // One retry at most, so a request can never loop.
      final refreshed = await _renewSession();
      if (refreshed) {
        return await action();
      }
      await onSessionLost?.call();
      rethrow;
    } on TimeoutException {
      throw NetworkException(l10n.errServerSlow, true);
    } on SocketException {
      throw NetworkException(l10n.errCannotConnect);
    } on http.ClientException {
      throw NetworkException(l10n.errCannotConnect);
    } catch (e) {
      if (e is ApiException) rethrow;
      final msg = e.toString();
      if (msg.contains('XMLHttpRequest') ||
          msg.contains('Failed to fetch') ||
          msg.contains('Connection refused') ||
          msg.contains('ERR_CONNECTION_REFUSED')) {
        throw NetworkException(l10n.errCannotConnect);
      }
      throw ApiException(e.toString());
    }
  }

  dynamic _processResponse(http.Response response) {
    dynamic responseData;
    try {
      if (response.body.isNotEmpty) {
        responseData = jsonDecode(utf8.decode(response.bodyBytes));
      }
    } catch (_) {
      responseData = response.body;
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return responseData;
    }

    if (response.statusCode == 401) {
      throw UnauthorizedException(
        responseData is Map && responseData['detail'] != null
            ? _stringifyErrorField(responseData['detail'])
            : l10n.authenticationCredentialsWereNotProvidedOr,
      );
    }

    // Debug builds only: the real URL and body, so a routing mismatch (e.g. an
    // HTML 404 from a backend that lacks the endpoint) is visible in logs.
    if (kDebugMode) {
      final body = response.body;
      debugPrint('API ${response.request?.method} ${response.request?.url} '
          '-> ${response.statusCode}: '
          '${body.length > 500 ? '${body.substring(0, 500)}…' : body}');
    }

    String errorMessage = _fallbackErrorMessage(response.statusCode);
    if (responseData is Map) {
      if (responseData['detail'] != null) {
        errorMessage = _stringifyErrorField(responseData['detail']);
      } else if (responseData['message'] != null) {
        errorMessage = _stringifyErrorField(responseData['message']);
      } else {
        // Collect first validation error message
        final firstKey = responseData.keys.firstOrNull;
        if (firstKey != null) {
          final val = responseData[firstKey];
          errorMessage = '$firstKey: ${_stringifyErrorField(val)}';
        }
      }
    }

    throw ApiException(errorMessage, statusCode: response.statusCode, data: responseData);
  }

  /// Shown only when the backend gives no message of its own (for example an
  /// HTML error page), so the user never sees a bare status code.
  static String _fallbackErrorMessage(int statusCode) {
    switch (statusCode) {
      case 400:
        return l10n.someOfTheInformationEnteredIs;
      case 403:
        return l10n.youDoNotHavePermissionTo;
      case 404:
        return l10n.thisServiceIsCurrentlyUnavailablePlease;
      case 409:
        return l10n.thisAccountOrEmailIsAlready;
      case 429:
        return l10n.tooManyAttemptsPleaseWaitA;
      default:
        if (statusCode >= 500) {
          return l10n.theServerRanIntoAProblem;
        }
        return l10n.somethingWentWrongErrorPleaseTry(statusCode);
    }
  }

  /// DRF validation errors are frequently a list of strings (or a nested
  /// list/map for field errors); flatten to a single readable string instead
  /// of Dart's default List.toString() (which prints literal brackets).
  String _stringifyErrorField(dynamic value) {
    if (value is List) {
      return value.isEmpty ? '' : _stringifyErrorField(value.first);
    }
    if (value is Map && value.isNotEmpty) {
      return _stringifyErrorField(value.values.first);
    }
    return value.toString();
  }
}

final ApiService apiService = ApiService();
