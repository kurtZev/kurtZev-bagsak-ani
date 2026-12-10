import 'package:flutter/material.dart';
import 'package:bagsak_ani/utils/local_image.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import 'application_submitted_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:bagsak_ani/localization/l10n.dart';
import '../../widgets/app_back_button.dart';
class SellerRegistrationScreen extends StatefulWidget {
  const SellerRegistrationScreen({super.key});

  @override
  State<SellerRegistrationScreen> createState() =>
      _SellerRegistrationScreenState();
}

class _SellerRegistrationScreenState extends State<SellerRegistrationScreen> {
  // FORM KEY
  final _formKey = GlobalKey<FormState>();

  // TEXT CONTROLLERS
  final TextEditingController farmNameController = TextEditingController();
  final TextEditingController ownerNameController = TextEditingController();
  final TextEditingController contactController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController locationController = TextEditingController();
  final TextEditingController permitController = TextEditingController();

  // 2-TIER SELLER TYPE
  // 'FARMER' = Individual Local Farmer, 'BUSINESS' = Agri-Business / Cooperative
  String _sellerType = 'FARMER';

  // DOCUMENT TYPES BY SELLER TIER
  final List<String> farmerDocTypes = [
    'RSBSA Farmer ID (DA / MAO)',
    'PhilSys National ID / Gov Valid ID',
    'Barangay Certificate of Farming',
    'Voter\'s ID / Driver\'s License',
    'Postal ID / Senior Citizen ID',
  ];

  final List<String> businessDocTypes = [
    'DTI Registration (Sole Proprietorship)',
    'SEC Registration (Corporation)',
    'CDA Registration (Cooperative)',
    'Mayor\'s / Business Permit',
    'BIR Form 2303 (Certificate of Registration)',
  ];

  String? _selectedDocType;

  // PRODUCE DROPDOWN
  String? selectedProduce;

  final List<String> produceTypes = [
    'Vegetables',
    'Fruits',
    'Root Crops',
    'Herbs & Spices',
    'Rice & Grains',
    'Corn',
    'Organic Produce',
    'Highland Vegetables',
    'Other Farm Produce',
  ];

  /// [produceTypes] are sent to the backend as written; only the menu text
  /// follows the app language.
  static String _produceLabel(String type) => switch (type) {
        'Vegetables' => l10n.vegetables,
        'Fruits' => l10n.fruits,
        'Root Crops' => l10n.rootCrops,
        'Herbs & Spices' => l10n.herbsSpices,
        'Rice & Grains' => l10n.riceGrains,
        'Corn' => l10n.corn,
        'Organic Produce' => l10n.organicProduce,
        'Highland Vegetables' => l10n.highlandVegetables,
        'Other Farm Produce' => l10n.otherFarmProduce,
        _ => type,
      };

