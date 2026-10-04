import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/seller.dart' show maxShopBioLength;
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../utils/image_picking.dart';
import '../../widgets/app_avatar.dart';
import 'seller_profile_screen.dart' show SellerProfile;
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// ---------------------------------------------------------------------------
/// EDIT PROFILE SCREEN
/// Receives the current SellerProfile, lets the seller edit it, and:
///  - "Save Changes" validates the form, updates backend via AuthProvider,
///    and pops with the updated profile.
///  - "Cancel" pops with null — nothing is changed on the profile screen.
/// ---------------------------------------------------------------------------
class SellerEditProfileScreen extends StatefulWidget {
  final SellerProfile profile;

  const SellerEditProfileScreen({super.key, required this.profile});

  @override
  State<SellerEditProfileScreen> createState() =>
      _SellerEditProfileScreenState();
}

class _SellerEditProfileScreenState extends State<SellerEditProfileScreen> {
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _nameController;
  late TextEditingController _emailController;
  late TextEditingController _phoneController;
  late TextEditingController _locationController;
  late TextEditingController _aboutController;
  late String _photoUrl;
  bool _isSaving = false;

  /// A photo the seller picked in this session, held only until it uploads.
  /// Starts null so the screen never inherits an image from anywhere else.
  Uint8List? _pendingPhotoBytes;
  bool _isPhotoBusy = false;

  @override
  void initState() {
    super.initState();
    final p = widget.profile;
    _nameController = TextEditingController(text: p.name);
    _emailController = TextEditingController(text: p.email);
    _phoneController = TextEditingController(text: p.phone);
    _locationController = TextEditingController(text: p.location);
    _aboutController = TextEditingController(text: p.about);
    _photoUrl = p.photoUrl;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _locationController.dispose();
    _aboutController.dispose();
    super.dispose();
  }

