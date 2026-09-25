import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import 'application_submitted_screen.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';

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

  // IMAGE PICKER STATUS
  File? _pickedDocumentFile;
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
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Attach Verification Document',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primaryGreen,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _sellerType == 'FARMER'
                    ? 'Take a clear photo of your Farmer ID, Gov ID, or Barangay Cert'
                    : 'Take a clear photo of your DTI/SEC permit or Business Permit',
                style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.camera_alt_outlined, color: AppColors.primaryGreen),
                ),
                title: const Text('Take Photo with Camera', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.elevatedSurface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.photo_library_outlined, color: AppColors.primaryGreen),
                ),
                title: const Text('Choose from Photo Gallery', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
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
          _pickedDocumentFile = File(image.path);
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text('Could not open image picker: $e'),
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
        const SnackBar(
          content: Text('Please select the primary type of produce.'),
          behavior: SnackBarBehavior.floating,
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
      );

      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
            content: Text('Seller application submitted! Awaiting admin verification.'),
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

      String errorMsg = e.toString();
      if (errorMsg.contains('ApiException:')) {
        errorMsg = errorMsg.replaceAll('ApiException:', '').trim();
      }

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
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border(
                        bottom: BorderSide(color: AppColors.border),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.arrow_back_ios_new_rounded,
                            color: AppColors.primaryGreen,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Seller Registration & Verification',
                            style: TextStyle(
                              color: AppColors.primaryGreen,
                              fontSize: 16,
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
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // ==================================================
                            // 1. SELLER CATEGORY / TIER SELECTOR
                            // ==================================================
                            Text(
                              'Choose Seller Category',
                              style: TextStyle(
                                color: AppColors.primaryText,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Select the category that best describes your farm or store.',
                              style: TextStyle(color: AppColors.secondaryText, fontSize: 12.5),
                            ),
                            const SizedBox(height: 10),

                            _buildSellerTypeSelector(),

                            const SizedBox(height: 18),
                            Divider(height: 1, color: AppColors.border),
                            const SizedBox(height: 16),

                            // ==================================================
                            // 2. FARM / SHOP DETAILS
                            // ==================================================
                            Text(
                              'Farm & Contact Information',
                              style: TextStyle(
                                color: AppColors.primaryText,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),

                            _buildLabel(_sellerType == 'FARMER' ? 'Farm Name' : 'Business / Cooperative Name'),
                            _buildTextField(
                              controller: farmNameController,
                              hintText: _sellerType == 'FARMER' ? "e.g. Mario's Organic Highland Farm" : "e.g. Benguet Agri Growers Cooperative",
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return 'This field is required';
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: 12),

                            _buildLabel(_sellerType == 'FARMER' ? "Farmer's Full Name" : "Authorized Representative Name"),
                            _buildTextField(
                              controller: ownerNameController,
                              hintText: 'e.g. Mario Benguet',
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return "Name is required";
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: 12),

                            _buildLabel('Contact Number'),
                            _buildTextField(
                              controller: contactController,
                              hintText: '917 123 4567',
                              keyboardType: TextInputType.phone,
                              prefixText: '+63  ',
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return 'Contact number is required';
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: 12),

                            _buildLabel('Email Address'),
                            _buildTextField(
                              controller: emailController,
                              hintText: 'e.g. mario@email.com',
                              keyboardType: TextInputType.emailAddress,
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return 'Email address is required';
                                }
                                if (!value.contains('@')) {
                                  return 'Enter a valid email address';
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: 12),

                            _buildLabel('Farm Location / Store Address'),
                            _buildTextField(
                              controller: locationController,
                              hintText: 'e.g. Barangay Balili, La Trinidad, Benguet',
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return 'Location is required';
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: 12),

                            _buildLabel('Primary Type of Produce'),
                            _buildProduceDropdown(),

                            const SizedBox(height: 18),
                            Divider(height: 1, color: AppColors.border),
                            const SizedBox(height: 16),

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
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    _sellerType == 'FARMER' ? 'Farmer Verification' : 'Business Verification',
                                    style: TextStyle(
                                      color: AppColors.primaryText,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),

                            _buildLabel('Select Verification Document Type'),
                            _buildDocTypeDropdown(),

                            const SizedBox(height: 10),

                            _buildLabel(_sellerType == 'FARMER' ? 'ID / RSBSA / Certificate Number' : 'DTI / SEC / Permit Number'),
                            _buildTextField(
                              controller: permitController,
                              hintText: _sellerType == 'FARMER' ? 'e.g. RSBSA-14-11-XXXX or Valid ID No.' : 'e.g. DTI-BN-2026-XXXX or Business Permit No.',
                              validator: (value) {
                                if (value == null || value.trim().isEmpty) {
                                  return 'Document number is required for verification';
                                }
                                return null;
                              },
                            ),

                            const SizedBox(height: 14),

                            _buildLabel('Upload Document / ID Photo'),
                            _buildPhotoUploadCard(),

                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // SUBMIT BUTTON
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      border: Border(top: BorderSide(color: AppColors.border)),
                    ),
                    child: SizedBox(
                      height: 44,
                      child: ElevatedButton(
                        onPressed: _isSubmitting ? null : _submitApplication,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryGreen,
                          foregroundColor: AppColors.onPrimary,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: _isSubmitting
                            ? SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.onPrimary,
                                ),
                              )
                            : const Text(
                                'Submit Application for Review',
                                style: TextStyle(
                                  fontSize: 13.5,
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
            title: '🌱 Individual Farmer',
            subtitle: 'Local growers & smallholders',
            badge: 'RSBSA / Gov ID',
            isSelected: _sellerType == 'FARMER',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _buildTierOption(
            type: 'BUSINESS',
            title: '🏢 Agri-Business',
            subtitle: 'Coops & registered shops',
            badge: 'DTI / Permit',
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
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.elevatedSurface : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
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
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: isSelected ? AppColors.primaryGreen : AppColors.primaryText,
                    ),
                  ),
                ),
                if (isSelected)
                  Icon(Icons.check_circle_rounded, size: 15, color: AppColors.primaryGreen),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(fontSize: 12.5, color: AppColors.secondaryText),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: isSelected ? AppColors.elevatedSurface : AppColors.border,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                badge,
                style: TextStyle(
                  fontSize: 12.5,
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
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.2)),
      ),
      items: list.map((doc) {
        return DropdownMenuItem<String>(
          value: doc,
          child: Text(doc, style: TextStyle(color: AppColors.primaryText, fontSize: 12.5)),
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
      final fileName = _pickedDocumentFile!.path.split(Platform.pathSeparator).last;

      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                _pickedDocumentFile!,
                width: 46,
                height: 46,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Document Attached',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primaryGreen,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: AppColors.secondaryText),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.edit_outlined, size: 18, color: AppColors.primaryGreen),
              onPressed: _showDocumentSourceSheet,
            ),
            IconButton(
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
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.elevatedSurface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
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
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _sellerType == 'FARMER'
                        ? 'Attach photo of Farmer ID / Gov ID'
                        : 'Attach photo of DTI / Business Permit',
                    style: TextStyle(
                      color: AppColors.primaryGreen,
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Tap to snap a photo with camera or choose from gallery.',
                    style: TextStyle(
                      color: AppColors.secondaryText,
                      fontSize: 12.5,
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
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        label,
        style: TextStyle(
          color: AppColors.primaryText,
          fontSize: 12.5,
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
      style: TextStyle(color: AppColors.primaryText, fontSize: 12.5),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: TextStyle(color: AppColors.secondaryText, fontSize: 12.5),
        prefixText: prefixText,
        prefixStyle: TextStyle(
          color: AppColors.primaryText,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
        ),
        filled: true,
        fillColor: AppColors.inputBackground,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.error),
        ),
        errorStyle: const TextStyle(fontSize: 12.5),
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
        hintText: 'Select produce type',
        hintStyle: TextStyle(color: AppColors.secondaryText, fontSize: 12.5),
        filled: true,
        fillColor: AppColors.inputBackground,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.primaryGreen, width: 1.2),
        ),
      ),
      items: produceTypes.map((type) {
        return DropdownMenuItem<String>(
          value: type,
          child: Text(
            type,
            style: TextStyle(color: AppColors.primaryText, fontSize: 12.5),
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
