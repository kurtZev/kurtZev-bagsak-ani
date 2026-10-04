import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import '../../../utils/image_picking.dart';
import 'selfie_capture_screen.dart';
import 'verification_widgets.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Shortest side, in pixels, below which an ID photo cannot be read. The
/// backend refuses anything smaller too.
const int kMinIdPhotoSide = 600;

/// Step 1b: photograph the ID (front, and the back when the card has one),
/// preview it, and send it to BagsakAni for checking.
class IdCaptureScreen extends StatefulWidget {
  final VerificationFlow flow;
  final SellerVerificationState state;
  final SupportedIdDocument document;

  const IdCaptureScreen({super.key, required this.flow, required this.state, required this.document});

  @override
  State<IdCaptureScreen> createState() => _IdCaptureScreenState();
}

class _IdCaptureScreenState extends State<IdCaptureScreen> {
  PickedImage? _front;
  PickedImage? _back;
  List<String> _frontWarnings = const [];
  List<String> _backWarnings = const [];
  bool _cornersConfirmed = false;
  bool _submitting = false;
  double _progress = 0;
  String? _error;
  VerificationStepResult? _result;
  SellerVerificationState? _latest;

  Future<void> _capture({required bool front, required ImageSource source}) async {
    setState(() => _error = null);
    final picked = await widget.flow.pickPhoto(
      source,
      selfie: false,
      onError: (message) {
        if (mounted) setState(() => _error = message);
      },
    );
    if (picked == null || !mounted) return;

    final report = await widget.flow.checkQuality(picked.bytes, minShortSide: kMinIdPhotoSide);
    if (!mounted) return;
    if (!report.isUsable) {
      setState(() => _error = report.blocking.first);
      return;
    }
    setState(() {
      _result = null;
      _cornersConfirmed = false;
      if (front) {
        _front = picked;
        _frontWarnings = report.warnings;
      } else {
        _back = picked;
        _backWarnings = report.warnings;
      }
    });
  }

  Future<void> _submit() async {
    final front = _front;
    if (front == null || _submitting) return;
    setState(() {
      _submitting = true;
      _progress = 0;
      _error = null;
      _result = null;
    });
    try {
      final (state, result) = await widget.flow.service.submitDocument(
        documentType: widget.document.code,
        front: front,
        back: _back,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _result = result;
        _latest = state;
        if (!result.canContinue) {
          // The seller retakes; nothing from the failed photo is reused.
          _front = null;
          _back = null;
          _frontWarnings = const [];
          _backWarnings = const [];
          _cornersConfirmed = false;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = verificationErrorMessage(e);
      });
      final code = verificationErrorCode(e);
      if (code == 'UNDER_REVIEW' || code == 'ALREADY_VERIFIED' || code == 'NOT_STARTED' ||
          code == 'VERIFICATION_REJECTED') {
        Navigator.pop(context);
      }
    }
  }

