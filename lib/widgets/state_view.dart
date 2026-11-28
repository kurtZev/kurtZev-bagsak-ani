import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Which situation a [StateView] explains.
enum StateKind {
  /// The request worked and there is nothing to show yet.
  empty,

  /// The request failed for a reason other than the connection.
  error,

  /// The phone could not reach BagsakAni.
  offline,
}

/// The one empty / error / offline panel used across the app, so a failed
/// load never looks like "nothing here" and every state says what to do next.
///
/// Give it a plain [title] ("No orders yet", "Could not load your orders")
/// and, when there is a next step, an [actionLabel] with [onAction]. Errors
/// and offline states default to a "Try again" action label.
class StateView extends StatelessWidget {
  final StateKind kind;
  final String title;
  final String? message;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Less vertical space, for a state inside a section rather than a page.
  final bool compact;

  const StateView({
    super.key,
    required this.kind,
    required this.title,
    this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  });

  const StateView.empty({
    super.key,
    required this.title,
    this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  }) : kind = StateKind.empty;

  const StateView.error({
    super.key,
    required this.title,
    this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  }) : kind = StateKind.error;

  StateView.offline({
    super.key,
    String? title,
    String? message,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  })  : title = title ?? l10n.youAreOffline,
        message = message ?? l10n.checkYourInternetConnectionThenTry,
        kind = StateKind.offline;

  IconData get _icon =>
      icon ??
      switch (kind) {
        StateKind.empty => Icons.inbox_outlined,
        StateKind.error => Icons.error_outline_rounded,
        StateKind.offline => Icons.wifi_off_rounded,
      };

  Color get _iconColor => switch (kind) {
        StateKind.empty => AppColors.secondaryText,
        StateKind.error => AppColors.error,
        StateKind.offline => AppColors.warning,
      };

  @override
  Widget build(BuildContext context) {
    final label = actionLabel ?? (kind == StateKind.empty ? null : l10n.tryAgain2);
    final showAction = onAction != null && label != null;

    final action = !showAction
        ? null
        : kind == StateKind.empty
            ? OutlinedButton(onPressed: onAction, child: Text(label))
            : ElevatedButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.refresh_rounded),
                label: Text(label),
              );

    return Semantics(
      liveRegion: kind != StateKind.empty,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppSpace.lg,
          vertical: compact ? AppSpace.lg : AppSpace.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_icon, size: compact ? 36 : 48, color: _iconColor),
            const SizedBox(height: AppSpace.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: context.text.titleMedium,
            ),
            if (message != null && message!.trim().isNotEmpty) ...[
              const SizedBox(height: AppSpace.xs),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: context.text.bodySmall,
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: AppSpace.lg),
              action,
            ],
          ],
        ),
      ),
    );
  }
}
