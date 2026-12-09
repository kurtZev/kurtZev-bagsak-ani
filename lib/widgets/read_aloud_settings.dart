import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../services/read_aloud/read_aloud_service.dart';

/// Settings → Read aloud: turn the speaker buttons on or off, and pick a
/// slower voice (on by default, for older users).
class ReadAloudSettings extends StatelessWidget {
  const ReadAloudSettings({super.key, this.service});
  final ReadAloudService? service;

  @override
  Widget build(BuildContext context) {
    final s = service ?? readAloud;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Column(
        children: [
          SwitchListTile(
            key: const ValueKey('read-aloud-enabled'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.volume_up_rounded),
            title: Text(l10n.readAloudSetting),
            subtitle: Text(l10n.readAloudSettingHint),
            value: s.enabled,
            onChanged: s.setEnabled,
          ),
          SwitchListTile(
            key: const ValueKey('read-aloud-slow'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.slow_motion_video_rounded),
            title: Text(l10n.readAloudSlow),
            value: s.slow,
            onChanged: s.enabled ? s.setSlow : null,
          ),
        ],
      ),
    );
  }
}
