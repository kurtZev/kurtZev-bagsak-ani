import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_info.dart';
import '../theme/app_colors.dart';
import 'app_snackbar.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// One contact detail: icon, label and value. An email, phone or link opens
/// the matching app when tapped and has a Copy button; plain text does not.
class ContactRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  /// Opened when the row is tapped; null for plain text.
  final Uri? uri;
  final bool copyable;

  const ContactRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.uri,
    this.copyable = false,
  });

  /// Opens the mail app with [AppInfo.supportEmailSubject] filled in.
  ContactRow.email({
    Key? key,
    required String label,
    required String email,
    IconData icon = Icons.email_outlined,
  }) : this(
          key: key,
          icon: icon,
          label: label,
          value: email,
          // Built by hand: Uri.queryParameters encodes spaces as "+", which
          // mail apps show literally.
          uri: Uri.parse('mailto:$email?subject=${Uri.encodeComponent(AppInfo.supportEmailSubject)}'),
          copyable: true,
        );

  ContactRow.phone({Key? key, required String label, required String phone})
      : this(
          key: key,
          icon: Icons.phone_outlined,
          label: label,
          value: phone,
          uri: Uri(scheme: 'tel', path: phone),
          copyable: true,
        );

  ContactRow.link({Key? key, required String label, required String url, IconData icon = Icons.link})
      : this(key: key, icon: icon, label: label, value: url, uri: Uri.parse(url), copyable: true);

  Future<void> _open(BuildContext context) async {
    var opened = false;
    try {
      opened = await launchUrl(uri!, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && context.mounted) {
      _toast(context, l10n.couldNotOpenAnAppFor);
    }
  }

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (context.mounted) _toast(context, l10n.copied(label));
  }

  void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.primaryGreen,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tappable = uri != null;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
      child: Row(
        children: [
          Icon(icon, color: AppColors.primaryGreen, size: 22),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.small, height: 1.3),
                ),
                const SizedBox(height: AppSpace.xxs),
                Text(
                  value,
                  style: TextStyle(
                    color: tappable ? AppColors.primaryGreen : AppColors.primaryText,
                    fontSize: AppTextSize.body,
                    fontWeight: tappable ? FontWeight.w600 : FontWeight.w400,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (copyable)
            IconButton(
              onPressed: () => _copy(context),
              icon: Icon(Icons.copy_rounded, color: AppColors.secondaryText, size: 20),
              tooltip: l10n.copy(label),
            ),
        ],
      ),
    );

    if (!tappable) return row;
    return Semantics(
      link: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => _open(context),
        child: row,
      ),
    );
  }
}
