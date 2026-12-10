import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;

import '../../guides/tour_target.dart';
import '../../localization/l10n.dart';
import '../../repositories/managed_repository.dart';
import '../../services/api_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_tokens.dart';
import '../../utils/image_picking.dart';
import '../../utils/peso.dart';
import '../payments/pay_to_account_screen.dart';

String managedPlanName(String? code) => code == 'run' ? l10n.mgPlanRun : l10n.mgPlanPost;

/// Managed by SmartPath, the farmer's side: choose a plan and agree, pay the
/// month, pause or stop, send photos to the manager, answer what waits for his
/// OK, and see every change and every visit by name. He stays in control.
class ManagedScreen extends StatefulWidget {
  const ManagedScreen({super.key, this.repository, this.pickImage});

  final ManagedRepository? repository;

  /// Swapped in tests (the real one opens the gallery).
  final Future<PickedImage?> Function()? pickImage;

  @override
  State<ManagedScreen> createState() => _ManagedScreenState();
}

class _ManagedScreenState extends State<ManagedScreen> {
  ManagedRepository get _repo => widget.repository ?? managedRepository;

  Map<String, dynamic>? _status;
  List<Map<String, dynamic>> _approvals = const [];
  List<Map<String, dynamic>> _activity = const [];
  List<Map<String, dynamic>> _access = const [];
  bool _loading = true;
  bool _busy = false;
  String _plan = 'post';
  bool _consent = false;
  final _note = TextEditingController();
  final List<PickedImage> _photos = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get _store => _status?['store'] as Map<String, dynamic>?;

