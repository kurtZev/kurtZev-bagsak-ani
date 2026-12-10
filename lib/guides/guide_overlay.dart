import 'dart:async';

import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../services/read_aloud/read_aloud_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'guide_progress.dart';
import 'tour_target.dart';

/// Opens the screen a step explains. Never awaits the pushed route.
typedef GuideOpen = FutureOr<void> Function(NavigatorState nav);

class GuideStep {
  const GuideStep({required this.text, this.target, this.screen, this.open, this.example, this.irreversible = false});

  /// The plain-words label, in the app's language.
  final String Function() text;

  /// The [TourTarget] id to light up. When it is not on screen (an empty list),
  /// the [example] card is shown instead.
  final String? target;

  /// Steps with the same screen share one navigation; null = where the guide started.
  final String? screen;
  final GuideOpen? open;
  final Widget Function(BuildContext context)? example;

  /// A button that sends, pays or records: lit up, never pressed.
  final bool irreversible;
}

class Guide {
  const Guide({required this.id, required this.role, required this.title, required this.icon, required this.steps});

  final String id;
  final String role; // buyer | farmer | own_vehicle
  final String Function() title;
  final IconData icon;
  final List<GuideStep> steps;
}

/// Starts a guide over whatever is on screen. Completes when it is closed.
Future<void> startGuide(
  BuildContext context,
  Guide guide, {
  GuideProgress? progress,
  void Function(String text)? speak,
  Duration settle = const Duration(milliseconds: 450),
}) {
  final nav = Navigator.of(context);
  final start = ModalRoute.of(context);
  final overlay = Overlay.of(context, rootOverlay: true);
  final done = Completer<void>();
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => GuideOverlay(
      guide: guide,
      navigator: nav,
      startRoute: start,
      progress: progress ?? guideProgress,
      speak: speak,
      settle: settle,
      onClose: () {
        entry.remove();
        if (!done.isCompleted) done.complete();
      },
    ),
  );
  overlay.insert(entry);
  return done.future;
}

class GuideOverlay extends StatefulWidget {
  const GuideOverlay({
    super.key,
    required this.guide,
    required this.navigator,
    required this.startRoute,
    required this.progress,
    required this.onClose,
    this.speak,
    this.settle = const Duration(milliseconds: 450),
  });

  final Guide guide;
  final NavigatorState navigator;
  final Route<dynamic>? startRoute;
  final GuideProgress progress;
  final VoidCallback onClose;
  final void Function(String text)? speak;
  final Duration settle;

  @override
  State<GuideOverlay> createState() => _GuideOverlayState();
}

class _GuideOverlayState extends State<GuideOverlay> {
  int _index = 0;
  Rect? _hole;
  bool _moving = true;
  String? _screen;
  int _gen = 0;

