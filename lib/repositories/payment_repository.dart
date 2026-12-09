import 'dart:typed_data';

import '../services/api_service.dart';

/// Pay to account (no PayMongo yet): the buyer or farmer sends money to the
/// account BagsakAni staff manage, then sends the reference and a receipt
/// photo. Nothing the phone sends confirms a payment; staff do.
class PaymentRepository {
  PaymentRepository({ApiService? api}) : _api = api;
  final ApiService? _api;
  ApiService get _a => _api ?? ApiService();

  /// GET /api/payments/methods/ -> {online_available, pay_to:{...}|null, methods:[...]}
  Future<Map<String, dynamic>?> methods() async {
    try {
      final r = await _a.get('/api/payments/methods/');
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } on ApiException {
      return null;
    }
  }

  /// POST /api/payments/`id`/proof/ (reference, receipt) -> {payment, message}
  Future<Map<String, dynamic>> sendProof(int paymentId, String reference, Uint8List receipt) async {
    final r = await _a.multipartRequest(
      method: 'POST',
      endpoint: '/api/payments/$paymentId/proof/',
      fields: {'reference': reference},
      fileField: 'receipt',
      fileBytes: receipt,
      fileName: 'receipt.jpg',
    );
    return Map<String, dynamic>.from(r as Map);
  }

  /// POST /api/payments/seat/ {vehicle} -> {payment}: one month of BagsakAni Delivery.
  Future<Map<String, dynamic>> payDeliverySeat(String vehicle) async {
    final r = await _a.post('/api/payments/seat/', body: {'vehicle': vehicle});
    return Map<String, dynamic>.from((r as Map)['payment'] as Map);
  }

  /// GET /api/payments/remit/ -> {owed, blocked, reason, max_owed, max_days, payment}
  Future<Map<String, dynamic>?> owed() async {
    try {
      final r = await _a.get('/api/payments/remit/');
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } on ApiException {
      return null;
    }
  }

  /// GET /api/market/delivery-seat/ -> {monthly_fee, trial_days, trial_used, active, seats:[...]}
  Future<Map<String, dynamic>?> seat() async {
    try {
      final r = await _a.get('/api/market/delivery-seat/');
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } on ApiException {
      return null;
    }
  }

  /// POST /api/market/delivery-seat/ {vehicle}: starts the free month (once per farmer and mobile number).
  Future<void> startFreeSeat(String vehicle) async {
    await _a.post('/api/market/delivery-seat/', body: {'vehicle': vehicle});
  }

  /// POST /api/payments/remit/ -> {payment}: pay what the farmer owes from cash sales.
  Future<Map<String, dynamic>> payWhatIOwe() async {
    final r = await _a.post('/api/payments/remit/', body: const {});
    return Map<String, dynamic>.from((r as Map)['payment'] as Map);
  }
}

final PaymentRepository paymentRepository = PaymentRepository();
