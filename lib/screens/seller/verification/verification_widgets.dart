import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../services/seller_verification_service.dart';
import '../../../theme/app_colors.dart';
import '../../../utils/image_picking.dart';
import '../../../utils/image_quality.dart';
import 'id_capture_screen.dart';
import 'id_type_selection_screen.dart';
import 'mobile_verification_screen.dart';
import 'selfie_capture_screen.dart';

/// Opens the camera or gallery for a verification photo. [selfie] asks for
/// the front camera.
typedef VerificationPhotoPicker = Future<PickedImage?> Function(
  ImageSource source, {
  required bool selfie,
  void Function(String message)? onError,
});

/// The ID and selfie must stay legible, so they keep more resolution than a
/// product photo; the backend accepts up to 8MB.
Future<PickedImage?> pickVerificationPhoto(
  ImageSource source, {
  required bool selfie,
  void Function(String message)? onError,
}) {
  return AppImagePicker.pick(
    source: source,
    maxWidth: selfie ? 1280 : 2000,
    maxHeight: selfie ? 1280 : 2000,
    imageQuality: 90,
    maxBytes: 8 * 1024 * 1024,
    preferredCameraDevice: selfie ? CameraDevice.front : CameraDevice.rear,
    onError: onError,
  );
}

/// What every verification screen shares: the backend service, the photo
/// picker and the photo checks. Tests pass fakes for all three.
class VerificationFlow {
  final SellerVerificationService service;
  final VerificationPhotoPicker pickPhoto;
  final ImageQualityCheck checkQuality;

  const VerificationFlow({
    required this.service,
    this.pickPhoto = pickVerificationPhoto,
    this.checkQuality = ImageQualityChecker.check,
  });

  factory VerificationFlow.standard() => VerificationFlow(service: SellerVerificationService.instance);
}

/// The screen for the step an in-progress verification is waiting on.
Widget? screenForCurrentStep(SellerVerificationState state, VerificationFlow flow) {
  switch (state.currentStep) {
    case SellerVerificationState.stepDocument:
      return IdTypeSelectionScreen(flow: flow, state: state);
    case SellerVerificationState.stepSelfie:
      return SelfieCaptureScreen(flow: flow, state: state);
    case SellerVerificationState.stepMobile:
      return MobileVerificationScreen(flow: flow, state: state);
    default:
      return null;
  }
}

/// Re-opens the ID photo step for the ID type the seller picked before.
Widget idStepFor(SellerVerificationState state, VerificationFlow flow) {
  final document = state.documentByCode(state.verification?.documentType);
  return document != null
      ? IdCaptureScreen(flow: flow, state: state, document: document)
      : IdTypeSelectionScreen(flow: flow, state: state);
}

/// Page frame shared by the verification screens: the seller-profile header
/// style, a readable width, and a scrolling body.
class VerificationScaffold extends StatelessWidget {
  final String title;
  final Widget child;
  final int? step;
  final Widget? bottom;

  const VerificationScaffold({super.key, required this.title, required this.child, this.step, this.bottom});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      Expanded(
                        child: Text(
                          title,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.primaryGreen),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                ),
                if (step != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: VerificationStepIndicator(current: step!),
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: child,
                  ),
                ),
                if (bottom != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: bottom,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Step 2 of 4" with the four step names, so older users always know how
/// much is left.
class VerificationStepIndicator extends StatelessWidget {
  final int current;

  const VerificationStepIndicator({super.key, required this.current});

  static const _labels = ['ID', 'Selfie', 'Mobile', 'Review'];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Step $current of ${_labels.length}',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.secondaryText),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 0; i < _labels.length; i++) ...[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: i < current ? AppColors.primaryGreen : AppColors.border,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _labels[i],
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: i + 1 == current ? FontWeight.w700 : FontWeight.w500,
                        color: i < current ? AppColors.primaryGreen : AppColors.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
              if (i < _labels.length - 1) const SizedBox(width: 6),
            ],
          ],
        ),
      ],
    );
  }
}

/// The app's large green action button.
class VerificationPrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  const VerificationPrimaryButton({super.key, required this.label, this.icon, this.onPressed});

  @override
  Widget build(BuildContext context) {
    final style = ElevatedButton.styleFrom(
      backgroundColor: AppColors.primaryGreen,
      foregroundColor: AppColors.onPrimary,
      disabledBackgroundColor: AppColors.border,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    );
    final text = Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold));
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: icon == null
          ? ElevatedButton(onPressed: onPressed, style: style, child: text)
          : ElevatedButton.icon(onPressed: onPressed, style: style, icon: Icon(icon), label: text),
    );
  }
}

class VerificationSecondaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  const VerificationSecondaryButton({super.key, required this.label, this.icon, this.onPressed});

  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(
      foregroundColor: AppColors.primaryGreen,
      side: BorderSide(color: AppColors.primaryGreen, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
    );
    final text = Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold));
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: icon == null
          ? OutlinedButton(onPressed: onPressed, style: style, child: text)
          : OutlinedButton.icon(onPressed: onPressed, style: style, icon: Icon(icon), label: text),
    );
  }
}

enum NoticeTone { info, success, warning, error }

/// A tinted message box: an icon, a short title and one or two sentences.
class VerificationNotice extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final NoticeTone tone;

  const VerificationNotice({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.tone = NoticeTone.info,
  });

  @override
  Widget build(BuildContext context) {
    final (Color fg, Color bg) = switch (tone) {
      NoticeTone.success => (AppColors.success, AppColors.successSoft),
      NoticeTone.warning => (AppColors.warning, AppColors.warningSoft),
      NoticeTone.error => (AppColors.error, AppColors.errorSoft),
      NoticeTone.info => (AppColors.primaryGreen, AppColors.elevatedSurface),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: fg, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.primaryText)),
                if (message != null && message!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(message!, style: TextStyle(fontSize: 15, color: AppColors.primaryText, height: 1.4)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown while a photo uploads and is checked, or while the verification is
/// submitted: what is happening, and real upload progress when known.
class VerificationProcessingView extends StatelessWidget {
  final String title;
  final String message;
  final double? progress;

  const VerificationProcessingView({super.key, required this.title, required this.message, this.progress});

  @override
  Widget build(BuildContext context) {
    final uploading = progress != null && progress! > 0 && progress! < 0.9;
    return Container(
      key: const ValueKey('verification_processing'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14)),
      child: Column(
        children: [
          SizedBox(
            width: 56,
            height: 56,
            child: CircularProgressIndicator(strokeWidth: 4, color: AppColors.primaryGreen),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold, color: AppColors.primaryText),
          ),
          const SizedBox(height: 8),
          Text(
            uploading ? 'Uploading your photo… ${(progress! * 100).round()}%' : message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: AppColors.secondaryText, height: 1.4),
          ),
          if (progress != null) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: uploading ? progress : null,
                minHeight: 6,
                color: AppColors.primaryGreen,
                backgroundColor: AppColors.border,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            'Please keep the app open. This can take up to a minute.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText),
          ),
        ],
      ),
    );
  }
}

/// One line of a checklist: a big tick or an empty circle, and a label.
class VerificationCheckRow extends StatelessWidget {
  final bool done;
  final String label;
  final String? note;

  const VerificationCheckRow({super.key, required this.done, required this.label, this.note});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
            color: done ? AppColors.success : AppColors.secondaryText,
            size: 24,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: done ? AppColors.primaryText : AppColors.secondaryText,
                  ),
                ),
                if (note != null) ...[
                  const SizedBox(height: 2),
                  Text(note!, style: TextStyle(fontSize: 13.5, color: AppColors.secondaryText, height: 1.35)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The automated checks and the admin decision, kept apart: a verified mobile
/// number is not proof of who owns the ID.
class VerificationChecklist extends StatelessWidget {
  final SellerVerificationState state;

  const VerificationChecklist({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final record = state.verification;
    final mobileNote = record != null && record.mobileVerified && record.mobileNumberMasked.isNotEmpty
        ? '${record.mobileNumberMasked}. This shows you can receive texts on this number; '
            'it does not prove who owns the ID.'
        : null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14)),
      child: Column(
        children: [
          VerificationCheckRow(done: _documentDone(record), label: 'Government ID checked'),
          VerificationCheckRow(
            done: record?.faceMatchVerified == true && record?.livenessVerified == true,
            label: 'Selfie matches your ID',
          ),
          VerificationCheckRow(done: record?.mobileVerified == true, label: 'Mobile number verified', note: mobileNote),
          VerificationCheckRow(
            done: state.isApproved,
            label: 'Government ID owner confirmed',
            note: state.isApproved ? null : 'Confirmed by a BagsakAni admin after reviewing your checks.',
          ),
        ],
      ),
    );
  }

  static bool _documentDone(VerificationRecord? record) {
    if (record == null) return false;
    // A document the provider passed or sent to review moved the seller on.
    return record.currentStep != SellerVerificationState.stepDocument &&
        (record.documentOutcome == 'PASSED' || record.documentOutcome == 'REVIEW');
  }
}
