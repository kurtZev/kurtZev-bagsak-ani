import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../reviews/my_reviews_screen.dart';
import '../chekout/select_address_screen.dart';
import '../seller/become_a_seller_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../seller/seller_application_status_screen.dart';
import '../seller/seller_registration_screen.dart';
import 'buyer_subscription_screen.dart';
import 'settings_screen.dart';
import '../support/help_center_screen.dart';
import '../auth/logout_confirmation_screen.dart';
import '../../services/auth_provider.dart';
import '../../utils/image_picking.dart';
import '../../widgets/app_avatar.dart';
import '../../widgets/top_nav_actions.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

// ============================================================
// PROFILE DATA
// ============================================================

class ProfileData {
  String fullName;
  String username;
  String email;
  String phone;
  String dob;

  ProfileData({
    required this.fullName,
    required this.username,
    required this.email,
    required this.phone,
    required this.dob,
  });
}

// ============================================================
// PROFILE SCREEN
// ============================================================

class ProfileScreen extends StatefulWidget {
  /// The app's bottom navigation, passed in when Profile is shown as a Home
  /// tab so every buyer tab shares one bar.
  final Widget? bottomBar;

  const ProfileScreen({super.key, this.bottomBar});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool isEditing = false;
  bool isLoading = true;

  ProfileData profileData = ProfileData(
    fullName: '',
    username: '',
    email: '',
    phone: '',
    dob: '',
  );

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  // ============================================================
  // LOAD PROFILE
  // ============================================================

  Future<void> _loadProfile() async {
    if (!mounted) return;

    final auth = context.read<AuthProvider>();
    if (auth.currentUser != null) {
      final user = auth.currentUser!;
      profileData = ProfileData(
        fullName: user['name']?.toString() ?? '',
        username: user['email']?.toString().split('@').first ?? '',
        email: user['email']?.toString() ?? '',
        phone: user['phone']?.toString() ?? '',
        dob: '',
      );
    }

    setState(() {
      isLoading = false;
    });
  }

  // ============================================================
  // SAVE PROFILE
  // ============================================================

  Future<void> _saveProfile(ProfileData updated) async {
    if (!mounted) return;

    setState(() {
      profileData = updated;
      isEditing = false;
    });

    ScaffoldMessenger.of(context).showAppSnackBar(
      const SnackBar(content: Text('Profile saved')),
    );
  }

  // ============================================================
  // OPEN BECOME A SELLER
  // ============================================================

