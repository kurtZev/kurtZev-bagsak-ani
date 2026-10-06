import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import '../../../utils/image_picking.dart';
import 'verification_result_screen.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Shortest side, in pixels, the backend accepts for a selfie.
const int kMinSelfieSide = 320;

/// Step 3: a live selfie, compared with the ID photo (face match) and
/// checked for liveness by ID Analyzer through the backend.
///
/// Camera only: there is deliberately no gallery button. The liveness check
/// itself runs on the server; this screen just never offers a saved photo.
class SelfieCaptureScreen extends StatefulWidget {
  final VerificationFlow flow;
  final SellerVerificationState state;

  const SelfieCaptureScreen({super.key, required this.flow, required this.state});

  @override
  State<SelfieCaptureScreen> createState() => _SelfieCaptureScreenState();
}

class _SelfieCaptureScreenState extends State<SelfieCaptureScreen> {
  PickedImage? _selfie;
  List<String> _warnings = const [];
  bool _submitting = false;
  double _progress = 0;
  String? _error;
  VerificationStepResult? _result;
  SellerVerificationState? _latest;
  bool _needsNewIdPhoto = false;

  Future<void> _takeSelfie() async {
    setState(() => _error = null);
    final picked = await widget.flow.pickPhoto(
      ImageSource.camera,
      selfie: true,
      onError: (message) {
        if (mounted) setState(() => _error = message);
      },
    );
    if (picked == null || !mounted) return;
    final report = await widget.flow.checkQuality(picked.bytes, minShortSide: kMinSelfieSide);
    if (!mounted) return;
    if (!report.isUsable) {
      setState(() => _error = report.blocking.first);
      return;
    }
    setState(() {
      _selfie = picked;
      _warnings = report.warnings;
      _result = null;
    });
  }