  void _showPhotoMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : null,
      ),
    );
  }

  Future<void> _changePhoto() async {
    if (_isPhotoBusy) return;

    final bool hasPhoto = _photoUrl.trim().isNotEmpty || _pendingPhotoBytes != null;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Take a Photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickPhoto(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from Gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickPhoto(ImageSource.gallery);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading: Icon(Icons.delete_outline, color: AppColors.error),
                title: Text(
                  'Remove Photo',
                  style: TextStyle(color: AppColors.error),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _removePhoto();
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickPhoto(ImageSource source) async {
    final picked = await AppImagePicker.pick(
      source: source,
      onError: (msg) => _showPhotoMessage(msg, isError: true),
    );

    // Cancelled / denied / unreadable: keep the current photo untouched.
    if (picked == null || !mounted) return;

    setState(() {
      _pendingPhotoBytes = picked.bytes;
      _isPhotoBusy = true;
    });

    try {
      // The store photo — Seller Mode must never replace the account's
      // personal (buyer) profile photo.
      await authProvider.updateShopImage(
        bytes: picked.bytes,
        filename: picked.filename,
      );
      if (!mounted) return;
      setState(() {
        _photoUrl = authProvider.shopImageUrl;
        _pendingPhotoBytes = null;
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Store photo updated.');
    } catch (_) {
      if (!mounted) return;
      // Upload failed — fall back to whatever the account really has.
      setState(() {
        _pendingPhotoBytes = null;
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Could not upload your photo. Please try again.', isError: true);
    }
  }

  Future<void> _removePhoto() async {
    setState(() => _isPhotoBusy = true);
    try {
      await authProvider.removeShopImage();
      if (!mounted) return;
      setState(() {
        _photoUrl = '';
        _pendingPhotoBytes = null;
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Store photo removed.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _isPhotoBusy = false);
      _showPhotoMessage('Could not remove your photo. Please try again.', isError: true);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final updated = widget.profile.copy()
      ..name = _nameController.text.trim()
      ..email = _emailController.text.trim()
      ..phone = _phoneController.text.trim()
      ..location = _locationController.text.trim()
      ..about = _aboutController.text.trim()
      ..photoUrl = _photoUrl;

    setState(() => _isSaving = true);
    try {
      await authProvider.updateSellerProfile({
        'shop_name': updated.name,
        'phone': updated.phone,
        'address': updated.location,
        'description': updated.about,
      });
    } catch (e) {
      debugPrint('Failed to update seller profile on backend: $e');
      if (!mounted) return;
      // Not saved: stay on the form so nothing typed is lost.
      setState(() => _isSaving = false);
      _showPhotoMessage(
        e is ApiException && e.message.trim().isNotEmpty
            ? e.message
            : 'Could not save your shop profile. Check your connection and try again.',
        isError: true,
      );
      return;
    }
    if (!mounted) return;
    setState(() => _isSaving = false);
    Navigator.pop(context, updated); // saved
  }

  void _cancel() {
    Navigator.pop(context); // discarded — pops with null
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.sm, AppSpace.lg, AppSpace.sm),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryText),
                    onPressed: _cancel,
                  ),
                  Expanded(
                    child: Text(
                      'Edit Profile',
                      textAlign: TextAlign.center,
                      style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),
            Expanded(
              child: Form(
                key: _formKey,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.lg),
                  child: Column(
                    children: [
                      GestureDetector(
                        onTap: _changePhoto,
                        child: Stack(
                          children: [
                            _isPhotoBusy && _pendingPhotoBytes == null
                                ? CircleAvatar(
                                    radius: 42,
                                    backgroundColor: AppColors.elevatedSurface,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: AppColors.primaryGreen,
                                    ),
                                  )
                                : UserAvatar(
                                    pendingBytes: _pendingPhotoBytes,
                                    imageUrl: _photoUrl,
                                    radius: 42,
                                  ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                padding: const EdgeInsets.all(AppSpace.xs),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryGreen,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppColors.surface,
                                    width: 2,
                                  ),
                                ),
                                child: Icon(
                                  Icons.camera_alt,
                                  size: 14,
                                  color: AppColors.onPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpace.sm),
                      GestureDetector(
                        onTap: _changePhoto,
                        child: Text(
                          'Change Photo',
                          style: TextStyle(
                            color: AppColors.primaryGreen,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpace.xl),

                      _formField(
                        label: 'Shop Name',
                        controller: _nameController,
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter your shop name'
                            : null,
                      ),
                      const SizedBox(height: AppSpace.lg),

                      _formField(
                        label: 'Email',
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        readOnly: true,
                        helperText:
                            'Your sign-in email. It cannot be changed here.',
                      ),
                      const SizedBox(height: AppSpace.lg),

                      _formField(
                        label: 'Phone Number',
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter phone number'
                            : null,
                      ),
                      const SizedBox(height: AppSpace.lg),

                      _formField(
                        label: 'Location / Farm Address',
                        controller: _locationController,
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter farm location'
                            : null,
                      ),
                      const SizedBox(height: AppSpace.lg),

                      // The shop bio. Optional on purpose: a seller may leave
                      // it blank or clear it, and buyers then simply see no
                      // bio. The hint is guidance only and is never saved.
                      _formField(
                        label: 'About Farm & Produce',
                        controller: _aboutController,
                        maxLines: 4,
                        maxLength: maxShopBioLength,
                        hintText: 'Add a short description of your shop.',
                      ),
                      const SizedBox(height: AppSpace.xl),

                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
                          ),
                          onPressed: _isSaving ? null : _save,
                          child: _isSaving
                              ? SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.onPrimary,
                                  ),
                                )
                              : Text(
                                  'Save Changes',
                                  style: TextStyle(color: AppColors.onPrimary, fontSize: AppTextSize.bodyLarge),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpace.lg),
              child: Column(
                children: [
                  const SizedBox(height: AppSpace.md),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
                        side: BorderSide(color: AppColors.primaryGreen),
                      ),
                      onPressed: _cancel,
                      child: Text(
                        'Cancel',
                        style: TextStyle(color: AppColors.primaryGreen, fontSize: AppTextSize.bodyLarge),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);
}

  Widget _formField({
    required String label,
    required TextEditingController controller,
    TextInputType? keyboardType,
    int maxLines = 1,
    int? maxLength,
    String? hintText,
    String? helperText,
    bool readOnly = false,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: AppTextSize.body),
        ),
        const SizedBox(height: AppSpace.sm),
        TextFormField(
          controller: controller,
          keyboardType: keyboardType,
          maxLines: maxLines,
          maxLength: maxLength,
          readOnly: readOnly,
          validator: validator,
          decoration: InputDecoration(
            filled: true,
            fillColor: AppColors.inputBackground,
            hintText: hintText,
            helperText: helperText,
            helperMaxLines: 2,
            hintStyle: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppSpace.md,
              vertical: AppSpace.md,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ],
    );
  }
}
