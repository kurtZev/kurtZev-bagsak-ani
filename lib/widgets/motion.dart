import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_colors.dart';

/// BagsakAni's shared motion: short, eased, and never in the way.
///
/// Every animated widget here is purely visual. None of them delay a tap,
/// hold back a callback or change what a screen loads — they only change how
/// a widget is painted for a few hundred milliseconds. With the phone's
/// "remove animations" setting on ([reduced]) they all draw their final state
/// straight away.
class AppMotion {
  const AppMotion._();

  static const Duration fast = Duration(milliseconds: 120);
  static const Duration medium = Duration(milliseconds: 220);
  static const Duration page = Duration(milliseconds: 280);
  static const Duration pageReverse = Duration(milliseconds: 240);

  static const Curve ease = Curves.easeOutCubic;

  /// True when the user has asked the system to reduce motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// Page transition for Android, Windows, Linux and web: the new screen fades
/// in while sliding a short way from the right, and the screen underneath
/// drifts slightly left. Back navigation plays it in reverse.
///
/// iOS and macOS keep the native Cupertino transition (and its swipe-back
/// gesture), see [AppTheme].
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.page;

  @override
  Duration get reverseTransitionDuration => AppMotion.pageReverse;

  static final Animatable<Offset> _enter = Tween<Offset>(
    begin: const Offset(0.06, 0),
    end: Offset.zero,
  ).chain(CurveTween(curve: AppMotion.ease));

  static final Animatable<double> _fade =
      CurveTween(curve: const Interval(0, 0.75, curve: Curves.easeOut));

  static final Animatable<Offset> _exit = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.03, 0),
  ).chain(CurveTween(curve: AppMotion.ease));

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reduced(context)) return child;
    return SlideTransition(
      position: secondaryAnimation.drive(_exit),
      child: FadeTransition(
        opacity: animation.drive(_fade),
        child: SlideTransition(
          position: animation.drive(_enter),
          child: child,
        ),
      ),
    );
  }
}

/// A plain cross-fade route, for places where the whole app context changes
/// (signing in, switching between Buyer and Seller Mode) and a sideways slide
/// would suggest "one more screen on the stack" instead of "a new space".
class FadeScalePageRoute<T> extends PageRouteBuilder<T> {
  FadeScalePageRoute({required WidgetBuilder builder, super.settings})
      : super(
          transitionDuration: AppMotion.page,
          reverseTransitionDuration: AppMotion.pageReverse,
          pageBuilder: (context, _, _) => builder(context),
          transitionsBuilder: (context, animation, _, child) {
            if (AppMotion.reduced(context)) return child;
            final curved =
                CurvedAnimation(parent: animation, curve: AppMotion.ease);
            return FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.98, end: 1).animate(curved),
                child: child,
              ),
            );
          },
        );
}

/// The step from the launch screen into the app: the new screen fades in
/// while rising a short way. It starts a beat late, so the launch screen's
/// own fade-out (see SplashScreen) is seen first instead of being covered.
class RisePageRoute<T> extends PageRouteBuilder<T> {
  RisePageRoute({required WidgetBuilder builder, super.settings})
      : super(
          transitionDuration: const Duration(milliseconds: 440),
          reverseTransitionDuration: AppMotion.pageReverse,
          pageBuilder: (context, _, _) => builder(context),
          transitionsBuilder: (context, animation, _, child) {
            if (AppMotion.reduced(context)) return child;
            final curved = CurvedAnimation(
              parent: animation,
              curve: const Interval(0.25, 1, curve: AppMotion.ease),
              reverseCurve: Curves.easeIn,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.04),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        );
}

/// Scales its child to 0.97 while a finger is down and eases back on release.
///
/// It only listens to raw pointer events, so it never competes with the
/// button underneath for the tap — the button's own onPressed/onTap runs
/// exactly as before.
class PressScale extends StatefulWidget {
  final Widget child;

  /// When false the child is left still. A disabled Material button passed
  /// directly as [child] is detected on its own.
  final bool enabled;
  final double pressedScale;

  const PressScale({
    super.key,
    required this.child,
    this.enabled = true,
    this.pressedScale = 0.97,
  });

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _pressed = false;

  bool get _childEnabled {
    final child = widget.child;
    if (child is ButtonStyleButton) return child.enabled;
    if (child is IconButton) return child.onPressed != null;
    return true;
  }

