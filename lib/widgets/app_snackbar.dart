import 'dart:async';

import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// App-wide replacement for Material's bottom snack bar.
///
/// Messages drop in from the top of the screen, sit in the app's green, and
/// clear themselves quickly instead of covering the bottom of a screen for
/// four seconds. Call sites keep using ScaffoldMessenger.of(context) through
/// the [AppSnackBarMessenger] extension, so an ordinary [SnackBar] is still the
/// argument: its content, background colour and action are reused here.
class AppToast {
  const AppToast._();

  /// Default background, matching the app's primary green.

  /// How long a plain message stays on screen.
  static const Duration shortDuration = Duration(milliseconds: 1800);

  /// Messages with an action need a moment longer to stay tappable.
  static const Duration actionDuration = Duration(milliseconds: 3000);

  static _AppToastHostState? _host;

  /// Shows [snackBar]'s content as a top toast. Does nothing when no
  /// [AppToastHost] is mounted.
  static void show(SnackBar snackBar) => _host?.show(snackBar);

  /// Hides the current toast, if any.
  static void dismiss() => _host?.dismiss();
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

    final cap = snackBar.action != null
        ? AppToast.actionDuration
        : AppToast.shortDuration;
    final visible = snackBar.duration < cap ? snackBar.duration : cap;
    _timer = Timer(visible, dismiss);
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
    final color = snackBar.backgroundColor ?? AppColors.success;
    // Callers flag failures with a red-ish background; everything else reads as
    // a confirmation.
    final isError = color.r > color.g;
    final action = snackBar.action;

    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return SafeArea(
      bottom: false,
      child: FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, -0.6),
            end: Offset.zero,
          ).animate(curved),
          child: Padding(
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
                            Icon(
                              isError
                                  ? Icons.error_outline
                                  : Icons.check_circle_outline,
                              color: AppColors.onStatus,
                              size: 20,
                            ),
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
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: AppSpace.md),
                                  minimumSize: const Size(0, 36),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  onDismiss();
                                  action.onPressed();
                                },
                                child: Text(
                                  action.label,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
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
          ),
        ),
      ),
    );
  }
}

/// Keeps the familiar ScaffoldMessenger.of(context) call shape while routing the
/// message to the top toast.
extension AppSnackBarMessenger on ScaffoldMessengerState {
  void showAppSnackBar(SnackBar snackBar) => AppToast.show(snackBar);

  void hideAppSnackBar() => AppToast.dismiss();
}