  Future<void> _load() async {
    final s = await _repo.status();
    var approvals = const <Map<String, dynamic>>[];
    var activity = const <Map<String, dynamic>>[];
    var access = const <Map<String, dynamic>>[];
    if (s != null && s['store'] != null) {
      // Each on its own: one failed list must not hide the others.
      approvals = await _repo.approvals().catchError((Object _) => const <Map<String, dynamic>>[]);
      activity = await _repo.activity().catchError((Object _) => const <Map<String, dynamic>>[]);
      access = await _repo.access().catchError((Object _) => const <Map<String, dynamic>>[]);
    }
    if (!mounted) return;
    managedServiceOn.value = s?['enabled'] == true;
    setState(() {
      _status = s;
      _approvals = approvals;
      _activity = activity;
      _access = access;
      _loading = false;
      final plan = (s?['store'] as Map?)?['plan'];
      if (plan is String) _plan = plan;
    });
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
      await _load();
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pay() => _run(() async {
    final payment = await _repo.pay();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PayToAccountScreen(payment: payment)));
  });

  Future<void> _addPhoto() async {
    final pick = widget.pickImage ?? () => AppImagePicker.pick(source: ImageSource.gallery, onError: _say);
    final img = await pick();
    if (img != null && mounted) setState(() => _photos.add(img));
  }

  Future<void> _send() => _run(() async {
    await _repo.send(_note.text.trim(), List.of(_photos));
    _note.clear();
    _photos.clear();
    _say(l10n.mgSent);
  });

  Future<void> _decide(int id, bool ok) => _run(() async {
    final a = await _repo.decide(id, ok);
    _say(_answer(a));
  });

  String _answer(Map<String, dynamic> a) => switch ('${a['status']}') {
    'approved' => l10n.mgApproved,
    'declined' => l10n.mgDeclined,
    'expired' => l10n.mgExpired,
    'failed' => l10n.mgFailed('${a['result'] ?? ''}'),
    _ => '',
  };

  String _when(String? iso) {
    final t = DateTime.tryParse(iso ?? '')?.toLocal();
    if (t == null) return '';
    final m = MaterialLocalizations.of(context);
    return '${m.formatShortMonthDay(t)} ${m.formatTimeOfDay(TimeOfDay.fromDateTime(t))}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.primaryGreen,
        elevation: 0,
        title: Text(l10n.mgTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, 96),
                    children: _body(),
                  ),
                ),
              ),
            ),
    );
  }

  List<Widget> _body() {
    final s = _status;
    if (s == null || s['enabled'] != true) {
      return [Text(l10n.mgNotOffered, key: const ValueKey('managed-off'), style: context.text.bodyLarge)];
    }
    final store = _store;
    return [
      _section(l10n.mgHowTitle, [
        for (final line in [l10n.mgHow1, l10n.mgHow2, l10n.mgHow3, l10n.mgHow4, l10n.mgHow5])
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.check_circle_outline, size: 20, color: AppColors.primaryGreen),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: Text(line, style: context.text.bodyMedium)),
              ],
            ),
          ),
      ]),
      if (store == null) _choose() else ..._mine(store),
    ];
  }

  // A Material (not a coloured box) so the plan and consent rows show their tap ripple.
  Widget _section(String title, List<Widget> children, {Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: AppSpace.md),
    child: Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.lg),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: AppSpace.sm),
              ...children,
            ],
          ),
        ),
      ),
    ),
  );

  Widget _choose() {
    final plans = [for (final p in (_status?['plans'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
    return TourTarget(
      id: 'managed-plans',
      child: _section(l10n.mgSeePlans, [
        RadioGroup<String>(
          groupValue: _plan,
          onChanged: (v) {
            if (!_busy && v != null) setState(() => _plan = v);
          },
          child: Column(
            children: [
              for (final p in plans)
                RadioListTile<String>(
                  key: ValueKey('managed-plan-${p['code']}'),
                  contentPadding: EdgeInsets.zero,
                  value: '${p['code']}',
                  title: Text(
                    '${managedPlanName('${p['code']}')} - ${l10n.mgPerMonth(formatPeso(double.tryParse('${p['fee']}') ?? 0))}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    p['code'] == 'run' ? l10n.mgPlanRunWhat : l10n.mgPlanPostWhat('${p['monthly_changes'] ?? 30}'),
                  ),
                ),
            ],
          ),
        ),
        CheckboxListTile(
          key: const ValueKey('managed-consent'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _consent,
          onChanged: _busy ? null : (v) => setState(() => _consent = v ?? false),
          title: Text(l10n.mgConsent),
        ),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          width: double.infinity,
          child: TourTarget(
            id: 'managed-start',
            child: ElevatedButton(
              key: const ValueKey('managed-start'),
              onPressed: _busy || !_consent ? null : () => _run(() => _repo.start(_plan)),
              child: Text(l10n.mgStart),
            ),
          ),
        ),
      ]),
    );
  }

  List<Widget> _mine(Map<String, dynamic> store) {
    final charge = _status?['charge'] as Map<String, dynamic>?;
    final owed = charge != null && charge['status'] == 'owed';
    final paused = store['consent_on'] != true;
    final pending = _approvals.where((a) => a['status'] == 'pending').toList();
    return [
      _section(l10n.mgOnPlan(managedPlanName('${store['plan']}')), [
        if ('${store['manager'] ?? ''}'.isNotEmpty) Text(l10n.mgManagerIs('${store['manager']}')),
        if (paused)
          Text(
            l10n.mgPausedLine,
            style: TextStyle(color: AppColors.error, fontWeight: FontWeight.w600),
          ),
        if (owed) ...[
          Text(l10n.mgUnpaidLine(formatPeso(double.tryParse('${charge['amount']}') ?? 0))),
          const SizedBox(height: AppSpace.sm),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              key: const ValueKey('managed-pay'),
              onPressed: _busy ? null : _pay,
              child: Text(l10n.mgPay(formatPeso(double.tryParse('${charge['amount']}') ?? 0))),
            ),
          ),
        ] else if (charge != null)
          Text(l10n.mgPaidMonth),
        if (store['stop_at_month_end'] == true) Text(l10n.mgStopping),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            key: ValueKey(paused ? 'managed-resume' : 'managed-pause'),
            onPressed: _busy ? null : () => _run(paused ? _repo.resume : _repo.pause),
            child: Text(paused ? l10n.mgResume : l10n.mgPause),
          ),
        ),
        if (store['stop_at_month_end'] != true)
          SizedBox(
            width: double.infinity,
            child: TextButton(
              key: const ValueKey('managed-stop'),
              onPressed: _busy ? null : () => _run(_repo.stop),
              child: Text(l10n.mgStop),
            ),
          ),
      ]),
      TourTarget(
        id: 'managed-send',
        child: _section(l10n.mgSendTitle, [
          Text(l10n.mgSendHelp, style: context.text.bodyMedium),
          const SizedBox(height: AppSpace.sm),
          TextField(
            key: const ValueKey('managed-note'),
            controller: _note,
            minLines: 2,
            maxLines: 4,
            maxLength: 500,
            decoration: InputDecoration(labelText: l10n.mgSendNote, border: const OutlineInputBorder()),
          ),
          if (_photos.isNotEmpty)
            Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.sm,
              children: [
                for (final p in _photos)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: Image.memory(p.bytes, width: 64, height: 64, fit: BoxFit.cover, cacheWidth: 128),
                  ),
              ],
            ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.sm,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('managed-add-photo'),
                onPressed: _busy || _photos.length >= 6 ? null : _addPhoto,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(l10n.mgAddPhoto),
              ),
              ElevatedButton(
                key: const ValueKey('managed-send'),
                onPressed: _busy || paused ? null : _send,
                child: Text(l10n.mgSend),
              ),
            ],
          ),
        ]),
      ),
      TourTarget(
        id: 'managed-waiting',
        child: _section(l10n.mgWaitingTitle, [
          if (pending.isEmpty) Text(l10n.mgNothingYet),
          for (final a in pending)
            Container(
              key: ValueKey('managed-approval-${a['id']}'),
              margin: const EdgeInsets.only(bottom: AppSpace.sm),
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: BoxDecoration(
                color: AppColors.warningSoft,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${a['summary']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${a['by']} - ${_when('${a['created_at']}')}', style: context.text.bodySmall),
                  const SizedBox(height: AppSpace.sm),
                  Wrap(
                    spacing: AppSpace.sm,
                    runSpacing: AppSpace.sm,
                    children: [
                      ElevatedButton(
                        key: ValueKey('managed-approve-${a['id']}'),
                        onPressed: _busy ? null : () => _decide(a['id'] as int, true),
                        child: Text(l10n.mgApprove),
                      ),
                      OutlinedButton(
                        key: ValueKey('managed-decline-${a['id']}'),
                        onPressed: _busy ? null : () => _decide(a['id'] as int, false),
                        child: Text(l10n.mgDecline),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ]),
      ),
      TourTarget(
        id: 'managed-done',
        child: _section(l10n.mgDoneTitle, [
          if (_activity.isEmpty) Text(l10n.mgNothingYet),
          for (final a in _activity.take(30))
            Padding(
              key: ValueKey('managed-action-${a['id']}'),
              padding: const EdgeInsets.only(bottom: AppSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${a['summary']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    [
                      l10n.mgDoneBy('${a['by']}'),
                      _when('${a['at']}'),
                      if (a['approved_by_you'] == true) l10n.mgYouSaidOk,
                    ].where((x) => x.isNotEmpty).join(' - '),
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
        ]),
      ),
      _section(l10n.mgWhoTitle, [
        if (_access.isEmpty) Text(l10n.mgNothingYet),
        for (final a in _access.take(30))
          Text(l10n.mgWhoLine('${a['by']}', '${a['times']}', '${a['day']}'), style: context.text.bodyMedium),
      ], key: const ValueKey('managed-who')),
    ];
  }
}
