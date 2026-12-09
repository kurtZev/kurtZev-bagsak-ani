import 'package:flutter/material.dart';

import '../../localization/l10n.dart';
import '../../services/api_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_tokens.dart';
import '../../utils/error_text.dart';
import '../../utils/peso.dart';

/// "Store started by the MAO": the farmer types the code the agriculture
/// office gave them, checks the store and products, and confirms it on their
/// own account. Nothing is shown to buyers before that.
class AssistedStoreScreen extends StatefulWidget {
  const AssistedStoreScreen({super.key, this.api});

  final ApiService? api;

  @override
  State<AssistedStoreScreen> createState() => _AssistedStoreScreenState();
}

class _AssistedStoreScreenState extends State<AssistedStoreScreen> {
  final _code = TextEditingController();
  Map<String, dynamic>? _store;
  String? _error;
  bool _busy = false;
  bool _done = false;

  ApiService get _api => widget.api ?? apiService;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<dynamic> Function(String code) call, {bool confirm = false}) async {
    final code = _code.text.trim().toUpperCase();
    if (code.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await call(code);
      if (!mounted) return;
      setState(() {
        _store = data is Map ? Map<String, dynamic>.from(data) : null;
        _done = confirm;
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e, l10n.assistedStoreNotFound));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final products = (store?['products'] as List?) ?? const [];
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: AppBar(title: Text(l10n.assistedStoreTitle)),
      body: ListView(padding: const EdgeInsets.all(AppSpace.lg), children: [
        Text(l10n.assistedStoreHint, style: context.text.bodyMedium),
        const SizedBox(height: AppSpace.md),
        TextField(
          key: const ValueKey('assisted-code'),
          controller: _code,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: l10n.assistedStoreCode),
          onSubmitted: (_) => _run((c) => _api.get('/api/producers/assisted/$c/')),
        ),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _busy ? null : () => _run((c) => _api.get('/api/producers/assisted/$c/')),
            child: Text(l10n.assistedStoreOpen),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpace.md),
          Text(_error!, style: TextStyle(color: AppColors.error, fontSize: AppTextSize.body)),
        ],
        if (store != null) ...[
          const SizedBox(height: AppSpace.lg),
          Text(store['shop_name']?.toString() ?? '', style: context.text.titleMedium),
          Text('${store['farmer_name'] ?? ''} · ${store['town'] ?? ''}', style: context.text.bodySmall),
          const SizedBox(height: AppSpace.sm),
          for (final p in products)
            if (p is Map)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                child: Text(
                  '${p['name']}: ${formatPesoPerUnit(double.tryParse('${p['price']}') ?? 0, '${p['unit']}')}',
                  style: context.text.bodyMedium,
                ),
              ),
          const SizedBox(height: AppSpace.md),
          if (_done || store['status'] == 'CONFIRMED')
            Text(l10n.assistedStoreConfirmed,
                key: const ValueKey('assisted-done'),
                style: TextStyle(color: AppColors.primaryGreen, fontWeight: FontWeight.w700))
          else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                key: const ValueKey('assisted-confirm'),
                onPressed: _busy
                    ? null
                    : () => _run((c) => _api.post('/api/producers/assisted/$c/confirm/'), confirm: true),
                child: Text(l10n.assistedStoreConfirm),
              ),
            ),
        ],
      ]),
    );
  }
}