  void _set(bool value) {
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final active =
        widget.enabled && _childEnabled && !AppMotion.reduced(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: active ? (_) => _set(true) : null,
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: active && _pressed ? widget.pressedScale : 1,
        duration: AppMotion.fast,
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Fades its child in while lifting it a few pixels, once, when it is first
/// built. Rebuilding with new data does not replay it.
///
/// Entrances that start in the same frame (a grid of cards arriving
/// together) are staggered automatically by [staggerStep], capped at
/// [_maxStagger] items so a long list never waits on its last card.
class Entrance extends StatefulWidget {
  final Widget child;
  final Duration duration;
  final double offsetY;
  final bool stagger;
  final Duration staggerStep;

  /// Extra wait before this entrance starts.
  final Duration delay;

  /// Read once, when the widget is first built: false shows the child
  /// straight away (e.g. chat history that was already there).
  final bool animate;

  const Entrance({
    super.key,
    required this.child,
    this.animate = true,
    this.duration = AppMotion.medium,
    this.offsetY = 8,
    this.stagger = false,
    this.staggerStep = const Duration(milliseconds: 35),
    this.delay = Duration.zero,
  });

  static const int _maxStagger = 6;
  static int _frameSlot = 0;
  static bool _resetScheduled = false;

  static int _takeSlot() {
    if (!_resetScheduled) {
      _resetScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _frameSlot = 0;
        _resetScheduled = false;
      });
    }
    return math.min(_frameSlot++, _maxStagger);
  }

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _progress;
  bool _decided = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null || _decided) return;
    _decided = true;
    if (!widget.animate || AppMotion.reduced(context)) return;

    final slot = widget.stagger ? Entrance._takeSlot() : 0;
    final wait = widget.delay + widget.staggerStep * slot;
    final total = wait + widget.duration;
    final controller = AnimationController(vsync: this, duration: total);
    // The wait lives inside the animation (an Interval), not in a Timer, so
    // nothing is left pending when the widget goes away early.
    final start = wait.inMicroseconds / total.inMicroseconds;
    _progress = CurvedAnimation(
      parent: controller,
      curve: Interval(start, 1, curve: AppMotion.ease),
    );
    _controller = controller..forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    if (progress == null) return widget.child;
    // The tree keeps the same shape before, during and after the animation,
    // so the child is never rebuilt from scratch when it finishes.
    return FadeTransition(
      opacity: progress,
      child: AnimatedBuilder(
        animation: progress,
        child: widget.child,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, widget.offsetY * (1 - progress.value)),
          child: child,
        ),
      ),
    );
  }
}

/// Lets a lazy list (ListView.builder, GridView.builder) play [Entrance] for
/// the rows of its first load only.
///
/// A lazy list throws away rows that scroll off screen and builds them again
/// when they come back, which would replay their entrance on every scroll.
/// Keep one gate in the screen's State and pass `animate: _gate.animate`:
/// rows built in the first frame the list appears animate, later ones don't.
class EntranceGate {
  bool _closed = false;
  bool _closeScheduled = false;

  bool get animate {
    if (!_closeScheduled) {
      _closeScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) => _closed = true);
    }
    return !_closed;
  }
}

/// Gives its child a short 1.0 → [peak] → 1.0 pulse whenever [value] changes
/// (a cart badge count, a quantity). It pops in from nothing the first time
/// the child appears if [popIn] is set.
class PopOnChange extends StatefulWidget {
  final Object? value;
  final Widget child;
  final double peak;
  final bool popIn;
  final Alignment alignment;

  const PopOnChange({
    super.key,
    required this.value,
    required this.child,
    this.peak = 1.15,
    this.popIn = false,
    this.alignment = Alignment.center,
  });

  @override
  State<PopOnChange> createState() => _PopOnChangeState();
}

class _PopOnChangeState extends State<PopOnChange>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1,
  );
  late Animation<double> _scale = _pulse();

  Animation<double> _pulse() => TweenSequence<double>([
        TweenSequenceItem(
          tween: Tween(begin: 1.0, end: widget.peak)
              .chain(CurveTween(curve: Curves.easeOut)),
          weight: 40,
        ),
        TweenSequenceItem(
          tween: Tween(begin: widget.peak, end: 1.0)
              .chain(CurveTween(curve: Curves.easeInOut)),
          weight: 60,
        ),
      ]).animate(_controller);

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.popIn && !AppMotion.reduced(context)) {
      _scale = CurvedAnimation(parent: _controller, curve: Curves.easeOutBack);
      _controller.forward(from: 0);
    }
  }

  @override
  void didUpdateWidget(PopOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !AppMotion.reduced(context)) {
      _scale = _pulse();
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scale,
      alignment: widget.alignment,
      child: widget.child,
    );
  }
}

