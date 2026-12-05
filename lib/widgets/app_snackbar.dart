import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

/// What a toast is telling the person, read from the SnackBar's colour.
enum ToastKind { info, success, warning, error }

/// App-wide replacement for Material's bottom snack bar.
///
/// Messages drop in from the top of the screen. Call sites keep using
/// ScaffoldMessenger.of(context) through the [AppSnackBarMessenger]
/// extension, so an ordinary [SnackBar] is still the argument: its content,
/// background colour and action are reused here.
///
/// The colour says what kind of message it is: AppColors.error for a failure,
/// AppColors.warning for a caution, AppColors.success / primaryGreen for a
/// confirmation. A SnackBar with no colour is a neutral notice, never a green
/// "success", so an untagged failure can't look like it worked.
class AppToast {
  const AppToast._();

  /// How long a notice or confirmation stays on screen, at least.
  static const Duration shortDuration = Duration(milliseconds: 3000);

  /// Failures and cautions stay longer: they usually say what to do next.
  static const Duration errorDuration = Duration(milliseconds: 5000);

  /// Messages with an action stay long enough to reach the button.
  static const Duration actionDuration = Duration(milliseconds: 6000);

  static _AppToastHostState? _host;

  /// Shows [snackBar]'s content as a top toast. Does nothing when no
  /// [AppToastHost] is mounted.
  static void show(SnackBar snackBar) => _host?.show(snackBar);

  /// Hides the current toast, if any.
  static void dismiss() => _host?.dismiss();

  static ToastKind kindOf(SnackBar snackBar) {
    final color = snackBar.backgroundColor;
    if (color == null) return ToastKind.info;
    if (color == AppColors.error) return ToastKind.error;
    if (color == AppColors.warning) return ToastKind.warning;
    if (color == AppColors.success ||
        color == AppColors.primaryGreen ||
        color == AppColors.brightAccent) {
      return ToastKind.success;
    }
    // Any other red-ish colour a caller picked still reads as a failure.
    return color.r > color.g ? ToastKind.error : ToastKind.success;
  }

  /// Time on screen: the kind's minimum, plus a little for long messages so
  /// slower readers can finish them.
  static Duration visibleFor(SnackBar snackBar) {
    final kind = kindOf(snackBar);
    var visible = snackBar.action != null
        ? actionDuration
        : (kind == ToastKind.error || kind == ToastKind.warning)
            ? errorDuration
            : shortDuration;
    final content = snackBar.content;
    final length = content is Text ? (content.data?.length ?? 0) : 0;
    if (length > 60) {
      visible += Duration(milliseconds: ((length - 60) * 40).clamp(0, 3000));
    }
    return visible;
  }
}

/// Sits above the app's navigator (via MaterialApp.builder) so toasts float
/// over every route and dialog.
class AppToastHost extends StatefulWidget {
  const AppToastHost({super.key, required this.child});

  final Widget child;

  @override
  State<AppToastHost> createState() => _AppToastHostState();
}

class _AppToastHostState extends State<AppToastHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    reverseDuration: const Duration(milliseconds: 180),
  );

  SnackBar? _snackBar;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    AppToast._host = this;
  }

  @override
  void dispose() {
    if (AppToast._host == this) {
      AppToast._host = null;
    }
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void show(SnackBar snackBar) {
    _timer?.cancel();
    setState(() => _snackBar = snackBar);
    _controller.forward();
    _timer = Timer(AppToast.visibleFor(snackBar), dismiss);
  }

  void dismiss() {
    _timer?.cancel();
    if (!mounted || _snackBar == null) return;
    _controller.reverse().whenComplete(() {
      if (mounted && _controller.isDismissed) {
        setState(() => _snackBar = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        widget.child,
        if (_snackBar != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _ToastCard(
              snackBar: _snackBar!,
              animation: _controller,
              onDismiss: dismiss,
            ),
          ),
      ],
    );
  }
}

class _ToastCard extends StatelessWidget {
  const _ToastCard({
    required this.snackBar,
    required this.animation,
    required this.onDismiss,
  });

  final SnackBar snackBar;
  final Animation<double> animation;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final kind = AppToast.kindOf(snackBar);
    // A neutral notice uses the inverse of the page (dark on light, light on
    // dark), like a Material snack bar.
    final color = snackBar.backgroundColor ?? AppColors.primaryText;
    final icon = switch (kind) {
      ToastKind.error => Icons.error_outline,
      ToastKind.warning => Icons.warning_amber_rounded,
      ToastKind.success => Icons.check_circle_outline,
      ToastKind.info => Icons.info_outline,
    };
    final action = snackBar.action;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    Widget card = Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Dismissible(
            key: ValueKey(snackBar),
            direction: DismissDirection.up,
            onDismissed: (_) => onDismiss(),
            child: Material(
              color: color,
              elevation: 6,
              shadowColor: AppColors.shadow.withValues(alpha: 0.26),
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.lg),
                onTap: onDismiss,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.lg,
                    vertical: AppSpace.md,
                  ),
                  child: Row(
                    children: [
                      Icon(icon, color: AppColors.onStatus, size: 22),
                      const SizedBox(width: AppSpace.md),
                      Expanded(
                        child: DefaultTextStyle.merge(
                          style: TextStyle(
                            color: AppColors.onStatus,
                            fontSize: AppTextSize.body,
                            fontWeight: FontWeight.w500,
                          ),
                          child: IconTheme(
                            data: IconThemeData(color: AppColors.onStatus),
                            child: snackBar.content,
                          ),
                        ),
                      ),
                      if (action != null) ...[
                        const SizedBox(width: AppSpace.sm),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor:
                                action.textColor ?? AppColors.onStatus,
                            padding: const EdgeInsets.symmetric(
                                horizontal: AppSpace.md),
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () {
                            onDismiss();
                            action.onPressed();
                          },
                          child: Text(
                            action.label,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    // TalkBack reads the message out as it appears.
    card = Semantics(liveRegion: true, container: true, child: card);

    // With "remove animations" on, the toast simply appears.
    if (!reduced) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      card = FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.6),
            end: Offset.zero,
          ).animate(curved),
          child: card,
        ),
      );
    }

    return SafeArea(bottom: false, child: card);
  }
}

/// Keeps the familiar ScaffoldMessenger.of(context) call shape while routing the
/// message to the top toast.
extension AppSnackBarMessenger on ScaffoldMessengerState {
  void showAppSnackBar(SnackBar snackBar) => AppToast.show(snackBar);

  void hideAppSnackBar() => AppToast.dismiss();
}
