import 'package:flutter/material.dart';

import '../localization/l10n.dart';
import '../services/read_aloud/read_aloud_service.dart';

/// The speaker button on every main screen ("Read to me"). Tapping reads the
/// screen's key words aloud; tapping again stops. Hidden when read-aloud is
/// turned off in Settings.
class ReadAloudButton extends StatelessWidget {
  const ReadAloudButton({super.key, required this.parts, this.service});

  /// Built when tapped, so it reads what the screen shows at that moment.
  final List<SpeechPart> Function() parts;

  /// Defaults to the app-wide [readAloud].
  final ReadAloudService? service;

  @override
  Widget build(BuildContext context) {
    final s = service ?? readAloud;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        if (!s.enabled) return const SizedBox.shrink();
        final speaking = s.speaking;
        return IconButton(
          key: const ValueKey('read-aloud-button'),
          iconSize: 28,
          constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
          tooltip: speaking ? l10n.readAloudStop : l10n.readAloud,
          icon: Icon(speaking ? Icons.stop_circle_rounded : Icons.volume_up_rounded),
          onPressed: () => speaking ? s.stop() : s.speak(parts()),
        );
      },
    );
  }
}
