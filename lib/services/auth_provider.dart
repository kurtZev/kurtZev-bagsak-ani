import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';

/// Centralized authentication and mode-switching provider.
/// Tracks unified user account, dual buyer/seller capabilities,
/// persistent session, and active viewing mode ('buyer' or 'seller').
class AuthProvider extends ChangeNotifier {
  static const String _keyCurrentMode = 'bagsakani_current_mode';

  Map<String, dynamic>? _currentUser;
  bool _isLoggedIn = false;
  bool _isSeller = false;
  String _sellerStatus = 'NONE';
  Map<String, dynamic>? _sellerProfile;
  String _currentMode = 'buyer'; // 'buyer' or 'seller'
  bool _isInitialized = false;
  bool _isLoading = false;
  String? _errorMessage;

  // Getters
  Map<String, dynamic>? get currentUser => _currentUser;
  bool get isLoggedIn => _isLoggedIn;
  bool get isSeller => _isSeller;
  String get sellerStatus => _sellerStatus;
  Map<String, dynamic>? get sellerProfile => _sellerProfile;
  String get currentMode => _currentMode;
  bool get isBuyerMode => _currentMode == 'buyer';
  bool get isSellerMode => _currentMode == 'seller';
  bool get isInitialized => _isInitialized;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  String get displayName {
    if (_currentUser != null && _currentUser!['name'] != null) {
      return _currentUser!['name'].toString();
    }
    return 'User';
  }

  String get email {
    if (_currentUser != null && _currentUser!['email'] != null) {
      return _currentUser!['email'].toString();
    }
    return '';
  }

  String get phone {
    if (_currentUser != null && _currentUser!['phone'] != null) {
      return _currentUser!['phone'].toString();
    }
    return '';
  }

  String get shopName {
    if (_sellerProfile != null && _sellerProfile!['shop_name'] != null && _sellerProfile!['shop_name'].toString().isNotEmpty) {
      return _sellerProfile!['shop_name'].toString();
    }
    return '';
  }

  String get ownerName {
    if (_sellerProfile != null && _sellerProfile!['owner_name'] != null && _sellerProfile!['owner_name'].toString().isNotEmpty) {
      return _sellerProfile!['owner_name'].toString();
    }
    return displayName;
  }

  String get sellerTypeDisplay {
    if (_sellerProfile != null && _sellerProfile!['seller_type_display'] != null && _sellerProfile!['seller_type_display'].toString().isNotEmpty) {
      return _sellerProfile!['seller_type_display'].toString();
    }
    if (_sellerProfile != null && _sellerProfile!['seller_type'] == 'BUSINESS') {
      return 'Agri-Business / Cooperative';
    }
    return 'Individual Local Farmer';
  }

  String get produceType {
    if (_sellerProfile != null && _sellerProfile!['produce_type'] != null) {
      return _sellerProfile!['produce_type'].toString();
    }
    return '';
  }

  String get sellerAddress {
    if (_sellerProfile != null && _sellerProfile!['address'] != null && _sellerProfile!['address'].toString().isNotEmpty) {
      return _sellerProfile!['address'].toString();
    }
    return '';
  }

  String get sellerPhone {
    if (_sellerProfile != null && _sellerProfile!['phone'] != null && _sellerProfile!['phone'].toString().isNotEmpty) {
      return _sellerProfile!['phone'].toString();
    }
    return phone;
  }

  String get sellerDescription {
    if (_sellerProfile != null && _sellerProfile!['description'] != null) {
      return _sellerProfile!['description'].toString();
    }
    return '';
  }

  String? get rejectionReason {
    if (_sellerProfile != null && _sellerProfile!['rejection_reason'] != null) {
      return _sellerProfile!['rejection_reason'].toString();
    }
    return null;
  }

  bool get isSellerApproved => _sellerStatus == 'APPROVED';
  bool get isSellerPending => _sellerStatus == 'PENDING';
  bool get isSellerRejected => _sellerStatus == 'REJECTED';
  bool get hasSellerApplication => _sellerStatus != 'NONE' && _sellerStatus.isNotEmpty;