  // IMAGE PICKER STATUS
  // XFile rather than dart:io File, so the picked photo also works on
  // Flutter Web (where its path is a blob: URL, not a file).
  XFile? _pickedDocumentFile;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _selectedDocType = farmerDocTypes.first;
    _prefillUserData();
  }

  Future<void> _prefillUserData() async {
    final user = await apiService.getUser();
    if (user != null) {
      setState(() {
        if (user['name'] != null && ownerNameController.text.isEmpty) {
          ownerNameController.text = user['name'].toString();
        }
        if (user['email'] != null && emailController.text.isEmpty) {
          emailController.text = user['email'].toString();
        }
        if (user['phone'] != null && contactController.text.isEmpty) {
          final phone = user['phone'].toString().replaceAll('+63', '').trim();
          contactController.text = phone;
        }
      });
    }
  }

  // DISPOSE
  @override
  void dispose() {
    farmNameController.dispose();
    ownerNameController.dispose();
    contactController.dispose();
    emailController.dispose();
    locationController.dispose();
    permitController.dispose();
    super.dispose();
  }

  // PICK DOCUMENT / PHOTO
  Future<void> _showDocumentSourceSheet() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.lg, horizontal: AppSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.attachVerificationDocument,
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryGreen,
                ),
              ),
              SizedBox(height: AppSpace.sm),
              Text(
                _sellerType == 'FARMER'
                    ? l10n.takeAClearPhotoOfYour
                    : l10n.takeAClearPhotoOfYour2,
                style: context.text.bodySmall,
              ),
              SizedBox(height: AppSpace.lg),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(AppSpace.sm),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(Icons.camera_alt_outlined, color: AppColors.primaryGreen),
                ),
                title: Text(l10n.takePhotoWithCamera, style: TextStyle(fontWeight: FontWeight.w600, fontSize: AppTextSize.body)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(AppSpace.sm),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
                ),
                title: Text(l10n.chooseFromPhotoGallery, style: TextStyle(fontWeight: FontWeight.w600, fontSize: AppTextSize.body)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await _pickImage(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final XFile? image = await picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );

      if (image != null) {
        setState(() {
          _pickedDocumentFile = image;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text(l10n.couldNotOpenYourCameraOr),
            backgroundColor: AppColors.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  // SUBMIT APPLICATION
  Future<void> _submitApplication() async {
    FocusScope.of(context).unfocus();

    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (selectedProduce == null) {
      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(l10n.pleaseSelectThePrimaryTypeOf),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final fields = {
        'shop_name': farmNameController.text.trim(),
        'owner_name': ownerNameController.text.trim(),
        'seller_type': _sellerType,
        'produce_type': selectedProduce!,
        'phone': contactController.text.trim(),
        'address': locationController.text.trim(),
        'verification_doc_type': _selectedDocType ?? '',
        'id_or_permit_number': permitController.text.trim(),
      };

      // Register seller on existing user account via AuthProvider
      final auth = context.read<AuthProvider>();
      await auth.registerSeller(
        fields: fields,
        filePath: _pickedDocumentFile?.path,
        fileName: _pickedDocumentFile?.name,
      );

      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text(l10n.sellerApplicationSubmittedAwaitingAdminVerification),
            backgroundColor: AppColors.primaryGreen,
            duration: Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) => const ApplicationSubmittedScreen(),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);

      final errorMsg = friendlyError(
          e, l10n.couldNotSendYourApplicationCheck);

      ScaffoldMessenger.of(context).showAppSnackBar(
        SnackBar(
          content: Text(errorMsg),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  // BUILD
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),
            child: Scaffold(
              backgroundColor: AppColors.primaryBackground,
              body: Column(
                children: [
                  // HEADER
                  Container(
                    height: 58,
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border(
                        bottom: BorderSide(color: AppColors.border),
                      ),
                    ),
                    child: Row(
                      children: [
                        const AppBackButton(),
                        const SizedBox(width: AppSpace.sm),
                        Flexible(
                          child: Text(
                            l10n.sellerRegistrationVerification,
                            style: TextStyle(
                              color: AppColors.primaryGreen,
                              fontSize: AppTextSize.bodyLarge,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // FORM CONTENT
                  Expanded(
                    child: Form(
                      key: _formKey,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.xl),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // ==================================================
                            // 1. SELLER CATEGORY / TIER SELECTOR
                            // ==================================================
                            Text(
                              '1. ${l10n.chooseSellerCategory}',
                              style: TextStyle(
                                color: AppColors.primaryText,
                                fontSize: AppTextSize.body,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: AppSpace.sm),
                            Text(
                              l10n.selectTheCategoryThatBestDescribes,
                              style: context.text.bodySmall,
                            ),
                            const SizedBox(height: AppSpace.md),

                            _buildSellerTypeSelector(),

                            const SizedBox(height: AppSpace.lg),
                            Divider(height: 1, color: AppColors.border),
                            const SizedBox(height: AppSpace.lg),

                            // ==================================================
                            // 2. FARM / SHOP DETAILS
                            // ==================================================
                            Text(
                              '2. ${l10n.farmContactInformation}',
                              style: TextStyle(
                                color: AppColors.primaryText,
                                fontSize: AppTextSize.body,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: AppSpace.md),

                            _buildLabel(_sellerType == 'FARMER' ? l10n.farmName : l10n.businessCooperativeName),
                            _buildTextField(
                              controller: farmNameController,
                              hintText: _sellerType == 'FARMER' ? l10n.eGMangRamonSFarm : l10n.eGDingleFarmersCooperative,
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return l10n.thisFieldIsRequired;
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: AppSpace.md),

                            _buildLabel(_sellerType == 'FARMER' ? l10n.farmerSFullName : l10n.authorizedRepresentativeName),
                            _buildTextField(
                              controller: ownerNameController,
                              hintText: l10n.eGJuanDelaCruz,
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return l10n.nameIsRequired;
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: AppSpace.md),

                            _buildLabel(l10n.contactNumber2),
                            _buildTextField(
                              controller: contactController,
                              hintText: '917 123 4567',
                              keyboardType: TextInputType.phone,
                              prefixText: '+63  ',
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return l10n.contactNumberIsRequired;
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: AppSpace.md),

                            _buildLabel(l10n.emailAddress),
                            _buildTextField(
                              controller: emailController,
                              hintText: l10n.eGMarioEmailCom,
                              keyboardType: TextInputType.emailAddress,
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return l10n.emailAddressIsRequired;
                                }
                                if (!value.contains('@')) {
                                  return l10n.enterAValidEmailAddress;
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: AppSpace.md),

                            _buildLabel(l10n.farmLocationStoreAddress),
                            // Owner 2026-12-10: a public pickup point, not the house.
                            Padding(
                              padding: const EdgeInsets.only(bottom: AppSpace.sm),
                              child: Text(l10n.pickupPointHelp, style: context.text.bodySmall),
                            ),
                            _buildTextField(
                              controller: locationController,
                              hintText: l10n.eGBrgyPoblacionDingleIloilo,
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return l10n.locationIsRequired;
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: AppSpace.md),

                            _buildLabel(l10n.primaryTypeOfProduce),
                            _buildProduceDropdown(),

                            const SizedBox(height: AppSpace.lg),
                            Divider(height: 1, color: AppColors.border),
                            const SizedBox(height: AppSpace.lg),

                            // ==================================================
                            // 3. VERIFICATION DETAILS
                            // ==================================================
                            Row(
                              children: [
                                Icon(
                                  _sellerType == 'FARMER' ? Icons.eco_rounded : Icons.verified_user_rounded,
                                  size: 16,
                                  color: AppColors.primaryGreen,
                                ),
                                const SizedBox(width: AppSpace.sm),
                                Flexible(
                                  child: Text(
                                    '3. ${_sellerType == 'FARMER' ? l10n.farmerVerification : l10n.businessVerification}',
                                    style: TextStyle(
                                      color: AppColors.primaryText,
                                      fontSize: AppTextSize.body,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpace.md),

                            _buildLabel(l10n.selectVerificationDocumentType),
                            _buildDocTypeDropdown(),

                            const SizedBox(height: AppSpace.md),

                            _buildLabel(_sellerType == 'FARMER' ? l10n.idRsbsaCertificateNumber : l10n.dtiSecPermitNumber),
                            _buildTextField(
                              controller: permitController,
                              hintText: _sellerType == 'FARMER' ? l10n.eGRsbsa1411Xxxx : l10n.eGDtiBn2026Xxxx,
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return l10n.documentNumberIsRequiredForVerification;
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: AppSpace.lg),

                            _buildLabel(l10n.uploadDocumentIdPhoto),
                            _buildPhotoUploadCard(),

                            const SizedBox(height: AppSpace.sm),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // SUBMIT BUTTON
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.lg),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border(top: BorderSide(color: AppColors.border)),
                    ),
                    child: SizedBox(
                      child: ElevatedButton(
                        onPressed: _isSubmitting ? null : _submitApplication,
                        child: _isSubmitting
                            ? SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.onPrimary,
                                ),
                              )
                            : Text(
                                l10n.submitApplicationForReview,
                                style: TextStyle(
                                  fontSize: AppTextSize.small,
                                  fontWeight: FontWeight.bold,
                                ),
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
  // 2-TIER SELLER TYPE SELECTOR
  // ============================================================
  Widget _buildSellerTypeSelector() {
    return Row(
      children: [
        Expanded(
          child: _buildTierOption(
            type: 'FARMER',
            title: l10n.individualFarmer,
            subtitle: l10n.localGrowersSmallholders,
            badge: l10n.rsbsaGovId,
            isSelected: _sellerType == 'FARMER',
          ),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: _buildTierOption(
            type: 'BUSINESS',
            title: l10n.agriBusiness,
            subtitle: l10n.coopsRegisteredShops,
            badge: l10n.dtiPermit,
            isSelected: _sellerType == 'BUSINESS',
          ),
        ),
      ],
    );
  }

  Widget _buildTierOption({
    required String type,
    required String title,
    required String subtitle,
    required String badge,
    required bool isSelected,
  }) {
    return InkWell(
      onTap: () {
        setState(() {
          _sellerType = type;
          _selectedDocType = type == 'FARMER' ? farmerDocTypes.first : businessDocTypes.first;
        });
      },
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.elevatedSurface : AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: isSelected ? AppColors.primaryGreen : AppColors.border,
            width: isSelected ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: AppTextSize.small,
                      fontWeight: FontWeight.bold,
                      color: isSelected ? AppColors.primaryGreen : AppColors.primaryText,
                    ),
                  ),
                ),
                if (isSelected)
                  Icon(Icons.check_circle_rounded, size: 15, color: AppColors.primaryGreen),
              ],
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              subtitle,
              style: context.text.bodySmall,
            ),
            const SizedBox(height: AppSpace.sm),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
              decoration: BoxDecoration(
                color: isSelected ? AppColors.elevatedSurface : AppColors.border,
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: Text(
                badge,
                style: TextStyle(
                  fontSize: AppTextSize.small,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? AppColors.primaryGreen : AppColors.secondaryText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // DOCUMENT TYPE DROPDOWN
  // ============================================================
  Widget _buildDocTypeDropdown() {
    final list = _sellerType == 'FARMER' ? farmerDocTypes : businessDocTypes;

    return DropdownButtonFormField<String>(
      key: ValueKey('${_sellerType}_$_selectedDocType'),
      initialValue: _selectedDocType,
      isExpanded: true,
      icon: Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.secondaryText, size: 22),
      decoration: InputDecoration(
        filled: true,
        fillColor: AppColors.inputBackground,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.md),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md), borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md), borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md), borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.2)),
      ),
      items: list.map((doc) {
        return DropdownMenuItem<String>(
          value: doc,
          child: Text(doc, style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.small)),
        );
      }).toList(),
      onChanged: (value) {
        setState(() => _selectedDocType = value);
      },
    );
  }

  // ============================================================
  // PHOTO UPLOAD CARD
  // ============================================================
  Widget _buildPhotoUploadCard() {
    if (_pickedDocumentFile != null) {
      final fileName = _pickedDocumentFile!.name;

      return Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: localPickedImage(
                _pickedDocumentFile!.path,
                width: 46,
                height: 46,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.documentAttached,
                    style: TextStyle(
                      fontSize: AppTextSize.small,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primaryGreen,
                    ),
                  ),
                  const SizedBox(height: AppSpace.xxs),
                  Text(
                    fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.changeDocument,
              icon: Icon(Icons.edit_outlined, size: 18, color: AppColors.primaryGreen),
              onPressed: _showDocumentSourceSheet,
            ),
            IconButton(
              tooltip: l10n.removeDocument,
              icon: Icon(Icons.close_rounded, size: 18, color: AppColors.error),
              onPressed: () {
                setState(() => _pickedDocumentFile = null);
              },
            ),
          ],
        ),
      );
    }

    return InkWell(
      onTap: _showDocumentSourceSheet,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
        decoration: BoxDecoration(
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(AppSpace.sm),
              decoration: BoxDecoration(
                color: AppColors.surface,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.border),
              ),
              child: Icon(
                Icons.add_a_photo_outlined,
                color: AppColors.primaryGreen,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _sellerType == 'FARMER'
                        ? l10n.attachPhotoOfFarmerIdGov
                        : l10n.attachPhotoOfDtiBusinessPermit,
                    style: TextStyle(
                      color: AppColors.primaryGreen,
                      fontSize: AppTextSize.small,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: AppSpace.xxs),
                  Text(
                    l10n.tapToSnapAPhotoWith,
                    style: TextStyle(
                      color: AppColors.secondaryText,
                      fontSize: AppTextSize.small,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // LABEL
  Widget _buildLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.xs),
      child: Text(
        label,
        style: TextStyle(
          color: AppColors.primaryText,
          fontSize: AppTextSize.small,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  // TEXT FIELD
  Widget _buildTextField({
    required TextEditingController controller,
    required String hintText,
    TextInputType keyboardType = TextInputType.text,
    String? prefixText,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      validator: validator,
      style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.small),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: context.text.bodySmall,
        prefixText: prefixText,
        prefixStyle: TextStyle(
          color: AppColors.primaryText,
          fontSize: AppTextSize.small,
          fontWeight: FontWeight.w500,
        ),
        filled: true,
        fillColor: AppColors.inputBackground,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md,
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
          borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: AppColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: AppColors.error),
        ),
        errorStyle: const TextStyle(fontSize: AppTextSize.small),
      ),
    );
  }

  // PRODUCE DROPDOWN
  Widget _buildProduceDropdown() {
    return DropdownButtonFormField<String>(
      initialValue: selectedProduce,
      isExpanded: true,
      icon: Icon(
        Icons.keyboard_arrow_down_rounded,
        color: AppColors.secondaryText,
        size: 22,
      ),
      decoration: InputDecoration(
        hintText: l10n.selectProduceType,
        hintStyle: context.text.bodySmall,
        filled: true,
        fillColor: AppColors.inputBackground,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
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
          borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.2),
        ),
      ),
      items: produceTypes.map((type) {
        return DropdownMenuItem<String>(
          value: type,
          child: Text(
            _produceLabel(type),
            style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.small),
          ),
        );
      }).toList(),
      onChanged: (value) {
        setState(() {
          selectedProduce = value;
        });
      },
    );
  }
}
