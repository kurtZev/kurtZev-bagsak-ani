import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../localization/l10n.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_tokens.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/farm_info_lines.dart';

/// The days this farm delivers or sends orders, an optional last time to
/// order, and a short note. Free on every plan. Buyers see it as one line on
/// the store and product pages ("Delivers: Tue, Fri · order by 5 PM the day
/// before"). Saved with PATCH /api/sellers/me/.
class DeliveryDaysScreen extends StatefulWidget {
  /// For tests: replaces the save call.
  final Future<Map<String, dynamic>?> Function(Map<String, dynamic> body)? save;

  /// For tests: the starting store values instead of the signed-in seller's.
  final Map<String, dynamic>? initial;

  const DeliveryDaysScreen({super.key, this.save, this.initial});

  static const List<String> days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

  /// Day codes stay as the backend expects; only the chip text is translated.
  static String dayLabel(String code) => switch (code) {
        'MON' => l10n.dayMon,
        'TUE' => l10n.dayTue,
        'WED' => l10n.dayWed,
        'THU' => l10n.dayThu,
        'FRI' => l10n.dayFri,
        'SAT' => l10n.daySat,
        'SUN' => l10n.daySun,
        _ => code,
      };

  /// "17:00:00" -> 17:00; null for empty or bad text.
  static TimeOfDay? parseTime(dynamic raw) {
    final parts = (raw?.toString() ?? '').split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) return null;
    return TimeOfDay(hour: h, minute: m);
  }

  @override
  State<DeliveryDaysScreen> createState() => _DeliveryDaysScreenState();
}

class _DeliveryDaysScreenState extends State<DeliveryDaysScreen> {
  final Set<String> _days = {};
  TimeOfDay? _cutoff;
  bool _dayBefore = true;
  final TextEditingController _note = TextEditingController();
  bool _saving = false;
  String _preview = '';

  @override
  void initState() {
    super.initState();
    final store = widget.initial ?? context.read<AuthProvider>().sellerProfile ?? const {};
    _days.addAll(((store['delivery_days'] as List?) ?? const []).map((e) => e.toString()));
    _cutoff = DeliveryDaysScreen.parseTime(store['delivery_cutoff_time']);
    _dayBefore = store['delivery_cutoff_day_before'] != false;
    _note.text = store['delivery_days_note']?.toString() ?? '';
    _preview = store['delivery_schedule']?.toString() ?? '';
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  Map<String, dynamic> get _body => {
        'delivery_days': DeliveryDaysScreen.days.where(_days.contains).toList(),
        'delivery_cutoff_time': _cutoff == null ? null : '${_two(_cutoff!.hour)}:${_two(_cutoff!.minute)}',
        'delivery_cutoff_day_before': _dayBefore,
        'delivery_days_note': _note.text.trim(),
      };

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: _cutoff ?? const TimeOfDay(hour: 17, minute: 0),
    );
    if (t != null) setState(() => _cutoff = t);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      Map<String, dynamic>? saved;
      if (widget.save != null) {
        saved = await widget.save!(_body);
      } else {
        final auth = context.read<AuthProvider>();
        await auth.updateSellerProfile(_body);
        saved = auth.sellerProfile;
      }
      if (!mounted) return;
      setState(() => _preview = saved?['delivery_schedule']?.toString() ?? '');
      messenger.showAppSnackBar(SnackBar(content: Text(l10n.deliveryDaysSaved)));
    } catch (e) {
      if (!mounted) return;
      messenger.showAppSnackBar(SnackBar(
        content: Text(e is ApiException && e.message.trim().isNotEmpty ? e.message : l10n.couldNotSavePleaseTryAgain),
        backgroundColor: AppColors.error,
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bigText = TextStyle(fontSize: AppTextSize.bodyLarge, fontWeight: FontWeight.w700, color: AppColors.primaryText);
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: AppBar(
        title: Text(l10n.deliveryDays),
        backgroundColor: AppColors.surface,
        elevation: 0,
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: ListView(
              padding: const EdgeInsets.all(AppSpace.lg),
              children: [
                Text(l10n.deliveryDaysHint, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText)),
                const SizedBox(height: AppSpace.lg),
                Text(l10n.deliveryDays, style: bigText),
                const SizedBox(height: AppSpace.sm),
                Wrap(
                  spacing: AppSpace.sm,
                  runSpacing: AppSpace.sm,
                  children: [
                    for (final d in DeliveryDaysScreen.days)
                      FilterChip(
                        label: Text(DeliveryDaysScreen.dayLabel(d), style: const TextStyle(fontSize: AppTextSize.bodyLarge)),
                        selected: _days.contains(d),
                        selectedColor: AppColors.elevatedSurface,
                        onSelected: (v) => setState(() => v ? _days.add(d) : _days.remove(d)),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpace.xl),
                Text(l10n.lastTimeToOrder, style: bigText),
                const SizedBox(height: AppSpace.sm),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _pickTime,
                      icon: const Icon(Icons.schedule_rounded),
                      label: Text(_cutoff == null ? l10n.noLastTime : _cutoff!.format(context)),
                    ),
                    if (_cutoff != null) ...[
                      const SizedBox(width: AppSpace.sm),
                      TextButton(
                        onPressed: () => setState(() => _cutoff = null),
                        child: Text(l10n.removeTime),
                      ),
                    ],
                  ],
                ),
                if (_cutoff != null) ...[
                  const SizedBox(height: AppSpace.sm),
                  Wrap(
                    spacing: AppSpace.sm,
                    children: [
                      ChoiceChip(
                        label: Text(l10n.theDayBefore),
                        selected: _dayBefore,
                        onSelected: (_) => setState(() => _dayBefore = true),
                      ),
                      ChoiceChip(
                        label: Text(l10n.theSameDay),
                        selected: !_dayBefore,
                        onSelected: (_) => setState(() => _dayBefore = false),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: AppSpace.xl),
                TextField(
                  controller: _note,
                  maxLength: 120,
                  decoration: InputDecoration(labelText: l10n.deliveryDaysNoteLabel),
                ),
                if (_preview.isNotEmpty) ...[
                  const SizedBox(height: AppSpace.md),
                  DeliveryScheduleLine(text: _preview),
                ],
                const SizedBox(height: AppSpace.xl),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(l10n.save, style: const TextStyle(fontSize: AppTextSize.bodyLarge)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