  void _continueToSelfie() {
    final state = _latest ?? widget.state;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => SelfieCaptureScreen(flow: widget.flow, state: state)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final passed = result != null && result.canContinue;
    return VerificationScaffold(
      title: 'Photo of your ID',
      step: 1,
      bottom: _submitting
          ? null
          : passed
              ? VerificationPrimaryButton(
                  key: const ValueKey('continue_to_selfie'),
                  label: 'Continue to selfie',
                  icon: Icons.arrow_forward_rounded,
                  onPressed: _continueToSelfie,
                )
              : VerificationPrimaryButton(
                  key: const ValueKey('submit_id'),
                  label: 'Check my ID',
                  icon: Icons.upload_rounded,
                  onPressed: _front != null && _cornersConfirmed ? _submit : null,
                ),
      child: _submitting
          ? VerificationProcessingView(
              title: 'Checking your ID…',
              message: 'We are reading your ID and checking that it is genuine.',
              progress: _progress,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (result != null) ...[
                  VerificationNotice(
                    key: const ValueKey('id_result'),
                    icon: passed ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                    title: passed ? 'ID received' : 'Please try again',
                    message: result.message,
                    tone: passed ? NoticeTone.success : NoticeTone.error,
                  ),
                  const SizedBox(height: AppSpace.lg),
                ],
                if (_error != null) ...[
                  VerificationNotice(
                    key: const ValueKey('id_error'),
                    icon: Icons.error_outline_rounded,
                    title: _error!,
                    tone: NoticeTone.error,
                  ),
                  const SizedBox(height: AppSpace.lg),
                ],
                if (!passed) ...[
                  Text(
                    widget.document.label,
                    style: context.text.titleLarge,
                  ),
                  const SizedBox(height: AppSpace.sm),
                  const _Tips(tips: [
                    'Place the ID on a plain, dark surface.',
                    'Use good light. Avoid glare and shadows.',
                    'Fit the whole ID in the photo, with all four corners showing.',
                    'Use the real ID, not a photocopy or a screen.',
                  ]),
                  const SizedBox(height: AppSpace.lg),
                  _PhotoSlot(
                    keyPrefix: 'front',
                    title: 'Front of your ID',
                    photo: _front,
                    warnings: _frontWarnings,
                    onCamera: () => _capture(front: true, source: ImageSource.camera),
                    onGallery: () => _capture(front: true, source: ImageSource.gallery),
                  ),
                  if (widget.document.hasBack) ...[
                    const SizedBox(height: AppSpace.lg),
                    _PhotoSlot(
                      keyPrefix: 'back',
                      title: 'Back of your ID (optional)',
                      subtitle: 'Adding the back helps the check.',
                      photo: _back,
                      warnings: _backWarnings,
                      onCamera: () => _capture(front: false, source: ImageSource.camera),
                      onGallery: () => _capture(front: false, source: ImageSource.gallery),
                    ),
                  ],
                  if (_front != null) ...[
                    const SizedBox(height: AppSpace.md),
                    CheckboxListTile(
                      key: const ValueKey('corners_confirmed'),
                      value: _cornersConfirmed,
                      onChanged: (v) => setState(() => _cornersConfirmed = v ?? false),
                      activeColor: AppColors.primaryGreen,
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'All four corners of my ID are in the photo and the words are clear.',
                        style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, height: 1.35),
                      ),
                    ),
                  ],
                ],
              ],
            ),
    );
  }
}

class _Tips extends StatelessWidget {
  final List<String> tips;

  const _Tips({required this.tips});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Column(
        children: [
          for (final tip in tips)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_rounded, size: 20, color: AppColors.primaryGreen),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Text(tip, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryText, height: 1.35)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One side of the ID: take or choose a photo, then preview it with a
/// retake button and any quality hints.
class _PhotoSlot extends StatelessWidget {
  final String keyPrefix;
  final String title;
  final String? subtitle;
  final PickedImage? photo;
  final List<String> warnings;
  final VoidCallback onCamera;
  final VoidCallback onGallery;

  const _PhotoSlot({
    required this.keyPrefix,
    required this.title,
    this.subtitle,
    required this.photo,
    required this.warnings,
    required this.onCamera,
    required this.onGallery,
  });

  @override
  Widget build(BuildContext context) {
    final photo = this.photo;
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: photo != null ? AppColors.primaryGreen : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: context.text.titleMedium),
          if (subtitle != null) ...[
            const SizedBox(height: AppSpace.xxs),
            Text(subtitle!, style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText)),
          ],
          const SizedBox(height: AppSpace.md),
          if (photo == null) ...[
            AspectRatio(
              aspectRatio: 1.586, // an ID card's shape
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.inputBackground,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: AppColors.border, width: 2),
                ),
                child: Icon(Icons.badge_outlined, size: 56, color: AppColors.secondaryText),
              ),
            ),
            const SizedBox(height: AppSpace.md),
            VerificationPrimaryButton(
              key: ValueKey('${keyPrefix}_camera'),
              label: 'Take photo',
              icon: Icons.photo_camera_rounded,
              onPressed: onCamera,
            ),
            const SizedBox(height: AppSpace.sm),
            VerificationSecondaryButton(
              key: ValueKey('${keyPrefix}_gallery'),
              label: 'Choose from gallery',
              icon: Icons.photo_library_outlined,
              onPressed: onGallery,
            ),
          ] else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: Image.memory(
                photo.bytes,
                key: ValueKey('${keyPrefix}_preview'),
                height: 200,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (context, error, stack) => Container(
                  height: 120,
                  color: AppColors.inputBackground,
                  alignment: Alignment.center,
                  child: Text('Preview not available', style: TextStyle(color: AppColors.secondaryText)),
                ),
              ),
            ),
            for (final warning in warnings) ...[
              const SizedBox(height: AppSpace.sm),
              VerificationNotice(icon: Icons.warning_amber_rounded, title: warning, tone: NoticeTone.warning),
            ],
            const SizedBox(height: AppSpace.md),
            VerificationSecondaryButton(
              key: ValueKey('${keyPrefix}_retake'),
              label: 'Retake',
              icon: Icons.refresh_rounded,
              onPressed: onCamera,
            ),
          ],
        ],
      ),
    );
  }
}