  void _openBecomeASeller() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const BecomeASellerScreen()),
    );
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {

    // ==========================================================
    // LOADING
    // ==========================================================

    if (isLoading) {
      return Scaffold(
        backgroundColor: AppColors.primaryBackground,
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 750),
              child: const SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 24),
                child: SkeletonProfile(),
              ),
            ),
          ),
        ),
      );
    }

    // ==========================================================
    // EDIT PROFILE
    // ==========================================================

    if (isEditing) {
      return _EditProfileView(
        profile: profileData,
        onBack: () {
          setState(() {
            isEditing = false;
          });
        },
        onSave: _saveProfile,
      );
    }

    // ==========================================================
    // PROFILE STATUS
    // ==========================================================

    final auth = context.watch<AuthProvider>();

    final String displayName = auth.displayName.isNotEmpty
        ? auth.displayName
        : profileData.fullName.trim();

    final String displayEmail = auth.email.isNotEmpty
        ? auth.email
        : profileData.email.trim();

    // ==========================================================
    // MAIN PROFILE
    // ==========================================================

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,

      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              // Fades in over the loading skeleton / previous tab.
              child: Entrance(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 750),

                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),

                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),

                    child: Column(
                      children: [
                        // =================================================
                        // HEADER
                        // =================================================
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'My Account',
                                style: TextStyle(
                                  color: AppColors.primaryGreen,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            SizedBox(width: 8),
                            TopNavActions(),
                          ],
                        ),

                        const SizedBox(height: 16),

                        // =================================================
                        // PROFILE IMAGE, NAME AND EMAIL
                        // =================================================
                        // Shows this account's own picture, or the BagSakAni
                        // blank avatar when it has none. Never the app logo,
                        // an asset photo, or anyone else's image.
                        CircleAvatar(
                          radius: 46,
                          backgroundColor: AppColors.elevatedSurface,
                          child: UserAvatar(
                            imageUrl: auth.profileImageUrl,
                            radius: 40,
                            background: AppColors.elevatedSurface,
                            foreground: AppColors.primaryGreen,
                          ),
                        ),

                        const SizedBox(height: 12),

                        if (displayName.isNotEmpty)
                          Text(
                            displayName,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.primaryText,
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                            ),
                          ),

                        if (displayEmail.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            displayEmail,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.secondaryText, fontSize: 15),
                          ),
                        ],

                        const SizedBox(height: 14),

                        // =================================================
                        // EDIT PROFILE BUTTON
                        // =================================================
                        OutlinedButton.icon(
                          onPressed: () {
                            setState(() {
                              isEditing = true;
                            });
                          },
                          icon: const Icon(Icons.edit_outlined, size: 22),
                          label: const Text('Edit profile'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                          ),
                        ),

                        const SizedBox(height: 20),

                        // =================================================
                        // SELLER MODE / APPLICATION / BECOME A SELLER
                        // =================================================
                        if (auth.isSellerApproved)
                          _SellerStatusBanner(
                            icon: Icons.storefront_rounded,
                            title: auth.shopName.isNotEmpty ? auth.shopName : 'Your shop',
                            titleColor: AppColors.onPrimary,
                            background: AppColors.primaryGreen,
                            buttonLabel: 'Seller Mode',
                            buttonBackground: AppColors.surface,
                            buttonForeground: AppColors.primaryGreen,
                            onPressed: () async {
                              await auth.switchMode('seller');
                              if (context.mounted) {
                                Navigator.pushReplacement(
                                  context,
                                  FadeScalePageRoute(builder: (_) => const SellerDashboardScreen()),
                                );
                              }
                            },
                          )
                        else if (auth.isSellerPending)
                          _SellerStatusBanner(
                            icon: Icons.hourglass_top_rounded,
                            title: 'Seller approval pending',
                            titleColor: AppColors.warning,
                            background: AppColors.warningSoft,
                            borderColor: AppColors.warning,
                            buttonLabel: 'View',
                            buttonBackground: AppColors.warning,
                            buttonForeground: AppColors.onStatus,
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const SellerApplicationStatusScreen(),
                                ),
                              );
                            },
                          )
                        else if (auth.isSellerRejected)
                          _SellerStatusBanner(
                            icon: Icons.error_outline_rounded,
                            title: 'Seller application not approved',
                            titleColor: AppColors.error,
                            background: AppColors.errorSoft,
                            borderColor: AppColors.error,
                            buttonLabel: 'Apply again',
                            buttonBackground: AppColors.error,
                            buttonForeground: AppColors.onStatus,
                            onPressed: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const SellerRegistrationScreen(),
                                ),
                              );
                            },
                          )
                        else
                          _ProfileMenuItem(
                            icon: Icons.storefront_outlined,
                            label: 'Become a Seller',
                            onTap: _openBecomeASeller,
                          ),

                        // =================================================
                        // MENU — Orders and Chat live in the bottom bar.
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.location_on_outlined,
                          label: 'My Addresses',
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SelectAddressScreen(),
                              ),
                            );
                          },
                        ),

                        _ProfileMenuItem(
                          icon: Icons.star_outline_rounded,
                          label: 'My Reviews',
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const MyReviewsScreen(),
                              ),
                            );
                          },
                        ),

                        _ProfileMenuItem(
                          icon: Icons.workspace_premium_outlined,
                          label: 'Subscription',
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const BuyerSubscriptionScreen(),
                              ),
                            );
                          },
                        ),

                        _ProfileMenuItem(
                          icon: Icons.help_outline,
                          label: 'Help',
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const HelpCenterScreen(),
                              ),
                            );
                          },
                        ),

                        _ProfileMenuItem(
                          icon: Icons.settings_outlined,
                          label: 'Settings',
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SettingsScreen(),
                              ),
                            );
                          },
                        ),

                        _ProfileMenuItem(
                          icon: Icons.logout,
                          label: 'Log out',
                          labelColor: AppColors.error,
                          iconColor: AppColors.error,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const LogoutConfirmationScreen(),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              ),
            ),

            // The app's shared bottom bar, when shown as a Home tab.
            ?widget.bottomBar,
          ],
        ),
      ),
    );
  }
}