  Future<void> _submit() async {
    final selfie = _selfie;
    if (selfie == null || _submitting) return;
    setState(() {
      _submitting = true;
      _progress = 0;
      _error = null;
      _result = null;
    });
    try {
      final (state, result) = await widget.flow.service.submitSelfie(
        frames: [selfie],
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _result = result;
        _latest = state;
        _needsNewIdPhoto = result.outcome == 'RETAKE_DOCUMENT';
        if (!result.canContinue) {
          _selfie = null;
          _warnings = const [];
        }
      });
    } catch (e) {
      if (!mounted) return;
      final code = verificationErrorCode(e);
      setState(() {
        _submitting = false;
        _error = verificationErrorMessage(e);
        _needsNewIdPhoto = code == 'DOCUMENT_REQUIRED';
      });
      if (code == 'UNDER_REVIEW' || code == 'ALREADY_VERIFIED' || code == 'NOT_STARTED' ||
          code == 'VERIFICATION_REJECTED') {
        Navigator.pop(context);
      }
    }
  }

  Future<void> _retakeIdPhoto() async {
    var state = _latest ?? widget.state;
    try {
      state = await widget.flow.service.loadStatus();
    } catch (_) {
      // Fall back to the last known state; the ID screen reports any error.
    }
    if (!mounted) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => idStepFor(state, widget.flow)));
  }

  /// The selfie is the last automated check, so a passed one has sent the
  /// verification for review. An attempt started before the mobile number
  /// came first verifies the number now instead.
  void _continueAfterSelfie() {
    final state = _latest ?? widget.state;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => screenForCurrentStep(state, widget.flow) ?? VerificationResultScreen(state: state),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final passed = result != null && result.canContinue;
    final selfie = _selfie;

    Widget? bottom;
    if (_submitting) {
      bottom = null;
    } else if (passed) {
      bottom = VerificationPrimaryButton(
        key: const ValueKey('continue_after_selfie'),
        label: 'Continue',
        icon: Icons.arrow_forward_rounded,
        onPressed: _continueAfterSelfie,
      );
    } else if (_needsNewIdPhoto) {
      bottom = VerificationPrimaryButton(
        key: const ValueKey('retake_id_photo'),
        label: 'Take a new photo of my ID',
        icon: Icons.badge_outlined,
        onPressed: _retakeIdPhoto,
      );
    } else if (selfie != null) {
      bottom = VerificationPrimaryButton(
        key: const ValueKey('submit_selfie'),
        label: 'Check my selfie',
        icon: Icons.upload_rounded,
        onPressed: _submit,
      );
    }

    return VerificationScaffold(
      title: 'Take a selfie',
      step: 2,
      bottom: bottom,
      child: _submitting
          ? VerificationProcessingView(
              title: 'Checking your selfie…',
              message: 'We are matching your face to your ID and checking that the photo is live.',
              progress: _progress,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (result != null) ...[
                  VerificationNotice(
                    key: const ValueKey('selfie_result'),
                    icon: passed ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                    title: passed ? 'Selfie matched' : 'Please try again',
                    message: result.message,
                    tone: passed ? NoticeTone.success : NoticeTone.error,
                  ),
                  const SizedBox(height: AppSpace.lg),
                ],
                if (_error != null) ...[
                  VerificationNotice(
                    key: const ValueKey('selfie_error'),
                    icon: Icons.error_outline_rounded,
                    title: _error!,
                    tone: NoticeTone.error,
                  ),
                  const SizedBox(height: AppSpace.lg),
                ],
                if (!passed && !_needsNewIdPhoto) ...[
                  Container(
                    padding: const EdgeInsets.all(AppSpace.lg),
                    decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppRadius.lg)),
                    child: Column(
                      children: const [
                        _Tip(icon: Icons.wb_sunny_outlined, text: 'Stand in a bright place, facing the light.'),
                        _Tip(icon: Icons.face_rounded, text: 'Look straight at the camera. Keep your whole face in view.'),
                        _Tip(icon: Icons.no_photography_outlined, text: 'Remove hats, sunglasses and masks.'),
                        _Tip(icon: Icons.person_outline_rounded, text: 'Only you should be in the photo.'),
                        _Tip(
                          icon: Icons.camera_front_outlined,
                          text: 'Take the selfie now. A photo of a photo or a screen will not pass.',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.lg),
                  if (selfie == null)
                    Container(
                      height: 220,
                      decoration: BoxDecoration(
                        color: AppColors.inputBackground,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.border, width: 2),
                      ),
                      child: Icon(Icons.face_rounded, size: 96, color: AppColors.secondaryText),
                    )
                  else
                    Center(
                      child: ClipOval(
                        child: Image.memory(
                          selfie.bytes,
                          key: const ValueKey('selfie_preview'),
                          width: 220,
                          height: 220,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (context, error, stack) => Container(
                            width: 220,
                            height: 220,
                            color: AppColors.inputBackground,
                            alignment: Alignment.center,
                            child: Text('Preview not available', style: TextStyle(color: AppColors.secondaryText)),
                          ),
                        ),
                      ),
                    ),
                  for (final warning in _warnings) ...[
                    const SizedBox(height: AppSpace.md),
                    VerificationNotice(icon: Icons.warning_amber_rounded, title: warning, tone: NoticeTone.warning),
                  ],
                  const SizedBox(height: AppSpace.lg),
                  if (selfie == null)
                    VerificationPrimaryButton(
                      key: const ValueKey('take_selfie'),
                      label: 'Take selfie',
                      icon: Icons.camera_front_rounded,
                      onPressed: _takeSelfie,
                    )
                  else
                    VerificationSecondaryButton(
                      key: const ValueKey('retake_selfie'),
                      label: 'Retake',
                      icon: Icons.refresh_rounded,
                      onPressed: _takeSelfie,
                    ),
                ],
              ],
            ),
    );
  }
}

class _Tip extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Tip({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: AppColors.primaryGreen),
          const SizedBox(width: AppSpace.md),
          Expanded(child: Text(text, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, height: 1.35))),
        ],
      ),
    );
  }
}
