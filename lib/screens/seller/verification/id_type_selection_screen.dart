import 'package:flutter/material.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import 'id_capture_screen.dart';
import 'verification_widgets.dart';

/// Step 1a: which Philippine ID the seller will photograph. The list is the
/// backend's, so supported IDs change without an app update.
class IdTypeSelectionScreen extends StatefulWidget {
  final VerificationFlow flow;
  final SellerVerificationState state;

  const IdTypeSelectionScreen({super.key, required this.flow, required this.state});

  @override
  State<IdTypeSelectionScreen> createState() => _IdTypeSelectionScreenState();
}

class _IdTypeSelectionScreenState extends State<IdTypeSelectionScreen> {
  late String? _selected = widget.state.documentByCode(widget.state.verification?.documentType)?.code;

  void _next() {
    final document = widget.state.documentByCode(_selected);
    if (document == null) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => IdCaptureScreen(flow: widget.flow, state: widget.state, document: document),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final documents = widget.state.supportedDocuments;
    return VerificationScaffold(
      title: 'Choose your ID',
      step: 1,
      bottom: VerificationPrimaryButton(
        key: const ValueKey('id_type_next'),
        label: 'Next',
        icon: Icons.arrow_forward_rounded,
        onPressed: _selected == null ? null : _next,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Which ID will you use?',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.primaryText),
          ),
          const SizedBox(height: 4),
          Text(
            'Choose a valid, unexpired ID with your photo.',
            style: TextStyle(fontSize: 15, color: AppColors.secondaryText),
          ),
          const SizedBox(height: 14),
          if (documents.isEmpty)
            const VerificationNotice(
              icon: Icons.error_outline_rounded,
              title: 'The ID list could not be loaded',
              message: 'Go back and try again.',
              tone: NoticeTone.error,
            ),
          RadioGroup<String>(
            groupValue: _selected,
            onChanged: (value) => setState(() => _selected = value),
            child: Column(
              children: [
                for (final document in documents)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: _selected == document.code ? AppColors.elevatedSurface : AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      child: RadioListTile<String>(
                        key: ValueKey('id_type_${document.code}'),
                        value: document.code,
                        activeColor: AppColors.primaryGreen,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: _selected == document.code ? AppColors.primaryGreen : AppColors.border,
                          ),
                        ),
                        secondary: Icon(Icons.badge_outlined, color: AppColors.primaryGreen),
                        title: Text(
                          document.label,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.primaryText),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
