import '../models/geo_point.dart';
import 'package:flutter/foundation.dart';
import '../utils/media_url.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/notification_item.dart';
import 'api_service.dart';
import 'firebase_auth_service.dart';
import 'meetup_location_service.dart';
import 'notification_service.dart';
import 'buyer_subscription_service.dart';
import 'cart_service.dart';
import 'order_service.dart';
import 'product_service.dart';
import 'subscription_service.dart';

/// * [signedIn] -- the user is logged in.
/// * [verifyEmail] -- the account exists, unverified; Firebase's verification
///   link was requested ([AuthProvider.verificationEmailSent]) and the app
///   stays signed in to Firebase for the verification screen.
/// * [logInToContinue] -- the account exists; the user should log in.
enum RegistrationOutcome { signedIn, verifyEmail, logInToContinue }

/// What the Security settings can show and offer for the signed-in account.
/// Contains no tokens or internal identifiers.
class SecurityStatus {
  const SecurityStatus({
    required this.email,
    required this.emailVerified,
    required this.firebaseSession,
    required this.passwordSignIn,
  });

  final String? email;
  final bool emailVerified;

  /// This device is signed in to Firebase, so Firebase controls (password,
  /// verification email) can be used. False for an older session made
  /// before the account moved to Firebase; logging in again fixes that.
  final bool firebaseSession;

  /// The Firebase account signs in with email and password.
  final bool passwordSignIn;
}

/// The account types a new user can pick on the sign-up screen, as the
/// backend's `role` values. ADMIN is never offered or accepted.
class AccountRole {
  static const String buyer = 'BUYER';
  static const String seller = 'SELLER';
  static const List<String> registrable = [buyer, seller];
}

/// Sign-up's email verification is not finished yet: Firebase has emailed a
/// verification link ([verificationSent]); once it was opened, the
/// verification screen signs in ([AuthProvider.completeEmailVerification]).
/// Only the sign-up flow uses this -- logging in never asks for it.
class EmailVerificationRequired extends ApiException {
  final String email;

  /// Whether Firebase's verification email was just sent (false when sending
  /// failed; the screen then offers to send one).
  final bool verificationSent;

  EmailVerificationRequired(this.email, {this.verificationSent = false})
      : super('Please verify your email address to continue.', statusCode: 403);
}

/// Centralized authentication and mode-switching provider.
/// Tracks unified user account, dual buyer/seller capabilities,
/// persistent session, and active viewing mode ('buyer' or 'seller').
class AuthProvider extends ChangeNotifier {
  AuthProvider({FirebaseAuthService? firebaseAuth})
      : _firebaseAuth = firebaseAuth ?? firebaseAuthService {
    apiService.sessionRecovery = _recoverDjangoSession;
    apiService.onSessionLost = _handleSessionLost;
  }

  /// Called after this device was signed out because its session ended
  /// elsewhere (see [_handleSessionLost]); the app opens the login screen.
  VoidCallback? onSessionEnded;

  bool _endingLostSession = false;

  /// The server refused this device's session and it could not be renewed,
  /// e.g. after a password reset on another device. Signs out here too,
  /// once, instead of leaving every screen failing with "session expired".
  Future<void> _handleSessionLost() async {
    if (!_isLoggedIn || _sessionChanging || _endingLostSession) return;
    _endingLostSession = true;
    try {
      await logout();
      onSessionEnded?.call();
    } finally {
      _endingLostSession = false;
    }
  }

  /// True while login, sign-up or logout is changing the session; the
  /// background session recovery stays out of the way meanwhile.
  bool _sessionChanging = false;

  static const String _keyCurrentMode = 'bagsakani_current_mode';

  final FirebaseAuthService _firebaseAuth;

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

  /// The signed-in account's id, or null when signed out.
  int? get userId {
    final raw = _currentUser?['id'];
    if (raw is int) return raw;
    return int.tryParse(raw?.toString() ?? '');
  }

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

  /// True only when the backend says Firebase Phone Authentication verified
  /// [phone]; the app never decides this itself.
  bool get phoneVerified => _currentUser?['phone_verified'] == true;

  /// Sends the Firebase ID token -- issued after the verified phone number
  /// was linked to this account's Firebase sign-in -- to Django, which
  /// checks it with the Firebase Admin SDK and saves the number it reads
  /// from the token. Returns that number (`+639...`).
  Future<String> confirmFirebasePhone(String idToken) async {
    final response = await apiService.post(
      '/api/auth/firebase/phone/verify/',
      body: {'id_token': idToken},
    );
    final phone = response is Map ? response['phone_number']?.toString() : null;
    if (response is! Map || response['phone_verified'] != true || phone == null || phone.isEmpty) {
      throw ApiException('We could not verify your phone number. Please try again.');
    }
    if (_currentUser != null) {
      _currentUser!['phone'] = phone;
      _currentUser!['phone_verified'] = true;
      await apiService.saveUser(_currentUser!);
      notifyListeners();
    }
    return phone;
  }

