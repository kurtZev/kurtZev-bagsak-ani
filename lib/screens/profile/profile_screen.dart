import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../config/feature_flags.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../chekout/select_address_screen.dart';
import '../seller/become_a_seller_screen.dart';
import '../seller/seller_dashboard_screen.dart';
import '../seller/seller_application_status_screen.dart';
import '../seller/seller_registration_screen.dart';
import 'buyer_subscription_screen.dart';
import 'settings_screen.dart';
import 'women_member_screen.dart';
import '../support/help_center_screen.dart';
import '../auth/logout_confirmation_screen.dart';
import '../social/follow_list_screen.dart';
import '../../models/follow.dart';
import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import '../../services/follow_service.dart';
import '../../utils/image_picking.dart';
import '../../utils/ph_mobile.dart';
import '../../widgets/app_avatar.dart';
import '../../widgets/follow_widgets.dart';
import '../../widgets/top_nav_actions.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
import '../../widgets/app_back_button.dart';
import '../seller/seller_navigation.dart';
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

  /// Told when the Edit profile view opens or closes, so the screen hosting
  /// this one (Home) leaves the system Back button to it while editing.
  final ValueChanged<bool>? onEditingChanged;

  const ProfileScreen({super.key, this.bottomBar, this.onEditingChanged});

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

  /// This account's follow figures, as the backend counted them. Null until
  /// they arrive (or when they could not be loaded) — shown as an em dash.
  int? _followersCount;
  int? _followingCount;

  @override
  void initState() {
    super.initState();
    _loadProfile();
    _loadFollowCounts();
  }

  Future<void> _loadFollowCounts() async {
    final userId = context.read<AuthProvider>().userId;
    if (userId == null) return;
    try {
      final state = await followService.status(userId);
      if (!mounted) return;
      setState(() {
        _followersCount = state.followersCount;
        _followingCount = state.followingCount;
      });
    } catch (_) {
      // Offline or server error: the figures stay unknown rather than 0.
    }
  }

  Future<void> _openFollowList(FollowListKind kind) async {
    final auth = context.read<AuthProvider>();
    final userId = auth.userId;
    if (userId == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FollowListScreen(userId: userId, kind: kind),
      ),
    );
    if (mounted) await _loadFollowCounts();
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

    try {
      await context.read<AuthProvider>().updateAccountProfile(
            name: updated.fullName,
            phone: updated.phone,
          );
    } catch (e) {
      if (!mounted) return;
      // Stay on the form so nothing typed is lost.
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(
            e is ApiException && e.message.trim().isNotEmpty
                ? e.message
                : l10n.couldNotSaveYourProfileCheck,
          ),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    if (!mounted) return;
    setState(() {
      profileData = updated;
      isEditing = false;
    });
    widget.onEditingChanged?.call(false);

    ScaffoldMessenger.of(context).showAppSnackBar(
      SnackBar(content: Text(l10n.profileSaved)),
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
                padding: EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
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
      void closeEditor() {
        setState(() => isEditing = false);
        widget.onEditingChanged?.call(false);
      }

      // System Back closes the editor, like its back arrow, instead of
      // leaving the app.
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) closeEditor();
        },
        child: _EditProfileView(
          profile: profileData,
          onBack: closeEditor,
          onSave: _saveProfile,
        ),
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

                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),

                    child: Column(
                      children: [
                        // =================================================
                        // HEADER
                        // =================================================
                        Row(
                          children: [
                            if (widget.bottomBar == null) ...[
                              const AppBackButton(),
                              const SizedBox(width: AppSpace.xs),
                            ],
                            Expanded(
                              child: Text(
                                l10n.myAccount,
                                style: TextStyle(
                                  color: AppColors.primaryGreen,
                                  fontSize: AppTextSize.headline,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            SizedBox(width: AppSpace.sm),
                            TopNavActions(),
                          ],
                        ),

                        SizedBox(height: AppSpace.lg),

                        // =================================================
                        // PROFILE IMAGE, NAME AND EMAIL
                        // =================================================
                        // Shows this account's own picture, or the BagsakAni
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

                        SizedBox(height: AppSpace.md),

                        if (displayName.isNotEmpty)
                          Text(
                            displayName,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.primaryText,
                              fontSize: AppTextSize.headline,
                              fontWeight: FontWeight.w700,
                            ),
                          ),

                        if (displayEmail.isNotEmpty) ...[
                          SizedBox(height: AppSpace.xxs),
                          Text(
                            displayEmail,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                          ),
                        ],

                        SizedBox(height: AppSpace.lg),

                        // =================================================
                        // FOLLOWERS / FOLLOWING
                        // =================================================
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 360),
                          child: FollowStats(
                            following: _followingCount,
                            followers: _followersCount,
                            onFollowingTap: () => _openFollowList(FollowListKind.following),
                            onFollowersTap: () => _openFollowList(FollowListKind.followers),
                          ),
                        ),

                        SizedBox(height: AppSpace.lg),

                        // =================================================
                        // EDIT PROFILE BUTTON
                        // =================================================
                        OutlinedButton.icon(
                          onPressed: () {
                            setState(() {
                              isEditing = true;
                            });
                            widget.onEditingChanged?.call(true);
                          },
                          icon: const Icon(Icons.edit_outlined, size: 22),
                          label: Text(l10n.editProfile),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
                          ),
                        ),

                        SizedBox(height: AppSpace.xl),

                        // =================================================
                        // SELLER MODE / APPLICATION / BECOME A SELLER
                        // =================================================
                        if (auth.isSellerApproved)
                          _SellerStatusBanner(
                            icon: Icons.storefront_rounded,
                            title: auth.shopName.isNotEmpty ? auth.shopName : l10n.yourShop,
                            titleColor: AppColors.onPrimary,
                            background: AppColors.primaryGreen,
                            buttonLabel: l10n.sellerMode,
                            buttonBackground: AppColors.surface,
                            buttonForeground: AppColors.primaryGreen,
                            onPressed: () async {
                              await auth.switchMode('seller');
                              if (context.mounted) {
                                Navigator.pushReplacement(
                                  context,
                                  FadeScalePageRoute(
                    settings: const RouteSettings(name: kSellerDashboardRoute),
                    builder: (_) => const SellerDashboardScreen()),
                                );
                              }
                            },
                          )
                        else if (auth.isSellerPending)
                          _SellerStatusBanner(
                            icon: Icons.hourglass_top_rounded,
                            title: l10n.sellerApprovalPending,
                            titleColor: AppColors.warning,
                            background: AppColors.warningSoft,
                            borderColor: AppColors.warning,
                            buttonLabel: l10n.view,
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
                            title: l10n.sellerApplicationNotApproved,
                            titleColor: AppColors.error,
                            background: AppColors.errorSoft,
                            borderColor: AppColors.error,
                            buttonLabel: l10n.applyAgain,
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
                            label: l10n.becomeASeller,
                            onTap: _openBecomeASeller,
                          ),

                        // =================================================
                        // MENU — Orders and Chat live in the bottom bar.
                        // =================================================
                        _ProfileMenuItem(
                          icon: Icons.location_on_outlined,
                          label: l10n.myAddresses,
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
                          icon: Icons.groups_2_outlined,
                          label: l10n.womenMemberTitle,
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const WomenMemberScreen()),
                            );
                          },
                        ),

                        if (FeatureFlags.subscriptions)
                          _ProfileMenuItem(
                            icon: Icons.workspace_premium_outlined,
                            label: l10n.plan,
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
                          label: l10n.help,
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
                          label: l10n.settings,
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
                          label: l10n.logOut3,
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
      margin: const EdgeInsets.only(bottom: AppSpace.sm),
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.md, AppSpace.md),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: Builder(builder: (context) {
        final label = Row(
          children: [
            Icon(icon, color: titleColor, size: 24),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: titleColor,
                  fontWeight: FontWeight.w700,
                  fontSize: AppTextSize.body,
                ),
              ),
            ),
          ],
        );
        final button = PressScale(child: ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: buttonBackground,
            foregroundColor: buttonForeground,
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
            minimumSize: const Size(48, 48),
          ),
          child: Text(
            buttonLabel,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: AppTextSize.body),
          ),
        ));
        // With a large font the button moves under the text instead of
        // squeezing it off the screen.
        if (MediaQuery.textScalerOf(context).scale(1) > 1.35) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [label, const SizedBox(height: AppSpace.md), button],
          );
        }
        return Row(
          children: [
            Expanded(child: label),
            const SizedBox(width: AppSpace.sm),
            button,
          ],
        );
      }),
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
          padding: const EdgeInsets.symmetric(vertical: AppSpace.md, horizontal: AppSpace.sm),

          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border)),
          ),

          child: Row(
            children: [
              // ICON
              Icon(icon, color: iconColor ?? AppColors.primaryGreen, size: 26),

              const SizedBox(width: AppSpace.lg),

              // LABEL
              Expanded(
                child: Text(
                  label,

                  style: TextStyle(
                    color: labelColor ?? AppColors.primaryText,

                    fontSize: AppTextSize.bodyLarge,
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
  late final TextEditingController emailController;
  late final TextEditingController phoneController;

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

    emailController = TextEditingController(text: widget.profile.email);

    phoneController = TextEditingController(text: widget.profile.phone);
  }

  @override
  void dispose() {
    fullNameController.dispose();
    emailController.dispose();
    phoneController.dispose();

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
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.only(top: AppSpace.lg, bottom: AppSpace.xs),
              child: Text(
                l10n.profilePhoto,
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: AppTextSize.title),
              ),
            ),
            ListTile(
              leading: Icon(Icons.photo_camera_outlined, color: AppColors.primaryGreen),
              title: Text(l10n.takeAPhoto),
              onTap: () {
                Navigator.pop(ctx);
                _pickProfilePhoto(ImageSource.camera);
              },
            ),
            ListTile(
              leading: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
              title: Text(l10n.chooseFromGallery),
              onTap: () {
                Navigator.pop(ctx);
                _pickProfilePhoto(ImageSource.gallery);
              },
            ),
            if (hasPhoto)
              ListTile(
                leading: Icon(Icons.delete_outline, color: AppColors.error),
                title: Text(
                  l10n.removePhoto,
                  style: TextStyle(color: AppColors.error),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _removeProfilePhoto();
                },
              ),
            const SizedBox(height: AppSpace.sm),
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
      _showPhotoMessage(l10n.profilePhotoUpdated);
    } catch (e) {
      if (!mounted) return;
      // Upload failed — drop the preview so the screen falls back to whatever
      // the account actually has (an existing photo, or the blank avatar).
      setState(() {
        _pendingPhotoBytes = null;
        _isPhotoBusy = false;
      });
      _showPhotoMessage(l10n.couldNotUploadYourPhotoPlease, isError: true);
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
      _showPhotoMessage(l10n.profilePhotoRemoved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isPhotoBusy = false);
      _showPhotoMessage(l10n.couldNotRemoveYourPhotoPlease, isError: true);
    }
  }

  // ============================================================
  // SAVE PROFILE
  // ============================================================

  Future<void> _handleSave() async {
    final updated = ProfileData(
      fullName: fullNameController.text.trim(),

      username: widget.profile.username,

      email: widget.profile.email,

      phone: phoneController.text.trim(),

      dob: '',
    );

    // VALIDATION — the backend needs a name of at least 2 letters.
    if (updated.fullName.length < 2) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(l10n.pleaseEnterYourFullName),
          backgroundColor: AppColors.error,
        ),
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

              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),

              child: Column(
                children: [
                  // ==================================================
                  // HEADER
                  // ==================================================
                  Row(
                    children: [
                      AppBackButton(enabled: !isSaving, onPressed: widget.onBack),

                      const SizedBox(width: AppSpace.xs),

                      Expanded(
                        child: Text(
                          l10n.editProfile,

                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: AppSpace.lg),

                  // ==================================================
                  // PROFILE PHOTO
                  // ==================================================
                  // Live preview: a just-picked photo, else the stored one,
                  // else the BagsakAni blank avatar. Tapping opens camera /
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
                                  padding: EdgeInsets.all(AppSpace.sm),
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

                  const SizedBox(height: AppSpace.xl),

                  // ==================================================
                  // FULL NAME
                  // ==================================================
                  _buildField(
                    label: l10n.fullName,
                    controller: fullNameController,
                  ),

                  // ==================================================
                  // EMAIL — the sign-in address; it cannot be changed here.
                  // ==================================================
                  _buildField(
                    label: l10n.email,
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    readOnly: true,
                    helper: l10n.yourSignInEmailItCannot,
                  ),

                  // ==================================================
                  // PHONE
                  // ==================================================
                  _buildField(
                    label: l10n.phoneNumber2,
                    controller: phoneController,
                    keyboardType: TextInputType.phone,
                  ),

                  _PhoneVerificationStatus(controller: phoneController),

                  const SizedBox(height: AppSpace.sm),

                  // ==================================================
                  // SAVE BUTTON
                  // ==================================================
                  SizedBox(
                    width: double.infinity,

                    child: ElevatedButton(
                      onPressed: isSaving ? null : _handleSave,


                      child: isSaving
                          ? SizedBox(
                              width: 20,
                              height: 20,

                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.onPrimary,
                              ),
                            )
                          : Text(
                              l10n.save,

                              style: TextStyle(
                                fontSize: AppTextSize.bodyLarge,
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
    bool readOnly = false,
    String? helper,
  }) {

    return Container(
      width: double.infinity,

      margin: const EdgeInsets.only(bottom: AppSpace.lg),

      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,

        children: [
          Text(
            label,

            style: context.text.titleSmall,
          ),

          const SizedBox(height: AppSpace.sm),

          TextField(
            controller: controller,

            keyboardType: keyboardType,

            readOnly: readOnly,

            style: context.text.bodyLarge,

            decoration: InputDecoration(
              filled: true,

              fillColor: AppColors.inputBackground,

              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpace.lg,
                vertical: AppSpace.md,
              ),

              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),

                borderSide: BorderSide(color: AppColors.border),
              ),

              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),

                borderSide: BorderSide(color: AppColors.border),
              ),

              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),

                borderSide: BorderSide(color: AppColors.primaryGreen),
              ),

              hintText: label,

              hintStyle: TextStyle(color: AppColors.secondaryText),

              helperText: helper,

              helperMaxLines: 2,

              helperStyle: context.text.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Under the phone field: "Verified" when the backend says the town office
/// (MAO) confirmed this exact number; otherwise a plain note that the
/// office checks it. No text message is sent (no paid SMS).
class _PhoneVerificationStatus extends StatelessWidget {
  final TextEditingController controller;

  const _PhoneVerificationStatus({required this.controller});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final typed = normalizePhMobile(value.text);
        final verified = typed != null && auth.phoneVerified && normalizePhMobile(auth.phone) == typed;
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.md),
          child: verified
              ? Row(
                  key: const ValueKey('phone_verified_badge'),
                  children: [
                    Icon(Icons.verified_rounded, color: AppColors.success, size: 20),
                    const SizedBox(width: AppSpace.xs),
                    Expanded(
                      child: Text(
                        l10n.verifiedMobileNumber,
                        style: TextStyle(color: AppColors.success, fontWeight: FontWeight.w600, fontSize: AppTextSize.body),
                      ),
                    ),
                  ],
                )
              : Row(
                  key: const ValueKey('phone_checked_by_office'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.account_balance_outlined, color: AppColors.secondaryText, size: 20),
                    const SizedBox(width: AppSpace.xs),
                    Expanded(
                      child: Text(
                        typed == null ? l10n.phoneCheckedByTownOffice : '${l10n.phoneNotCheckedYet}. ${l10n.phoneCheckedByTownOffice}',
                        style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body, height: 1.35),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}
