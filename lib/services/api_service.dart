import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final dynamic data;

  ApiException(this.message, {this.statusCode, this.data});

  @override
  String toString() => message;
}

class UnauthorizedException extends ApiException {
  UnauthorizedException([super.message = 'Session expired. Please log in again.'])
      : super(statusCode: 401);
}

class NetworkException extends ApiException {
  NetworkException([super.message = 'Network error. Please check your connection.']);
}

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  static String get defaultBaseUrl {
    if (kIsWeb) {
      return 'http://127.0.0.1:8000';
    }
    try {
      if (Platform.isAndroid) {
        return 'http://10.0.2.2:8000';
      }
    } catch (_) {}
    return 'http://127.0.0.1:8000';
  }

  static String baseUrl = defaultBaseUrl;

  static const String _keyAccessToken = 'auth_access_token';
  static const String _keyRefreshToken = 'auth_refresh_token';

  static const String _keyUser = 'auth_user_data';

  // ==========================================
  // TOKEN & USER STORAGE
  // ==========================================

  Future<void> saveTokens({required String accessToken, String? refreshToken}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAccessToken, accessToken);
    if (refreshToken != null) {
      await prefs.setString(_keyRefreshToken, refreshToken);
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

  Future<String?> getAccessToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyAccessToken);
  }

  Future<String?> getRefreshToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyRefreshToken);
  }

  Future<void> clearTokens() async {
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

    throw ApiException('Invalid response received from server during login.');
  }

  /// Register new buyer or seller account
  Future<Map<String, dynamic>> register({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
    String? phone,
    String role = 'BUYER',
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
      },
    );

    if (response is Map<String, dynamic>) {
      return response;
    }

    throw ApiException('Invalid response received from server during registration.');
  }

  /// Logout and clear stored session
  Future<void> logout() async {
    await clearTokens();
  }

  // ==========================================
  // HEADERS & URL HELPERS
  // ==========================================

  Future<Map<String, String>> _getHeaders({bool isJson = true}) async {
    final headers = <String, String>{
      'Accept': 'application/json',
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

  Future<bool> _refreshToken() async {
    final refreshToken = await getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      await clearTokens();
      return false;
    }

    try {
      final uri = _buildUri('/api/auth/token/refresh/');
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh': refreshToken}),
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final newAccess = data['access']?.toString();
        if (newAccess != null) {
          await saveTokens(accessToken: newAccess);
          return true;
        }
      }
    } catch (_) {}

    await clearTokens();
    return false;
  }

  // ==========================================
  // HTTP METHODS
  // ==========================================

  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint, queryParams);
      final headers = await _getHeaders();
      final response = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      return _processResponse(response);
    });
  }

  Future<dynamic> post(String endpoint, {dynamic body}) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint);
      final headers = await _getHeaders();
      final response = await http
          .post(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 15));
      return _processResponse(response);
    });
  }

  Future<dynamic> put(String endpoint, {dynamic body}) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint);
      final headers = await _getHeaders();
      final response = await http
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
      final response = await http
          .patch(
            uri,
            headers: headers,
            body: body != null ? jsonEncode(body) : null,
          )
          .timeout(const Duration(seconds: 15));
      return _processResponse(response);
    });
  }

  Future<dynamic> delete(String endpoint) async {
    return _executeWithRetry(() async {
      final uri = _buildUri(endpoint);
      final headers = await _getHeaders();
      final response = await http.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      return _processResponse(response);
    });
  }

  // ==========================================
  // MULTIPART FILE UPLOADS
  // ==========================================

  Future<dynamic> multipartRequest({
    required String method,
    required String endpoint,
    Map<String, String>? fields,
    String? fileField,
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

      if (fields != null) {
        request.fields.addAll(fields);
      }

      if (fileField != null && filePath != null && filePath.isNotEmpty) {
        final file = File(filePath);
        if (await file.exists()) {
          request.files.add(await http.MultipartFile.fromPath(fileField, filePath));
        }
      }

      final streamedResponse = await request.send().timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamedResponse);
      return _processResponse(response);
    });
  }

  // ==========================================
  // RETRY & RESPONSE PROCESSING
  // ==========================================

  Future<T> _executeWithRetry<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on UnauthorizedException {
      final refreshed = await _refreshToken();
      if (refreshed) {
        return await action();
      }
      rethrow;
    } on SocketException {
      throw NetworkException(
          'Unable to reach server. Please ensure the Django backend is running at $baseUrl.');
    } on http.ClientException {
      throw NetworkException(
          'Connection refused. Please ensure the Django backend is running at $baseUrl.');
    } catch (e) {
      if (e is ApiException) rethrow;
      final msg = e.toString();
      if (msg.contains('XMLHttpRequest') ||
          msg.contains('Failed to fetch') ||
          msg.contains('Connection refused') ||
          msg.contains('ERR_CONNECTION_REFUSED')) {
        throw NetworkException(
            'Connection refused. Please ensure the Django backend is running at $baseUrl.');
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
            ? responseData['detail'].toString()
            : 'Authentication credentials were not provided or have expired.',
      );
    }

    String errorMessage = 'An error occurred (Status code: ${response.statusCode})';
    if (responseData is Map) {
      if (responseData['detail'] != null) {
        errorMessage = responseData['detail'].toString();
      } else if (responseData['message'] != null) {
        errorMessage = responseData['message'].toString();
      } else {
        // Collect first validation error message
        final firstKey = responseData.keys.firstOrNull;
        if (firstKey != null) {
          final val = responseData[firstKey];
          if (val is List && val.isNotEmpty) {
            errorMessage = '$firstKey: ${val.first}';
          } else {
            errorMessage = '$firstKey: $val';
          }
        }
      }
    }

    throw ApiException(errorMessage, statusCode: response.statusCode, data: responseData);
  }
}

final ApiService apiService = ApiService();