  /// The signed-in user's own profile picture, resolved to a loadable URL.
  ///
  /// Empty means "this account has no profile picture" — callers show the
  /// BagsakAni blank avatar and never substitute another image.
  String get profileImageUrl {
    if (_currentUser == null) return '';
    return resolveMediaUrl(_currentUser!['profile_image']?.toString());
  }

  bool get hasProfileImage => profileImageUrl.isNotEmpty;

  /// The seller's shop photo, resolved the same way. Empty when unset.
  String get shopImageUrl {
    if (_sellerProfile == null) return '';
    return resolveMediaUrl(_sellerProfile!['shop_image']?.toString());
  }

  /// The seller's own stored banner, resolved the same way. Empty when unset.
  /// The owner always gets it back, even while buyers cannot see it.
  String get shopBannerUrl {
    if (_sellerProfile == null) return '';
    return resolveMediaUrl(_sellerProfile!['banner_image']?.toString());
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

  /// The seller's own store pin, when they have saved one. Used to show their
  /// farm alongside a buyer's drop-off on the order map.
  GeoPoint? get sellerLocation {
    if (_sellerProfile == null) return null;
    return GeoPoint.tryParse(
      _sellerProfile!['latitude'],
      _sellerProfile!['longitude'],
    );
  }

  /// The store's own contact number. Empty when the seller has not set one —
  /// it never falls back to the account's personal phone, so saving the store
  /// can never copy buyer information into the public store profile.
  String get sellerPhone {
    if (_sellerProfile != null && _sellerProfile!['phone'] != null && _sellerProfile!['phone'].toString().isNotEmpty) {
      return _sellerProfile!['phone'].toString();
    }
    return '';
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

  /// The account type stored on the backend (`BUYER`, `SELLER` or `ADMIN`),
  /// read from the server's user payload, never from local UI state.
  String get accountRole =>
      (_currentUser?['role'] ?? AccountRole.buyer).toString().toUpperCase();

  /// Signed up as a seller (or approved as one). Only picks the starting
  /// experience; seller features still need an approved application.
  bool get registeredAsSeller => accountRole == AccountRole.seller;

  /// Signed up as a seller but has not sent the seller application yet, so
  /// the seller setup should be shown instead of skipped.
  bool get needsSellerOnboarding => registeredAsSeller && !hasSellerApplication;

  /// The mode to open when no mode was saved on this device (a fresh login):
  /// approved sellers who signed up as sellers start in Seller Mode.
  String _defaultModeFor(String? savedMode) {
    if (savedMode == 'seller' || savedMode == 'buyer') {
      return (_isSeller && savedMode == 'seller') ? 'seller' : 'buyer';
    }
    return (_isSeller && registeredAsSeller) ? 'seller' : 'buyer';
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
    await subscriptionService.syncWithBackend();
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

  /// Saves the account's own name and phone (the fields the backend lets a
  /// user change). Throws on failure so the screen never claims a save that
  /// did not happen.
  Future<void> updateAccountProfile({
    required String name,
    required String phone,
  }) async {
    final response = await apiService.patch(
      '/api/users/me/',
      body: {'name': name, 'phone': phone},
    );
    if (response is Map<String, dynamic>) {
      _updateUserData(response);
      await apiService.saveUser(response);
      notifyListeners();
    }
  }

  // ============================================================
  // PROFILE PICTURE
  // ============================================================

  /// Uploads a profile picture the user actually picked or captured.
  ///
  /// Only ever called with real image bytes: no placeholder, blank avatar or
  /// stand-in file is ever sent to the backend. The updated user payload is
  /// written back so every screen picks the new photo up immediately.
  Future<void> updateProfileImage({
    required Uint8List bytes,
    String? filename,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError('updateProfileImage requires real image bytes.');
    }

    final response = await apiService.multipartRequest(
      method: 'PATCH',
      endpoint: '/api/users/me/',
      fileField: 'profile_image',
      fileBytes: bytes,
      fileName: (filename != null && filename.isNotEmpty) ? filename : 'profile.jpg',
    );

    if (response is Map<String, dynamic>) {
      _updateUserData(response);
      await apiService.saveUser(response);
      notifyListeners();
    }
  }

  /// Clears the profile picture, on an explicit "remove photo" action only.
  ///
  /// Sends an explicit null so the backend field becomes empty. A normal
  /// profile edit that simply leaves the photo alone never reaches this.
  Future<void> removeProfileImage() async {
    final response = await apiService.patch(
      '/api/users/me/',
      body: {'profile_image': null},
    );

    if (response is Map<String, dynamic>) {
      _updateUserData(response);
      await apiService.saveUser(response);
      notifyListeners();
    }
  }

  // ============================================================
  // STORE PHOTO (seller side)
  // ============================================================

  /// Uploads the store's photo to the seller profile. Kept apart from
  /// [updateProfileImage] so Seller Mode never replaces the account's personal
  /// (buyer) photo, and Buyer Mode never replaces the store photo.
  Future<void> updateShopImage({
    required Uint8List bytes,
    String? filename,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError('updateShopImage requires real image bytes.');
    }

    final response = await apiService.multipartRequest(
      method: 'PATCH',
      endpoint: '/api/sellers/me/',
      fileField: 'shop_image',
      fileBytes: bytes,
      fileName: (filename != null && filename.isNotEmpty) ? filename : 'store.jpg',
    );
    await _applySellerProfileResponse(response);
  }

  /// Clears the store photo only; the personal account photo is untouched.
  Future<void> removeShopImage() async {
    final response = await apiService.patch(
      '/api/sellers/me/',
      body: {'shop_image': null},
    );
    await _applySellerProfileResponse(response);
  }

  // ============================================================
  // STORE BANNER (seller side, Pro / Premium)
  // ============================================================

  /// Re-reads the seller's own profile (GET /api/sellers/me/) so the banner,
  /// follower figures and plan shown on the shop profile are the server's.
  Future<void> refreshSellerProfile() async {
    final response = await apiService.get('/api/sellers/me/');
    await _applySellerProfileResponse(response);
  }

  /// Uploads a new store banner, replacing any existing one. The backend
  /// validates the file and refuses it without the store customization
  /// feature; either error is rethrown for the caller to show.
  Future<void> updateShopBanner({
    required Uint8List bytes,
    String? filename,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError('updateShopBanner requires real image bytes.');
    }

    final response = await apiService.multipartRequest(
      method: 'PATCH',
      endpoint: '/api/sellers/me/',
      fileField: 'banner_image',
      fileBytes: bytes,
      fileName: (filename != null && filename.isNotEmpty) ? filename : 'banner.jpg',
    );
    await _applySellerProfileResponse(response);
  }

  /// Clears the store banner, on an explicit "remove banner" action only.
  Future<void> removeShopBanner() async {
    final response = await apiService.patch(
      '/api/sellers/me/',
      body: {'banner_image': null},
    );
    await _applySellerProfileResponse(response);
  }

  Future<void> _applySellerProfileResponse(dynamic response) async {
    if (response is! Map<String, dynamic>) return;
    if (_sellerProfile != null) {
      _sellerProfile!.addAll(response);
    } else {
      _sellerProfile = Map<String, dynamic>.from(response);
    }
    if (_currentUser != null) {
      _currentUser!['seller_profile'] = _sellerProfile;
      await apiService.saveUser(_currentUser!);
    }
    notifyListeners();
  }

  // ============================================================
  // SESSION INITIALIZATION & RESTORATION
  // ============================================================

  /// Called at app launch to validate and restore persistent session
  Future<bool> initSession() async {
    _isLoading = true;
    _errorMessage = null;

    try {
      var token = await apiService.getAccessToken();
      // Firebase restores its own session asynchronously; wait for it once.
      final firebaseEmail = await _restoredFirebaseEmail();

      if ((token == null || token.isEmpty) && firebaseEmail != null) {
        // Firebase is signed in but there is no Django session (e.g. the
        // app closed mid-login). Rebuild the Django session from Firebase,
        // or end the Firebase session so the two never disagree.
        try {
          if (await _recoverDjangoSession()) {
            token = await apiService.getAccessToken();
          } else {
            await _signOutFirebase();
          }
        } on NetworkException {
          // Offline: leave Firebase as is; the login screen can finish later.
        } catch (_) {
          await _signOutFirebase();
        }
      }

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
      final savedMode = prefs.getString(_keyCurrentMode);

      // Load user profile from backend to verify valid token
      try {
        final profileResponse = await apiService.get('/api/users/me/');
        if (profileResponse is Map<String, dynamic>) {
          _updateUserData(profileResponse);
          await apiService.saveUser(profileResponse);

          // A Firebase session for a different account than the Django one
          // is stale; the Django session is the one the app uses.
          final djangoEmail = (profileResponse['email'] ?? '').toString().toLowerCase();
          if (firebaseEmail != null && djangoEmail.isNotEmpty && firebaseEmail != djangoEmail) {
            await _signOutFirebase();
          }

          // Restore the saved mode (seller only while still approved).
          _currentMode = _defaultModeFor(savedMode);

          _isLoggedIn = true;
          _isInitialized = true;
          _isLoading = false;
          notifyListeners();

          // The plan is always re-read from the server, never restored locally.
          subscriptionService.syncWithBackend();

          // Register device token and fetch notifications after session restored
          notificationService.registerDeviceToken().catchError((e) {
            debugPrint('Failed to register device token on initSession: $e');
          });
          notificationService.fetchNotifications().catchError((e) {
            debugPrint('Failed to fetch notifications on initSession: $e');
            return <NotificationItem>[];
          });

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
          _currentMode = _defaultModeFor(savedMode);
          _isLoggedIn = true;
          _isInitialized = true;
          _isLoading = false;
          notifyListeners();

          notificationService.registerDeviceToken().catchError((e) {
            debugPrint('Failed to register device token on cached initSession: $e');
          });
          notificationService.fetchNotifications().catchError((e) {
            debugPrint('Failed to fetch notifications on cached initSession: $e');
            return <NotificationItem>[];
          });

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

  /// Email + password -> session -> profile. The right password is all a
  /// login needs: it never waits for, or sends, an email verification.
  Future<void> login({required String email, required String password}) =>
      _startSession(() => _authenticate(email, password));

  /// Runs [authenticate] (which stores the Django session and returns the
  /// login payload), then loads the profile and restores the app state.
  Future<void> _startSession(Future<Map<String, dynamic>> Function() authenticate) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final Map<String, dynamic> response;
      _sessionChanging = true;
      try {
        response = await authenticate();
      } finally {
        _sessionChanging = false;
      }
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
        _currentMode = _defaultModeFor(prefs.getString(_keyCurrentMode));

        _isLoggedIn = true;

        subscriptionService.syncWithBackend();

        // Register device token and fetch initial notifications on login
        notificationService.registerDeviceToken().catchError((e) {
          debugPrint('Failed to register device token on login: $e');
        });
        notificationService.fetchNotifications().catchError((e) {
          debugPrint('Failed to fetch notifications on login: $e');
          return <NotificationItem>[];
        });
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

  /// Firebase codes that end the attempt: Firebase knows the account and has
  /// refused it, so the password is not retried against Django.
  static const Map<String, int> _firebaseBlockingCodes = {
    'user-disabled': 403,
    'too-many-requests': 429,
  };

  /// Returns the Django login payload (`access`, `refresh`, `user`), already
  /// stored by [ApiService] exactly like a password login.
  ///
  /// Normal path: Firebase sign-in -> Firebase ID token ->
  /// `/api/auth/firebase/`, which returns the Django session for the linked
  /// account.
  ///
  /// Accounts that have not moved to Firebase yet fail the Firebase sign-in
  /// (or are not linked yet); their password is then checked by the existing
  /// `/api/auth/login/`. When Django accepts it, the account is brought over:
  /// the same email/password becomes a Firebase account, and the backend
  /// links it with that password as proof of ownership. Next time the
  /// normal path succeeds. Flutter never assigns the Firebase UID itself.
  Future<Map<String, dynamic>> _authenticate(String email, String password) async {
    try {
      await _firebaseAuth.loginWithEmailAndPassword(email: email, password: password);
    } on FirebaseAuthServiceException catch (e) {
      final blockingStatus = _firebaseBlockingCodes[e.code];
      if (blockingStatus != null) {
        throw ApiException(e.message, statusCode: blockingStatus);
      }
      if (e.code == 'network-request-failed') {
        throw NetworkException(e.message);
      }
      // Not in Firebase yet (or Firebase unusable): Django checks the password.
      return _loginWithDjangoAndLink(email, password);
    }

    try {
      final idToken = await _firebaseAuth.getIdToken(forceRefresh: true);
      if (idToken == null) {
        throw ApiException('Could not complete sign-in. Please try again.');
      }
      return await apiService.loginWithFirebase(idToken);
    } on ApiException catch (e) {
      if (e.statusCode == 409) {
        // Linked to a different Firebase account: support has to sort it out.
        await _signOutFirebase();
        rethrow;
      }
      if (e.errorCode == 'EMAIL_NOT_VERIFIED') {
        // The backend only says this for a Firebase account it has not linked
        // yet and could not prove (e.g. an unverified Firebase email). The
        // account still gets in with its Django password, and is linked on
        // the way using this Firebase session.
        try {
          return await _loginWithDjangoAndLink(email, password, signOutOnFailure: false);
        } on ApiException {
          await _signOutFirebase();
          // With no Django account at all (a Firebase account left by an
          // unfinished sign-up) the password login's refusal stands:
          // signing up again takes it over.
          rethrow;
        }
      }
      // Backend without the Firebase endpoint yet, or Firebase verification
      // unavailable on the server.
      return _loginWithDjangoAndLink(email, password);
    } on FirebaseAuthServiceException {
      return _loginWithDjangoAndLink(email, password);
    }
  }

  /// The existing Django password login, then a best-effort link to Firebase.
  Future<Map<String, dynamic>> _loginWithDjangoAndLink(
    String email,
    String password, {
    bool signOutOnFailure = true,
  }) async {
    final Map<String, dynamic> response;
    try {
      response = await apiService.login(email: email, password: password);
    } catch (e) {
      // Nothing was issued; do not leave a half-finished Firebase session.
      if (signOutOnFailure) await _signOutFirebase();
      rethrow;
    }

    // The user is logged in at this point; linking must never undo that.
    try {
      if (!_firebaseAuth.isSignedIn) {
        await _firebaseAuth.registerWithEmailAndPassword(email: email, password: password);
      }
      final idToken = await _firebaseAuth.getIdToken(forceRefresh: true);
      if (idToken != null) {
        // The password Django just accepted proves ownership for this one-time
        // link (a Django access token is not accepted as proof). It is only
        // passed along, never kept. The password login's session stays in use.
        await apiService.loginWithFirebase(
          idToken,
          persistSession: false,
          linkPassword: password,
        );
      }
    } catch (e) {
      // e.g. a Firebase account with this email already exists under another
      // password. Retried on the next login.
      debugPrint('[AuthProvider] Firebase link skipped: ${e.runtimeType}');
    }
    return response;
  }

  /// Sign-up only: for the account just created, signs in to Firebase with
  /// the same email and password and sends Firebase's verification email.
  /// The Firebase session stays open for the verification screen. Never
  /// throws; the result says whether the email went out.
  Future<EmailVerificationRequired> _requestVerificationLink(
    String email,
    String password,
  ) async {
    final normalized = email.trim().toLowerCase();
    try {
      if (!_firebaseAuth.isSignedIn) {
        try {
          await _firebaseAuth.registerWithEmailAndPassword(email: normalized, password: password);
        } on FirebaseAuthServiceException catch (e) {
          if (e.code != 'email-already-in-use') rethrow;
          await _firebaseAuth.loginWithEmailAndPassword(email: normalized, password: password);
        }
      }
      await _firebaseAuth.sendEmailVerification();
      return EmailVerificationRequired(normalized, verificationSent: true);
    } catch (e) {
      debugPrint('[AuthProvider] Verification email not sent: ${e.runtimeType}');
      return EmailVerificationRequired(normalized, verificationSent: false);
    }
  }

  Future<void> _signOutFirebase() async {
    try {
      await _firebaseAuth.logout();
    } catch (e) {
      debugPrint('[AuthProvider] Firebase sign-out failed: ${e.runtimeType}');
    }
  }

  Future<String?> _restoredFirebaseEmail() async {
    try {
      return (await _firebaseAuth.restoredUserEmail())?.toLowerCase();
    } catch (_) {
      return null;
    }
  }

  /// Re-creates the Django session from the Firebase session, for when the
  /// Django refresh token is refused (e.g. expired after 7 days) while the
  /// Firebase session is still valid. Called by [ApiService] at most once at
  /// a time and never from its own requests, so it cannot loop.
  ///
  /// Returns true when fresh Django tokens were stored. Only continues the
  /// account already in use: if Firebase belongs to someone else, it is
  /// signed out instead. Throws [NetworkException] when offline, so the
  /// caller keeps the session rather than logging out.
  Future<bool> _recoverDjangoSession() async {
    if (_sessionChanging) return false;
    final bool signedIn;
    try {
      signedIn = _firebaseAuth.isSignedIn;
    } catch (_) {
      return false; // Firebase not available (e.g. not initialized).
    }
    if (!signedIn) return false;

    final String? idToken;
    try {
      // Forced refresh: an expired Firebase ID token is renewed here.
      idToken = await _firebaseAuth.getIdToken(forceRefresh: true);
    } on FirebaseAuthServiceException catch (e) {
      if (e.code == 'network-request-failed') throw NetworkException(e.message);
      await _signOutFirebase(); // Firebase session revoked, disabled or expired.
      return false;
    }
    if (idToken == null) return false;

    // Opts out of renewal: this call is part of it.
    final response = await apiService.loginWithFirebase(
      idToken,
      persistSession: false,
      renewOnUnauthorized: false,
    );
    final user = response['user'];
    final access = response['access']?.toString();
    final knownId = _currentUser?['id'];
    if (user is! Map<String, dynamic> || access == null || (knownId != null && user['id'] != knownId)) {
      await _signOutFirebase();
      return false;
    }
    await apiService.saveTokens(accessToken: access, refreshToken: response['refresh']?.toString());
    await apiService.saveUser(user);
    return true;
  }

  // ============================================================
  // FIREBASE REGISTRATION & EMAIL VERIFICATION
  // ============================================================

  /// Sign-up pre-check, before anything is created. Throws [ApiException]
  /// (409) `EMAIL_ALREADY_REGISTERED` when the email has an account. Any
  /// other failure is swallowed: [registerAccount] enforces the same rules.
  Future<void> checkEmailAvailable(String email) async {
    try {
      await apiService.checkEmailAvailable(email);
    } on ApiException catch (e) {
      if (e.errorCode == 'EMAIL_ALREADY_REGISTERED') rethrow;
      debugPrint('[AuthProvider] Email check skipped: ${e.statusCode ?? e.runtimeType}');
    }
  }

  bool _verificationEmailSent = false;

  /// After [RegistrationOutcome.verifyEmail]: whether Firebase's verification
  /// email went out (false when sending failed; the screen offers a resend).
  bool get verificationEmailSent => _verificationEmailSent;

  /// Sends Firebase's verification email again to the account waiting on the
  /// verification screen (still signed in to Firebase).
  Future<void> resendVerificationEmail() => _asApiErrors(() async {
        if (!_firebaseAuth.isSignedIn) {
          throw ApiException('Please log in again to get a new verification email.', statusCode: 401);
        }
        await _firebaseAuth.sendEmailVerification();
      });

  /// After the user opened the verification link: refreshes the Firebase
  /// user and, once its email is verified, signs in to Django exactly like a
  /// login (the verified Firebase ID token marks the account verified).
  /// Throws [EmailVerificationRequired] while the link has not been opened.
  Future<void> completeEmailVerification(String email) async {
    final bool signedIn;
    try {
      signedIn = _firebaseAuth.isSignedIn;
    } catch (_) {
      throw ApiException('Please log in to continue.', statusCode: 401);
    }
    if (!signedIn) throw ApiException('Please log in to continue.', statusCode: 401);

    await _asApiErrors(_firebaseAuth.reloadUser);
    if (!_firebaseAuth.isEmailVerified) {
      throw EmailVerificationRequired(email.trim().toLowerCase(), verificationSent: true);
    }
    await _startSession(() async {
      final idToken = await _asApiErrors(() => _firebaseAuth.getIdToken(forceRefresh: true));
      if (idToken == null) {
        throw ApiException('Could not complete sign-in. Please log in.', statusCode: 401);
      }
      return apiService.loginWithFirebase(idToken);
    });
  }

  /// Leaving the verification screen without finishing: closes the pending
  /// Firebase session. The account stays and logs in normally.
  Future<void> cancelEmailVerification() => _signOutFirebase();

  /// Sign-up with Firebase Authentication.
  ///
  /// 1. Django validates the form exactly like the previous sign-up (email,
  ///    duplicate email -> 409 `EMAIL_ALREADY_REGISTERED`, password rules,
  ///    role), then creates the Firebase account plus the Django user linked
  ///    to it. Django keeps no password.
  /// 2. Without [emailVerificationToken] both start unverified: the app signs
  ///    in to Firebase and sends Firebase's verification email, and returns
  ///    [RegistrationOutcome.verifyEmail] for sign-up's verification screen
  ///    ([completeEmailVerification]). Later logins do not wait for it.
  /// 3. With a code proof both are created verified and the Firebase ID
  ///    token is exchanged for the Django session right away.
  ///
  /// [role] is the account type picked on the sign-up screen
  /// ([AccountRole.buyer] or [AccountRole.seller]); it is stored by the
  /// backend and read back from the server's user payload afterwards.
  ///
  /// [birthDate] is `YYYY-MM-DD`; the backend refuses anyone under 18 with
  /// error code `UNDERAGE`.
  ///
  /// [RegistrationOutcome.logInToContinue] means the account exists but the
  /// user should log in (the automatic sign-in failed, or the server could
  /// not use Firebase and the account was created the previous way).
  Future<RegistrationOutcome> registerAccount({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
    required String role,
    required String birthDate,
    String? emailVerificationToken,
  }) async {
    final accountRole = role.trim().toUpperCase();
    if (!AccountRole.registrable.contains(accountRole)) {
      // Checked before any request, so no account is made with a wrong type.
      throw ApiException('Please choose an account type: Buyer or Seller.', statusCode: 400);
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final Map<String, dynamic> created;
    try {
      created = await apiService.registerWithFirebase(
        name: name,
        email: email,
        password: password,
        passwordConfirm: passwordConfirm,
        role: accountRole,
        birthDate: birthDate,
        emailVerificationToken: emailVerificationToken,
      );
      _checkRegisteredRole(created, accountRole);
    } on ApiException catch (e) {
      final firebaseUnusable = e.statusCode == 404 || e.statusCode == 503;
      // The previous sign-up needs a code proof; without one there is no
      // fallback.
      if (!firebaseUnusable || emailVerificationToken == null) {
        _errorMessage = e.toString();
        _isLoading = false;
        notifyListeners();
        rethrow;
      }
      // Backend without Firebase sign-up, or Firebase down on the server.
      try {
        final created = await apiService.register(
          name: name,
          email: email,
          password: password,
          passwordConfirm: passwordConfirm,
          role: accountRole,
          birthDate: birthDate,
          emailVerificationToken: emailVerificationToken,
        );
        _checkRegisteredRole(created, accountRole);
        return RegistrationOutcome.logInToContinue;
      } catch (legacyError) {
        _errorMessage = legacyError.toString();
        rethrow;
      } finally {
        _isLoading = false;
        notifyListeners();
      }
    }

    final user = created['user'];
    if (user is Map && user['is_verified'] == false) {
      // Created unverified: Firebase's verification link proves the inbox.
      // The Firebase session stays open for the verification screen.
      try {
        await _firebaseAuth.loginWithEmailAndPassword(email: email, password: password);
      } catch (e) {
        debugPrint('[AuthProvider] Sign-in after registration failed: ${e.runtimeType}');
        _isLoading = false;
        notifyListeners();
        return RegistrationOutcome.logInToContinue; // logging in works as usual
      }
      _verificationEmailSent = (await _requestVerificationLink(email, password)).verificationSent;
      _isLoading = false;
      notifyListeners();
      return RegistrationOutcome.verifyEmail;
    }

    try {
      await _startSession(() async {
        await _firebaseAuth.loginWithEmailAndPassword(email: email, password: password);
        final idToken = await _firebaseAuth.getIdToken(forceRefresh: true);
        if (idToken == null) {
          throw ApiException('Could not complete sign-in. Please log in.');
        }
        return apiService.loginWithFirebase(idToken);
      });
      return RegistrationOutcome.signedIn;
    } catch (e) {
      // The account was created; logging in normally will work.
      debugPrint('[AuthProvider] Sign-in after registration failed: ${e.runtimeType}');
      await _signOutFirebase();
      return RegistrationOutcome.logInToContinue;
    }
  }

  /// Surfaces a sign-up the server stored with a different account type than
  /// the one picked, instead of carrying on silently in the wrong mode.
  void _checkRegisteredRole(Map<String, dynamic> response, String expected) {
    final user = response['user'];
    final stored = user is Map ? user['role']?.toString().toUpperCase() : null;
    if (stored != null && stored != expected) {
      throw ApiException(
        'Your account was created, but not as the account type you chose. '
        'Please contact support before continuing.',
        statusCode: 409,
      );
    }
  }

  /// Sends Firebase's password reset email. Completes normally whether or not
  /// [email] has an account, so it does not reveal who is registered.
  Future<void> sendPasswordResetEmail(String email) =>
      _asApiErrors(() => _firebaseAuth.sendPasswordResetEmail(email: email));

  Future<T> _asApiErrors<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on FirebaseAuthServiceException catch (e) {
      if (e.code == 'network-request-failed') throw NetworkException(e.message);
      throw ApiException(e.message, statusCode: e.code == 'too-many-requests' ? 429 : null);
    }
  }

  // ============================================================
  // SECURITY SETTINGS
  // ============================================================
  //
  // Firebase owns the password, password reset and email verification; none
  // of it goes through Django, and no password is stored or logged here.

  SecurityStatus get securityStatus {
    bool firebaseSession = false;
    bool passwordSignIn = false;
    bool? firebaseVerified;
    String? firebaseEmail;
    try {
      firebaseSession = _firebaseAuth.isSignedIn;
      if (firebaseSession) {
        passwordSignIn = _firebaseAuth.signInProviders.contains('password');
        firebaseVerified = _firebaseAuth.isEmailVerified;
        firebaseEmail = _firebaseAuth.currentEmail;
      }
    } catch (_) {
      // Firebase unavailable (e.g. not initialized): Django's view only.
      firebaseSession = false;
    }
    return SecurityStatus(
      email: firebaseEmail ?? _currentUser?['email']?.toString(),
      emailVerified: firebaseVerified ?? _currentUser?['is_verified'] == true,
      firebaseSession: firebaseSession,
      passwordSignIn: passwordSignIn,
    );
  }

  /// Reloads the Firebase user so the real `emailVerified` is shown. When
  /// Firebase reports the email verified but the BagsakAni account does not
  /// know yet, the verified ID token is exchanged once so Django records it.
  Future<SecurityStatus> refreshSecurityStatus() async {
    if (securityStatus.firebaseSession) {
      await _asApiErrors(_firebaseAuth.reloadUser);
      if (_firebaseAuth.isEmailVerified && _currentUser?['is_verified'] != true) {
        final idToken = await _asApiErrors(() => _firebaseAuth.getIdToken(forceRefresh: true));
        if (idToken != null) {
          await apiService.loginWithFirebase(idToken, persistSession: false);
          await refreshProfile();
        }
      }
    }
    notifyListeners();
    return securityStatus;
  }

  /// Changes the Firebase password: re-authenticates with [currentPassword],
  /// then sets [newPassword]. Neither is sent to Django, stored or logged.
  Future<void> changePassword({required String currentPassword, required String newPassword}) async {
    if (!securityStatus.passwordSignIn) {
      throw ApiException('Password change is not available for this sign-in. Please log out and log in again.');
    }
    try {
      await _firebaseAuth.reauthenticateWithPassword(currentPassword);
    } on FirebaseAuthServiceException catch (e) {
      throw _securityError(e, wrongPassword: 'The current password is incorrect.');
    }
    try {
      await _firebaseAuth.updatePassword(newPassword);
    } on FirebaseAuthServiceException catch (e) {
      throw _securityError(e);
    }
  }

  /// What deleting the account would need right now; see
  /// [ApiService.accountDeletionStatus].
  Future<Map<String, dynamic>> accountDeletionStatus() => apiService.accountDeletionStatus();

  /// Permanently deletes the account after proving the user knows
  /// [password]: Firebase signs in again (the backend only accepts an ID
  /// token from a sign-in in the last few minutes), or, for an account not
  /// linked to Firebase, the backend checks the password itself. Then the
  /// session on this device is cleared like [logout].
  Future<void> deleteAccount({required String password}) async {
    final status = await apiService.accountDeletionStatus();
    if (status['can_delete'] != true) {
      throw ApiException(
        status['reason']?.toString() ?? 'Your account cannot be deleted right now.',
        statusCode: 409,
        data: status,
      );
    }

    if (status['requires'] == 'password') {
      await apiService.deleteAccount(password: password);
    } else {
      try {
        if (_firebaseAuth.isSignedIn) {
          await _firebaseAuth.reauthenticateWithPassword(password);
        } else {
          final email = _currentUser?['email']?.toString() ?? '';
          await _firebaseAuth.loginWithEmailAndPassword(email: email, password: password);
        }
      } on FirebaseAuthServiceException catch (e) {
        throw _securityError(e, wrongPassword: 'That password is not correct.');
      }
      final idToken = await _firebaseAuth.getIdToken(forceRefresh: true);
      if (idToken == null) {
        throw ApiException('Could not confirm your password. Please try again.');
      }
      await apiService.deleteAccount(idToken: idToken);
    }

    // The server already removed the account, its device tokens and its
    // Firebase sign-in; only this device's session is left to clear.
    await apiService.clearTokens();
    await logout();
  }

  static ApiException _securityError(FirebaseAuthServiceException e, {String? wrongPassword}) {
    switch (e.code) {
      case 'wrong-password':
      case 'invalid-credential':
      case 'INVALID_LOGIN_CREDENTIALS':
      case 'user-mismatch':
        return ApiException(wrongPassword ?? e.message, statusCode: 400);
      case 'weak-password':
        return ApiException('This password is too weak. Please choose a stronger one.', statusCode: 400);
      case 'requires-recent-login':
      case 'user-token-expired':
      case 'no-current-user':
        return ApiException('Your session has expired. Please log out and log in again.', statusCode: 401);
      case 'user-disabled':
        return ApiException('This account has been disabled. Please contact support.', statusCode: 403);
      case 'too-many-requests':
        return ApiException('Too many attempts. Please wait a few minutes and try again.', statusCode: 429);
      case 'network-request-failed':
        return NetworkException('Unable to connect. Please check your internet and try again.');
      default:
        return ApiException(e.message);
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

    // Refresh notifications to reflect the mode switch if applicable
    notificationService.fetchNotifications().catchError((_) => <NotificationItem>[]);

    notifyListeners();
    return true;
  }

  // ============================================================
  // LOGOUT
  // ============================================================

  /// Clears stored tokens, local session data, and resets state.
  ///
  /// Order: 1. FCM device token unregistered while the Django token still
  /// works; 2. Firebase sign-out; 3-4. Django access and refresh tokens (and
  /// the cached user) cleared; 5. local state reset. The caller then returns
  /// to the login screen.
  Future<void> logout() async {
    _isLoading = true;
    _sessionChanging = true;
    notifyListeners();

    // Never keep sending a meet-up location for an account that signed out.
    meetupLiveSharing.stopAll();

    try {
      // Unregister FCM device token before logging out to prevent push leakage
      await notificationService.unregisterDeviceToken().catchError((e) {
        debugPrint('Error unregistering device token on logout: $e');
      });
      // After the FCM unregister above, which still needs the Django token.
      await _signOutFirebase();
      await apiService.logout();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyCurrentMode);
      await prefs.remove('seller_application_submitted');
      await prefs.remove('seller_application_status');
    } catch (e) {
      debugPrint('Error during logout: $e');
    } finally {
      _sessionChanging = false;
      _currentUser = null;
      _isLoggedIn = false;
      _isSeller = false;
      _sellerStatus = 'NONE';
      _sellerProfile = null;
      _currentMode = 'buyer';
      _isLoading = false;
      _errorMessage = null;
      subscriptionService.reset();
      buyerSubscriptionService.reset();
      // Account-specific data held by app-wide singletons: the next account
      // to sign in on this device must start from nothing, not from ours.
      cartService.resetForSignOut();
      notificationService.resetForSignOut();
      orderService.clearOrders();
      productService.resetForSignOut();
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

  /// Seeds the provider from a user payload without hitting the API, so widget
  /// tests can render buyer/seller screens with realistic (and deliberately
  /// long) profile data. Not used by the app itself.
  @visibleForTesting
  void debugSeedUserData(Map<String, dynamic> data, {String mode = 'buyer'}) {
    _updateUserData(data);
    _isLoggedIn = true;
    _currentMode = mode;
    _isInitialized = true;
    notifyListeners();
  }
}

final AuthProvider authProvider = AuthProvider();