  /// Refreshes user and seller profile from the backend
  Future<void> refreshProfile() async {
    try {
      final profileResponse = await apiService.get('/api/users/me/');
      if (profileResponse is Map<String, dynamic>) {
        _updateUserData(profileResponse);
        await apiService.saveUser(profileResponse);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Error refreshing profile: $e');
    }
  }

  /// Updates seller profile on backend and updates local AuthProvider state
  Future<void> updateSellerProfile(Map<String, dynamic> data) async {
    _isLoading = true;
    notifyListeners();

    try {
      final response = await apiService.patch('/api/sellers/me/', body: data);
      if (response is Map<String, dynamic>) {
        if (_sellerProfile != null) {
          _sellerProfile!.addAll(response);
        } else {
          _sellerProfile = Map<String, dynamic>.from(response);
        }
        if (_currentUser != null) {
          _currentUser!['seller_profile'] = _sellerProfile;
          await apiService.saveUser(_currentUser!);
        }
      }
    } catch (e) {
      debugPrint('Error updating seller profile: $e');
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ============================================================
  // SESSION INITIALIZATION & RESTORATION
  // ============================================================

  /// Called at app launch to validate and restore persistent session
  Future<bool> initSession() async {
    _isLoading = true;
    _errorMessage = null;

    try {
      final token = await apiService.getAccessToken();
      if (token == null || token.isEmpty) {
        _isLoggedIn = false;
        _currentUser = null;
        _isSeller = false;
        _currentMode = 'buyer';
        _isInitialized = true;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // Restore saved mode preference
      final prefs = await SharedPreferences.getInstance();
      final savedMode = prefs.getString(_keyCurrentMode) ?? 'buyer';

      // Load user profile from backend to verify valid token
      try {
        final profileResponse = await apiService.get('/api/users/me/');
        if (profileResponse is Map<String, dynamic>) {
          _updateUserData(profileResponse);
          await apiService.saveUser(profileResponse);

          // If user is a seller and their saved mode was seller, restore seller mode
          if (_isSeller && savedMode == 'seller') {
            _currentMode = 'seller';
          } else {
            _currentMode = 'buyer';
          }

          _isLoggedIn = true;
          _isInitialized = true;
          _isLoading = false;
          notifyListeners();
          return true;
        }
      } catch (e) {
        // If /api/users/me/ failed due to 401, ApiService already attempted refresh.
        // If still unauthenticated, clear session.
        debugPrint('Failed to validate session with server: $e');
        if (e is UnauthorizedException) {
          await logout();
          return false;
        }

        // Offline / fallback restore from cached user data
        final cachedUser = await apiService.getUser();
        if (cachedUser != null) {
          _updateUserData(cachedUser);
          _currentMode = (_isSeller && savedMode == 'seller') ? 'seller' : 'buyer';
          _isLoggedIn = true;
          _isInitialized = true;
          _isLoading = false;
          notifyListeners();
          return true;
        }
      }

      await logout();
      return false;
    } catch (e) {
      debugPrint('Error initializing auth session: $e');
      _isLoggedIn = false;
      _currentUser = null;
      _isInitialized = true;
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  // ============================================================
  // LOGIN
  // ============================================================

  Future<void> login({required String email, required String password}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final response = await apiService.login(email: email, password: password);
      final userData = response['user'] as Map<String, dynamic>?;

      if (userData != null) {
        _updateUserData(userData);

        // Fetch full profile to ensure seller details are populated
        try {
          final fullProfile = await apiService.get('/api/users/me/');
          if (fullProfile is Map<String, dynamic>) {
            _updateUserData(fullProfile);
            await apiService.saveUser(fullProfile);
          }
        } catch (_) {}

        final prefs = await SharedPreferences.getInstance();
        final savedMode = prefs.getString(_keyCurrentMode);
        if (_isSeller && savedMode == 'seller') {
          _currentMode = 'seller';
        } else {
          _currentMode = 'buyer';
        }

        _isLoggedIn = true;
      }
    } catch (e) {
      _errorMessage = e.toString();
      _isLoggedIn = false;
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ============================================================
  // BUYER REGISTRATION
  // ============================================================

  Future<Map<String, dynamic>> registerBuyer({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
    String? phone,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final response = await apiService.register(
        name: name,
        email: email,
        password: password,
        passwordConfirm: passwordConfirm,
        phone: phone,
        role: 'BUYER',
      );
      return response;
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ============================================================
  // SELLER REGISTRATION ON EXISTING ACCOUNT
  // ============================================================

  /// Submits seller registration for the existing authenticated user.
  /// Activates seller capabilities and automatically sets mode to 'seller'.
  Future<void> registerSeller({
    required Map<String, String> fields,
    String? filePath,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final response = await apiService.multipartRequest(
        method: 'POST',
        endpoint: '/api/seller/apply/',
        fields: fields,
        fileField: filePath != null && filePath.isNotEmpty ? 'verification_document' : null,
        filePath: filePath,
      );

      if (response is Map<String, dynamic>) {
        final sellerData = response['seller'] as Map<String, dynamic>?;
        final updatedUserData = response['user'] as Map<String, dynamic>?;

        if (updatedUserData != null) {
          _updateUserData(updatedUserData);
        } else if (_currentUser != null) {
          _currentUser!['has_seller_profile'] = true;
          _currentUser!['seller_status'] = 'PENDING';
          _currentUser!['is_seller'] = false;
        }

        if (sellerData != null) {
          _sellerProfile = sellerData;
          _sellerStatus = sellerData['status']?.toString().toUpperCase() ?? 'PENDING';
        } else {
          _sellerStatus = 'PENDING';
        }

        // Application is PENDING admin verification.
        // User cannot switch to Seller Mode yet and remains in Buyer Mode.
        _isSeller = false;
        _currentMode = 'buyer';

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_keyCurrentMode, 'buyer');
        await prefs.setBool('seller_application_submitted', true);
        await prefs.setString('seller_application_status', _sellerStatus);

        if (_currentUser != null) {
          await apiService.saveUser(_currentUser!);
        }
      }
    } catch (e) {
      _errorMessage = e.toString();
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  // ============================================================
  // ACCOUNT SWITCHING (BUYER <-> SELLER)
  // ============================================================

  /// Switches mode between 'buyer' and 'seller' without logging out.
  /// Persists the selected mode for future app launches.
  Future<bool> switchMode(String targetMode) async {
    final mode = targetMode.toLowerCase().trim();

    if (mode == _currentMode) {
      return true;
    }

    if (mode == 'seller') {
      if (_sellerStatus == 'PENDING') {
        _errorMessage =
            'Your seller application is pending verification by an administrator. Please wait for approval before switching to Seller Mode.';
        debugPrint(_errorMessage);
        notifyListeners();
        return false;
      }

      if (!_isSeller && _sellerStatus != 'APPROVED') {
        _errorMessage =
            'You must have a verified seller account to switch to Seller Mode.';
        debugPrint(_errorMessage);
        notifyListeners();
        return false;
      }
    }

    _currentMode = mode;
    _errorMessage = null;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyCurrentMode, _currentMode);
    } catch (e) {
      debugPrint('Error saving current mode: $e');
    }

    notifyListeners();
    return true;
  }

  // ============================================================
  // LOGOUT
  // ============================================================

  /// Clears stored tokens, local session data, and resets state.
  Future<void> logout() async {
    _isLoading = true;
    notifyListeners();

    try {
      await apiService.logout();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyCurrentMode);
    } catch (e) {
      debugPrint('Error during logout: $e');
    } finally {
      _currentUser = null;
      _isLoggedIn = false;
      _isSeller = false;
      _sellerStatus = 'NONE';
      _sellerProfile = null;
      _currentMode = 'buyer';
      _isLoading = false;
      _errorMessage = null;
      notifyListeners();
    }
  }

  // ============================================================
  // HELPER: UPDATE STATE FROM USER DATA MAP
  // ============================================================

  void _updateUserData(Map<String, dynamic> data) {
    _currentUser = Map<String, dynamic>.from(data);

    // Extract seller capabilities
    final bool isSellerFlag = data['is_seller'] == true;
    final String status = (data['seller_status'] ?? '').toString().toUpperCase();

    _sellerStatus = status.isNotEmpty ? status : (isSellerFlag ? 'APPROVED' : 'NONE');
    // An account is strictly an approved seller only when status is APPROVED
    _isSeller = _sellerStatus == 'APPROVED' || (isSellerFlag && _sellerStatus != 'PENDING' && _sellerStatus != 'REJECTED');

    if (data['seller_profile'] is Map<String, dynamic>) {
      _sellerProfile = data['seller_profile'] as Map<String, dynamic>;
      if (_sellerProfile!['status'] != null) {
        _sellerStatus = _sellerProfile!['status'].toString().toUpperCase();
        _isSeller = _sellerStatus == 'APPROVED';
      }
    }
  }
}

final AuthProvider authProvider = AuthProvider();
