import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'package:bagsak_ani/localization/l10n.dart';
import 'package:bagsak_ani/services/connectivity_service.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_tokens.dart';

/// A thin bar across the top of every screen while the web app is offline.
///
/// On Android/iOS it returns [child] untouched, so the app is exactly as
/// before. On the web the widget tree stays the same shape whether online or
/// offline (only the bar's visibility changes), so going offline never
/// rebuilds the navigator or loses the screen the user is on.
class OfflineBanner extends StatelessWidget {
  final Widget child;
  final ConnectivityService connectivity;
  final bool enabled;

  OfflineBanner({super.key, required this.child, ConnectivityService? connectivity, bool? enabled})
      : connectivity = connectivity ?? connectivityService,
        enabled = enabled ?? kIsWeb;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return ListenableBuilder(
      listenable: connectivity,
      child: child,
      builder: (context, child) {
        final offline = connectivity.isOffline;
        final topInset = MediaQuery.paddingOf(context).top;
        return Column(
          children: [
            Visibility(
              visible: offline,
              child: Material(
                color: AppColors.primaryText,
                child: Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(AppSpace.md, topInset + AppSpace.xs, AppSpace.md, AppSpace.xs),
                    child: Row(
                      children: [
                        Icon(Icons.wifi_off_rounded, size: 18, color: AppColors.surface),
                        const SizedBox(width: AppSpace.sm),
                        Expanded(
                          child: Text(
                            l10n.offlineBanner,
                            style: TextStyle(
                              color: AppColors.surface,
                              fontSize: AppTextSize.small,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              // While the bar shows, it already covers the status-bar area.
              child: MediaQuery.removePadding(context: context, removeTop: offline, child: child!),
            ),
          ],
        );
      },
    );
  }
}