  List<GuideStep> get _steps => widget.guide.steps;
  int get _total => _steps.length + 1; // + "Done!"
  bool get _isDoneStep => _index >= _steps.length;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _go(0));
  }

  void _toStart() {
    final start = widget.startRoute;
    if (start != null && start.isActive) {
      widget.navigator.popUntil((r) => r == start);
    }
  }

  Future<void> _go(int i) async {
    final gen = ++_gen;
    setState(() {
      _moving = true;
      _index = i;
      _hole = null;
    });
    if (i >= _steps.length) {
      setState(() => _moving = false);
      return;
    }
    final step = _steps[i];
    if (step.screen != _screen) {
      _toStart();
      _screen = step.screen;
      if (step.open != null) {
        // A step may load something first (the farmer's first product). Never wait
        // longer than 3 seconds, so a pushed route's own future cannot hold the guide.
        await Future.any([
          Future.sync(() => step.open!(widget.navigator)),
          Future<void>.delayed(const Duration(seconds: 3)),
        ]);
      }
      await Future<void>.delayed(widget.settle);
    }
    Rect? rect;
    if (step.target != null) {
      // Screens load their data: look for the target for up to 2 seconds.
      for (var tries = 0; tries < 20 && gen == _gen; tries++) {
        final ctx = TourTargets.contextOf(step.target!);
        if (ctx != null && ctx.mounted) {
          await Scrollable.ensureVisible(ctx, alignment: 0.35, duration: const Duration(milliseconds: 200));
          await Future<void>.delayed(const Duration(milliseconds: 50));
          rect = TourTargets.rectOf(step.target!);
          if (rect != null) break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    if (!mounted || gen != _gen) return;
    setState(() {
      _hole = rect;
      _moving = false;
    });
  }

  Future<void> _close({required bool finished}) async {
    _gen++;
    readAloud.stop();
    if (finished) {
      await widget.progress.markDone(widget.guide.id);
    } else {
      await widget.progress.markLater(widget.guide.role);
    }
    if (_screen != null) _toStart();
    widget.onClose();
  }

  String get _text => _isDoneStep ? l10n.guideDone : _steps[_index].text();

  void _readAloud() {
    final say = widget.speak;
    if (say != null) {
      say(_text);
    } else {
      readAloud.speak([TextPart(_text)]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final hole = _hole;
    final cardOnTop = hole != null && hole.center.dy > size.height / 2;
    final step = _isDoneStep ? null : _steps[_index];
    final showExample = step?.example != null && (step!.target == null || hole == null) && !_moving;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Every tap is caught here: nothing under the guide is ever pressed.
          Positioned.fill(
            child: GestureDetector(
              key: const Key('guide-barrier'),
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: CustomPaint(
              painter: _HolePainter(hole, AppColors.primaryText.withValues(alpha: 0.72), AppColors.warning),
            ),
            ),
          ),
          if (!_moving)
            Align(
              alignment: cardOnTop ? Alignment.topCenter : Alignment.bottomCenter,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.md),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: 520, maxHeight: size.height * 0.6),
                    child: _card(context, step, showExample),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, GuideStep? step, bool showExample) {
    return Material(
      key: const Key('guide-card'),
      color: AppColors.surface,
      elevation: 8,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      // The buttons stay in view; only the words and the example scroll (large text).
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.guideStepOf('${_index + 1}', '$_total'),
                            key: const Key('guide-step-count'),
                            style: TextStyle(color: AppColors.secondaryText, fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          key: const Key('guide-read-aloud'),
                          tooltip: l10n.readAloud,
                          iconSize: 28,
                          icon: const Icon(Icons.volume_up_rounded),
                          onPressed: _readAloud,
                        ),
                      ],
                    ),
                    Text(
                      _text,
                      key: const Key('guide-text'),
                      style: TextStyle(
                        fontSize: AppTextSize.headline,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryText,
                      ),
                    ),
                    if (step?.irreversible ?? false) ...[
                      const SizedBox(height: AppSpace.xs),
                      Text(l10n.guideWeWontPress, style: TextStyle(color: AppColors.secondaryText)),
                    ],
                    if (showExample) ...[
                      const SizedBox(height: AppSpace.md),
                      Container(
                        key: const Key('guide-example'),
                        width: double.infinity,
                        padding: const EdgeInsets.all(AppSpace.md),
                        decoration: BoxDecoration(
                          color: AppColors.elevatedSurface,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.guideExample.toUpperCase(),
                              style: TextStyle(
                                fontSize: AppTextSize.small,
                                fontWeight: FontWeight.w800,
                                color: AppColors.secondaryText,
                              ),
                            ),
                            const SizedBox(height: AppSpace.xs),
                            step!.example!(context),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpace.md),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpace.sm,
              runSpacing: AppSpace.xs,
              children: [
                if (!_isDoneStep)
                  TextButton(
                    key: const Key('guide-skip'),
                    onPressed: () => _close(finished: false),
                    child: Text(l10n.guideSkip),
                  ),
                if (_index > 0)
                  OutlinedButton(
                    key: const Key('guide-back'),
                    onPressed: () => _go(_index - 1),
                    child: Text(l10n.back),
                  ),
                if (_isDoneStep)
                  ElevatedButton(
                    key: const Key('guide-finish'),
                    onPressed: () => _close(finished: true),
                    style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
                    child: Text(l10n.guideFinish),
                  )
                else
                  ElevatedButton(
                    key: const Key('guide-next'),
                    onPressed: () => _go(_index + 1),
                    style: ElevatedButton.styleFrom(foregroundColor: AppColors.onPrimary),
                    child: Text(l10n.next),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HolePainter extends CustomPainter {
  _HolePainter(this.hole, this.color, this.ring);

  final Rect? hole;
  final Color color;
  final Color ring;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRect(Offset.zero & size);
    RRect? r;
    if (hole != null) {
      r = RRect.fromRectAndRadius(hole!.inflate(6), const Radius.circular(12));
      path
        ..addRRect(r)
        ..fillType = PathFillType.evenOdd;
    }
    canvas.drawPath(path, Paint()..color = color);
    if (r != null) {
      canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = ring,
      );
    }
  }

  @override
  bool shouldRepaint(_HolePainter old) => old.hole != hole || old.color != color || old.ring != ring;
}
