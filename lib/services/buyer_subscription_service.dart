import 'package:flutter/foundation.dart';

import '../models/buyer_subscription.dart';
import 'api_service.dart';
import 'package:bagsak_ani/localization/l10n.dart';

export '../models/buyer_subscription.dart';

/// Mirrors the buyer subscription held by the Django backend
/// (`/api/subscriptions/buyer/`).
///
/// Separate from [SubscriptionService], which is the *seller* plan: the same
/// account can hold both and neither ever reads or writes the other.
///
/// The server is the only authority. Submitting a request uploads the GCash
/// receipt and leaves the plan PENDING; nothing is activated here and nothing
/// is stored on the device.
class BuyerSubscriptionService extends ChangeNotifier {
  static final BuyerSubscriptionService _instance = BuyerSubscriptionService._internal();
  factory BuyerSubscriptionService() => _instance;
  static BuyerSubscriptionService get instance => _instance;

  BuyerSubscriptionService._internal() : _api = ApiService();

  /// A standalone instance talking to [api], for tests.
  @visibleForTesting
  BuyerSubscriptionService.withApi(ApiService api) : _api = api;

  final ApiService _api;

  BuyerSubscriptionState? _state;
  bool _isLoading = false;
  String? _error;

  /// Null until the backend has answered once.
  BuyerSubscriptionState? get state => _state;
  bool get isLoading => _isLoading;

  /// Why the last refresh failed, when it did.
  String? get error => _error;

  /// The active plan's badge (e.g. "Premium Buyer"), only while active.
  String? get activeBadge => _state?.isActive == true ? _state?.badge : null;

  Future<void> refresh() async {
    if (_isLoading) return;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final response = await _api.get('/api/subscriptions/buyer/');
      if (response is Map<String, dynamic>) {
        _state = BuyerSubscriptionState.fromJson(response);
      } else {
        _error = l10n.couldNotLoadYourSubscriptionPlease;
      }
    } on ApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = l10n.couldNotLoadYourSubscriptionPlease;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Sends the plan request with the receipt photo. Returns the server's
  /// message; throws [ApiException] (with `errorCode`) when refused.
  Future<String> submitRequest({
    required BuyerPlan plan,
    required Uint8List receiptBytes,
    required String receiptFileName,
    String paymentReference = '',
    void Function(double progress)? onProgress,
  }) async {
    final response = await _api.multipartRequestMulti(
      method: 'POST',
      endpoint: '/api/subscriptions/buyer/subscribe/',
      fields: {
        'plan_id': plan.id.toString(),
        if (paymentReference.trim().isNotEmpty) 'payment_reference': paymentReference.trim(),
      },
      files: [
        MultipartFileData(field: 'receipt', bytes: receiptBytes, fileName: receiptFileName),
      ],
      onProgress: onProgress,
    );
    if (response is Map<String, dynamic>) {
      _state = BuyerSubscriptionState.fromJson(response);
      notifyListeners();
      return response['message']?.toString() ?? l10n.requestSentWaitingForAdminApproval;
    }
    await refresh();
    return l10n.requestSentWaitingForAdminApproval;
  }

  /// Withdraws the pending request. Throws [ApiException] when refused.
  Future<void> cancelPendingRequest() async {
    final response = await _api.post('/api/subscriptions/buyer/cancel-request/');
    if (response is Map<String, dynamic>) {
      _state = BuyerSubscriptionState.fromJson(response);
      notifyListeners();
    } else {
      await refresh();
    }
  }

  /// Forgets the signed-in user's state (on logout).
  void reset() {
    _state = null;
    _error = null;
    notifyListeners();
  }
}

final BuyerSubscriptionService buyerSubscriptionService = BuyerSubscriptionService();
