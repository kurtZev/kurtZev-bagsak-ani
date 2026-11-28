import 'package:flutter/material.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Asks for the agreed meeting place of a meet-up order. Returns the trimmed
/// text, or null when the user backs out. Used by both buyer and seller so
/// they edit the same stored value the same way.
Future<String?> showMeetingPlaceDialog(
  BuildContext context, {
  String initial = '',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(l10n.meetingPlace),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: l10n.whereAndWhenToMeet,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l10n.cancel),
          ),
          ElevatedButton(
            onPressed: () {
              final text = controller.text.trim();
              if (text.isEmpty) return;
              Navigator.pop(dialogContext, text);
            },
            child: Text(l10n.save),
          ),
        ],
      );
    },
  ).whenComplete(controller.dispose);
}