/// Shakes its child sideways (0 → -4 → 4 → -3 → 3 → 0 px) each time
/// [trigger] changes — used when a form fails validation. The form's own
/// validation and messages are untouched.
class Shake extends StatefulWidget {
  final int trigger;
  final Widget child;

  const Shake({super.key, required this.trigger, required this.child});

  @override
  State<Shake> createState() => _ShakeState();
}

class _ShakeState extends State<Shake> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  static final Animatable<double> _offset = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.0, end: -4.0), weight: 1),
    TweenSequenceItem(tween: Tween(begin: -4.0, end: 4.0), weight: 2),
    TweenSequenceItem(tween: Tween(begin: 4.0, end: -3.0), weight: 2),
    TweenSequenceItem(tween: Tween(begin: -3.0, end: 3.0), weight: 2),
    TweenSequenceItem(tween: Tween(begin: 3.0, end: 0.0), weight: 1),
  ]);

  @override
  void didUpdateWidget(Shake oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger != widget.trigger && !AppMotion.reduced(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        offset: Offset(_offset.evaluate(_controller), 0),
        child: child,
      ),
    );
  }
}

/// Cross-fades between two states of one area (skeleton → content, one
/// result → another). Pass a distinct [ValueKey] on each child state.
class FadeSwitcher extends StatelessWidget {
  final Widget child;
  final Duration duration;

  const FadeSwitcher({
    super.key,
    required this.child,
    this.duration = AppMotion.medium,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.reduced(context) ? Duration.zero : duration,
      switchInCurve: AppMotion.ease,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      child: child,
    );
  }
}

/// The show/hide eye on a password field. The icon turns and cross-fades
/// when [obscured] flips, instead of snapping.
class PasswordEyeIcon extends StatelessWidget {
  final bool obscured;
  final Color? color;

  const PasswordEyeIcon({super.key, required this.obscured, this.color});

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.reduced(context) ? Duration.zero : AppMotion.medium,
      switchInCurve: AppMotion.ease,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: RotationTransition(
          turns: Tween<double>(begin: 0.85, end: 1).animate(animation),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.7, end: 1).animate(animation),
            child: child,
          ),
        ),
      ),
      child: Icon(
        obscured ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        key: ValueKey<bool>(obscured),
        color: color,
      ),
    );
  }
}

/// A thin progress bar that fills to [value] when it first appears and eases
/// to the new value when it changes. Only the bar moves; any number shown
/// beside it is always the real one.
class AnimatedMeter extends StatelessWidget {
  final double value;
  final Color color;
  final Color backgroundColor;
  final double minHeight;

  const AnimatedMeter({
    super.key,
    required this.value,
    required this.color,
    required this.backgroundColor,
    this.minHeight = 6,
  });

  @override
  Widget build(BuildContext context) {
    final target = value.clamp(0.0, 1.0);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: target),
      duration: AppMotion.reduced(context)
          ? Duration.zero
          : const Duration(milliseconds: 450),
      curve: AppMotion.ease,
      builder: (context, shown, _) => LinearProgressIndicator(
        value: shown,
        minHeight: minHeight,
        backgroundColor: backgroundColor,
        color: color,
      ),
    );
  }
}

/// Lifts its child a few pixels and deepens its shadow while the mouse is
/// over it (desktop and web). Touch devices never see it; they get the
/// press feedback of whatever is inside. Nothing around the card moves.
class HoverLift extends StatefulWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final bool enabled;

  const HoverLift({
    super.key,
    required this.child,
    required this.borderRadius,
    this.enabled = true,
  });

  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final lifted = _hovered && !AppMotion.reduced(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: AppMotion.ease,
        transform: Matrix4.translationValues(0, lifted ? -3 : 0, 0),
        decoration: BoxDecoration(
          borderRadius: widget.borderRadius,
          boxShadow: [
            BoxShadow(
              color: AppColors.shadow.withValues(alpha: _hovered ? 0.14 : 0),
              blurRadius: _hovered ? 18 : 0,
              offset: Offset(0, _hovered ? 8 : 0),
            ),
          ],
        ),
        child: widget.child,
      ),
    );
  }
}