// ============================================================
// SELLER STATUS BANNER
// ============================================================

/// One-line seller status with a single action, matching the banner on Home.
class _SellerStatusBanner extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color titleColor;
  final Color background;
  final Color? borderColor;
  final String buttonLabel;
  final Color buttonBackground;
  final Color buttonForeground;
  final VoidCallback onPressed;

  const _SellerStatusBanner({
    required this.icon,
    required this.title,
    required this.titleColor,
    required this.background,
    this.borderColor,
    required this.buttonLabel,
    required this.buttonBackground,
    required this.buttonForeground,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: Row(
        children: [
          Icon(icon, color: titleColor, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: titleColor,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ),
          const SizedBox(width: 8),
          PressScale(child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: buttonBackground,
              foregroundColor: buttonForeground,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              minimumSize: const Size(48, 44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(
              buttonLabel,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          )),
        ],
      ),
    );
  }
}

// ============================================================
// PROFILE MENU ITEM
// ============================================================

class _ProfileMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? labelColor;
  final Color? iconColor;
  final VoidCallback onTap;

  const _ProfileMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.labelColor,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {

    return Material(
      color: Colors.transparent,

      child: InkWell(
        onTap: onTap,

        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),

          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),

          child: Row(
            children: [
              // ICON
              Icon(icon, color: iconColor ?? AppColors.primaryGreen, size: 26),

              const SizedBox(width: 14),

              // LABEL
              Expanded(
                child: Text(
                  label,

                  style: TextStyle(
                    color: labelColor ?? AppColors.primaryText,

                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),

              // CHEVRON
              Icon(
                Icons.chevron_right,
                color: labelColor ?? AppColors.primaryGreen,
                size: 26,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// EDIT PROFILE
// ============================================================

class _EditProfileView extends StatefulWidget {
  final VoidCallback onBack;
  final ProfileData profile;
  final Future<void> Function(ProfileData) onSave;

  const _EditProfileView({
    required this.onBack,
    required this.profile,
    required this.onSave,
  });

  @override
  State<_EditProfileView> createState() => _EditProfileViewState();
}

class _EditProfileViewState extends State<_EditProfileView> {
  late final TextEditingController fullNameController;
  late final TextEditingController usernameController;
  late final TextEditingController emailController;
  late final TextEditingController phoneController;
  late final TextEditingController dobController;

  bool isSaving = false;

  /// Preview of a photo the user just picked, held only until the upload
  /// confirms. Always starts null so this screen can never inherit an image
  /// from a previous session, another screen or another user.
  Uint8List? _pendingPhotoBytes;
  bool _isPhotoBusy = false;

  @override
  void initState() {
    super.initState();

    fullNameController = TextEditingController(text: widget.profile.fullName);

    usernameController = TextEditingController(text: widget.profile.username);

    emailController = TextEditingController(text: widget.profile.email);

    phoneController = TextEditingController(text: widget.profile.phone);

    dobController = TextEditingController(text: widget.profile.dob);
  }

  @override
  void dispose() {
    fullNameController.dispose();
    usernameController.dispose();
    emailController.dispose();
    phoneController.dispose();
    dobController.dispose();

    super.dispose();
  }

  // ============================================================
  // PROFILE PHOTO
  // ============================================================

  void _showPhotoMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : null,
      ),
    );
  }

  Future<void> _showPhotoOptions() async {
    if (_isPhotoBusy) return;

    final auth = context.read<AuthProvider>();
    final bool hasPhoto = auth.hasProfileImage || _pendingPhotoBytes != null;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 16, bottom: 4),
              child: Text(
                'Profile photo',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
            ),
            ListTile(
              leading: Icon(Icons.photo_camera_outlined, color: AppColors.primaryGreen),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickProfilePhoto(ImageSource.camera);
              },
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
              title: const Text('Choose from gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickProfilePhoto(ImageSource.gallery);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading: Icon(Icons.delete_outline, color: AppColors.error),
                title: Text(
                  'Remove photo',
                  style: TextStyle(color: AppColors.error),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _removeProfilePhoto();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _pickProfilePhoto(ImageSource source) async {
    final picked = await AppImagePicker.pick(
      source: source,
      onError: (msg) => _showPhotoMessage(msg, isError: true),
    );

    // Cancelled, denied or unreadable: the current photo stays exactly as it
    // is. Nothing is substituted.
    if (picked == null || !mounted) return;

    setState(() {
      _pendingPhotoBytes = picked.bytes;
      _isPhotoBusy = true;
    });

    try {
      await context.read<AuthProvider>().updateProfileImage(
            bytes: picked.bytes,
            filename: picked.filename,
          );
      if (!mounted) return;
      setState(() {
        _pendingPhotoBytes = null; // the stored photo is now the source of truth
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Profile photo updated.');
    } catch (e) {
      if (!mounted) return;
      // Upload failed — drop the preview so the screen falls back to whatever
      // the account actually has (an existing photo, or the blank avatar).
      setState(() {
        _pendingPhotoBytes = null;
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Could not upload your photo. Please try again.', isError: true);
    }
  }

  Future<void> _removeProfilePhoto() async {
    setState(() => _isPhotoBusy = true);
    try {
      await context.read<AuthProvider>().removeProfileImage();
      if (!mounted) return;
      setState(() {
        _pendingPhotoBytes = null;
        _isPhotoBusy = false;
      });
      _showPhotoMessage('Profile photo removed.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isPhotoBusy = false);
      _showPhotoMessage('Could not remove your photo. Please try again.', isError: true);
    }
  }

  // ============================================================
  // SAVE PROFILE
  // ============================================================

  Future<void> _handleSave() async {
    final updated = ProfileData(
      fullName: fullNameController.text.trim(),

      username: usernameController.text.trim(),

      email: emailController.text.trim(),

      phone: phoneController.text.trim(),

      dob: dobController.text.trim(),
    );

    // VALIDATION
    if (updated.fullName.isEmpty ||
        updated.username.isEmpty ||
        updated.email.isEmpty ||
        updated.phone.isEmpty ||
        updated.dob.isEmpty) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        const SnackBar(content: Text('Please fill in every field.')),
      );

      return;
    }

    setState(() {
      isSaving = true;
    });

    await widget.onSave(updated);

    if (mounted) {
      setState(() {
        isSaving = false;
      });
    }
  }

  // ============================================================
  // BUILD EDIT PROFILE
  // ============================================================

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),

            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),

              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),

              child: Column(
                children: [
                  // ==================================================
                  // HEADER
                  // ==================================================
                  Row(
                    children: [
                      IconButton(
                        onPressed: isSaving ? null : widget.onBack,
                        tooltip: 'Back',
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                      ),

                      const SizedBox(width: 4),

                      Expanded(
                        child: Text(
                          'Edit profile',

                          style: TextStyle(
                            color: AppColors.primaryGreen,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 14),

                  // ==================================================
                  // PROFILE PHOTO
                  // ==================================================
                  // Live preview: a just-picked photo, else the stored one,
                  // else the BagSakAni blank avatar. Tapping opens camera /
                  // gallery / remove.
                  GestureDetector(
                    onTap: _isPhotoBusy ? null : _showPhotoOptions,

                    child: Stack(
                      alignment: Alignment.bottomRight,

                      children: [
                        CircleAvatar(
                          radius: 40,

                          backgroundColor: AppColors.elevatedSurface,

                          child: _isPhotoBusy && _pendingPhotoBytes == null
                              ? SizedBox(
                                  width: 26,
                                  height: 26,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: AppColors.primaryGreen,
                                  ),
                                )
                              : UserAvatar(
                                  pendingBytes: _pendingPhotoBytes,
                                  imageUrl: context.watch<AuthProvider>().profileImageUrl,
                                  radius: 34,
                                  background: AppColors.elevatedSurface,
                                  foreground: AppColors.primaryGreen,
                                ),
                        ),

                        Container(
                          width: 36,
                          height: 36,

                          decoration: BoxDecoration(
                            color: AppColors.primaryGreen,
                            shape: BoxShape.circle,
                          ),

                          child: _isPhotoBusy
                              ? Padding(
                                  padding: EdgeInsets.all(7),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.onPrimary,
                                  ),
                                )
                              : Icon(
                                  Icons.camera_alt,
                                  color: AppColors.onPrimary,
                                  size: 20,
                                ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // ==================================================
                  // FULL NAME
                  // ==================================================
                  _buildField(
                    label: 'Full Name',
                    controller: fullNameController,
                  ),

                  // ==================================================
                  // USERNAME
                  // ==================================================
                  _buildField(
                    label: 'Username',
                    controller: usernameController,
                  ),

                  // ==================================================
                  // EMAIL
                  // ==================================================
                  _buildField(
                    label: 'Email',
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                  ),

                  // ==================================================
                  // PHONE
                  // ==================================================
                  _buildField(
                    label: 'Phone Number',
                    controller: phoneController,
                    keyboardType: TextInputType.phone,
                  ),

                  // ==================================================
                  // DATE OF BIRTH
                  // ==================================================
                  GestureDetector(
                    onTap: () async {
                      final currentDate =
                          DateTime.tryParse(dobController.text) ??
                          DateTime(2000, 1, 1);

                      final picked = await showDatePicker(
                        context: context,

                        initialDate: currentDate,

                        firstDate: DateTime(1900),

                        lastDate: DateTime.now(),
                      );

                      if (picked != null) {
                        dobController.text = picked
                            .toIso8601String()
                            .split('T')
                            .first;
                      }
                    },

                    child: AbsorbPointer(
                      child: _buildField(
                        label: 'Date of Birth',
                        controller: dobController,
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  // ==================================================
                  // SAVE BUTTON
                  // ==================================================
                  SizedBox(
                    width: double.infinity,
                    height: 54,

                    child: ElevatedButton(
                      onPressed: isSaving ? null : _handleSave,

                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryGreen,

                        foregroundColor: AppColors.onPrimary,

                        elevation: 0,

                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),

                      child: isSaving
                          ? SizedBox(
                              width: 20,
                              height: 20,

                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.onPrimary,
                              ),
                            )
                          : const Text(
                              'Save',

                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // TEXT FIELD
  // ============================================================

  Widget _buildField({
    required String label,
    required TextEditingController controller,
    TextInputType keyboardType = TextInputType.text,
  }) {

    return Container(
      width: double.infinity,

      margin: const EdgeInsets.only(bottom: 14),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,

        children: [
          Text(
            label,

            style: TextStyle(
              color: AppColors.primaryText,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),

          const SizedBox(height: 6),

          TextField(
            controller: controller,

            keyboardType: keyboardType,

            style: TextStyle(color: AppColors.primaryText, fontSize: 16),

            decoration: InputDecoration(
              filled: true,

              fillColor: AppColors.inputBackground,

              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 13,
              ),

              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),

                borderSide: BorderSide(color: AppColors.border),
              ),

              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),

                borderSide: BorderSide(color: AppColors.border),
              ),

              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),

                borderSide: BorderSide(color: AppColors.primaryGreen),
              ),

              hintText: label,

              hintStyle: TextStyle(color: AppColors.secondaryText),
            ),
          ),
        ],
      ),
    );
  }
}
