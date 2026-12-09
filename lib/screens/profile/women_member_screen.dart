import 'package:flutter/material.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';

import '../../repositories/women_repository.dart';
import '../../services/api_service.dart';

/// Profile > SmartPath Women member: link her membership with the one-time
/// code from the SmartPath Women app (Me > Link BagsakAni), see her discount,
/// or unlink. The SmartPath Women app sends members here by this name.
class WomenMemberScreen extends StatefulWidget {
  const WomenMemberScreen({super.key, this.repository});
  final WomenRepository? repository;

  @override
  State<WomenMemberScreen> createState() => _WomenMemberScreenState();
}

class _WomenMemberScreenState extends State<WomenMemberScreen> {
  final _code = TextEditingController();
  Map<String, dynamic>? _status;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  WomenRepository get _repo => widget.repository ?? womenRepository;

  @override
  void initState() {
    super.initState();
    _repo.status(fresh: true).then((s) {
      if (!mounted) return;
      setState(() {
        _status = s;
        _loading = false;
      });
    });
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _link() async {
    if (_code.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await _repo.link(_code.text);
      if (mounted) setState(() => _status = s);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlink() async {
    setState(() => _busy = true);
    try {
      await _repo.unlink();
      if (mounted) setState(() => _status = {'linked': false, 'active': false});
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _pct(Object? v) {
    final d = double.tryParse('$v') ?? 0;
    return d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toString();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final s = _status;
    final linked = s?['linked'] == true;
    final active = s?['active'] == true;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.womenMemberTitle)),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(AppSpace.lg),
                children: [
                  if (linked) ...[
                    Text(
                      active
                          ? l10n.womenMemberBenefit(_pct(s?['discount_percent']), _pct(s?['wowfund_percent']))
                          : l10n.womenMemberInactive,
                      key: const ValueKey('women-status'),
                      style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: AppSpace.lg),
                    OutlinedButton(
                      key: const ValueKey('women-unlink'),
                      onPressed: _busy ? null : _unlink,
                      child: Text(l10n.womenMemberUnlink),
                    ),
                  ] else ...[
                    Text(l10n.womenMemberHow, style: text.titleMedium),
                    const SizedBox(height: AppSpace.lg),
                    Text(l10n.womenMemberCode, style: text.titleSmall),
                    const SizedBox(height: AppSpace.xs),
                    TextField(
                      key: const ValueKey('women-code'),
                      controller: _code,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _link(),
                    ),
                    const SizedBox(height: AppSpace.md),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        key: const ValueKey('women-link'),
                        onPressed: _busy ? null : _link,
                        child: Text(l10n.womenMemberLink),
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: AppSpace.md),
                    Text(_error!, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
                  ],
                ],
              ),
      ),
    );
  }
}
