import 'package:flutter/foundation.dart';
import '../models/address.dart';
import 'api_service.dart';

import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class AddressService extends ChangeNotifier {
  final ApiService _api = ApiService();
  final List<Address> _addresses = [];
  Address? _selected;
  bool _isLoading = false;
  String? _error;

  AddressService() {
    fetchAddresses();
  }

  List<Address> get addresses => List.unmodifiable(_addresses);
  Address? get selected => _selected;
  bool get isLoading => _isLoading;
  String? get error => _error;

  /// Fetch addresses from backend API
  Future<void> fetchAddresses() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final isAuth = await _api.isAuthenticated();
      if (!isAuth) {
        _isLoading = false;
        notifyListeners();
        return;
      }

      final response = await _api.get('/api/addresses/');
      if (response != null && response is List) {
        _addresses.clear();
        for (final item in response) {
          if (item is Map<String, dynamic>) {
            _addresses.add(Address.fromJson(item));
          }
        }

        // Maintain or initialize selection
        if (_addresses.isNotEmpty) {
          if (_selected != null) {
            final match =
                _addresses.where((a) => a.id == _selected!.id).firstOrNull;
            _selected = match ??
                _addresses.where((a) => a.isDefault).firstOrNull ??
                _addresses.first;
          } else {
            _selected =
                _addresses.where((a) => a.isDefault).firstOrNull ??
                _addresses.first;
          }
        } else {
          _selected = null;
        }
      }
    } catch (e) {
      _error = friendlyError(e, l10n.checkYourInternetConnectionThenTry);
      debugPrint('AddressService fetchAddresses error: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Create a new address via API
  Future<Address?> add(Address a, {bool makeDefault = false}) async {
    _isLoading = true;
    notifyListeners();

    try {
      final data = a.toJson();
      if (makeDefault) {
        data['is_default'] = true;
      }
      final response = await _api.post('/api/addresses/', body: data);
      if (response != null && response is Map<String, dynamic>) {
        final newAddr = Address.fromJson(response);
        await fetchAddresses();
        if (makeDefault || _selected == null) {
          _selected = newAddr;
          notifyListeners();
        }
        return newAddr;
      }
    } catch (e) {
      debugPrint('AddressService add error: $e');
      // Fallback local addition if offline
      if (makeDefault) {
        for (var e in _addresses) {
          e.isDefault = false;
        }
        a.isDefault = true;
        _selected = a;
      }
      _addresses.add(a);
      _selected ??= a;
      notifyListeners();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
    return a;
  }

  /// Update existing address
  Future<bool> update(Address a) async {
    try {
      final response =
          await _api.patch('/api/addresses/${a.id}/', body: a.toJson());
      if (response != null) {
        await fetchAddresses();
        return true;
      }
    } catch (e) {
      debugPrint('AddressService update error: $e');
    }
    return false;
  }

  /// Delete address
  Future<bool> delete(String id) async {
    try {
      await _api.delete('/api/addresses/$id/');
      await fetchAddresses();
      return true;
    } catch (e) {
      debugPrint('AddressService delete error: $e');
      _addresses.removeWhere((a) => a.id == id);
      if (_selected?.id == id) {
        _selected =
            _addresses.where((a) => a.isDefault).firstOrNull ??
            _addresses.firstOrNull;
      }
      notifyListeners();
    }
    return false;
  }

  /// Set address as default
  Future<bool> setDefault(String id) async {
    try {
      final response =
          await _api.patch('/api/addresses/$id/', body: {'is_default': true});
      if (response != null) {
        await fetchAddresses();
        return true;
      }
    } catch (e) {
      debugPrint('AddressService setDefault error: $e');
    }
    return false;
  }

  /// Select active delivery address
  void select(Address a) {
    _selected = a;
    notifyListeners();
  }
}

final addressService = AddressService();
