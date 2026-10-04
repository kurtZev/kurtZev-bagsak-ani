import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../utils/password_rules.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Live strength meter and rule checklist for a new-password field. Each
/// rule turns green with a check once [password] meets it. Rebuilds on its
/// own as the user types; [email] (a controller or a fixed value) feeds the
/// "does not contain your email name" rule.
class PasswordRequirements extends StatelessWidget {
  const PasswordRequirements({
    super.key,
    required this.password,
    this.email,
    this.emailController,
  });

  final TextEditingController password;
  final String? email;
  final TextEditingController? emailController;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([password, if (emailController != null) emailController]),
      builder: (context, _) {
        final value = password.text;
        final mail = emailController?.text ?? email;
        final results = PasswordRules.check(value, email: mail);
        return Padding(
          padding: const EdgeInsets.only(top: AppSpace.md, left: AppSpace.xs, right: AppSpace.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (value.isNotEmpty) ...[
                PasswordStrengthMeter(strength: PasswordRules.strength(value, email: mail)),
                const SizedBox(height: AppSpace.md),
              ],
              for (final entry in results.entries) _RuleLine(rule: entry.key, met: entry.value),
            ],
          ),
        );
      },
    );
  }
}

class _RuleLine extends StatelessWidget {
  const _RuleLine({required this.rule, required this.met});

  final PasswordRule rule;
  final bool met;

  @override
  Widget build(BuildContext context) {
    final color = met ? AppColors.success : AppColors.secondaryText;
    return Padding(
      key: Key('password_rule_${rule.name}'),
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xxs),
      child: Row(
        children: [
          Icon(
            met ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
            key: Key('password_rule_${rule.name}_${met ? 'met' : 'unmet'}'),
            size: 18,
            color: color,
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(rule.label, style: TextStyle(fontSize: AppTextSize.small, height: 1.3, color: color)),
          ),
        ],
      ),
    );
  }
}

/// Three-segment Weak / Fair / Strong bar in the app's status colors.
class PasswordStrengthMeter extends StatelessWidget {
  const PasswordStrengthMeter({super.key, required this.strength});

  final PasswordStrength strength;

  @override
  Widget build(BuildContext context) {
    final filled = strength.index + 1;
    final color = switch (strength) {
      PasswordStrength.weak => AppColors.error,
      PasswordStrength.fair => AppColors.warning,
      PasswordStrength.strong => AppColors.success,
    };
    return Row(
      children: [
        for (var i = 0; i < 3; i++) ...[
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 5,
              decoration: BoxDecoration(
                color: i < filled ? color : AppColors.border,
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
        ],
        const SizedBox(width: AppSpace.xs),
        Text(
          strength.label,
          key: const Key('password_strength_label'),
          style: TextStyle(fontSize: AppTextSize.small, fontWeight: FontWeight.w700, color: color),
        ),
      ],
    );
  }
}
