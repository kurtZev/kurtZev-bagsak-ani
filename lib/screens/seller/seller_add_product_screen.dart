import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/category.dart';
import '../../services/product_service.dart';
import '../../services/subscription_service.dart';
import 'product_repository_screen.dart';
import 'seller_subscription_screen.dart';

class SellerAddProductScreen extends StatefulWidget {
  const SellerAddProductScreen({super.key});

  @override
  State<SellerAddProductScreen> createState() => _SellerAddProductScreenState();
}

class _SellerAddProductScreenState extends State<SellerAddProductScreen> {
  static const Color darkGreen = Color(0xFF1D5128);
  static const Color mediumGreen = Color(0xFF2E7D32);
  static const Color backgroundColor = Color(0xFFF7F8F7);
  static const Color fieldFill = Color(0xFFF3F5F3);
  static const Color borderGray = Color(0xFFE2E5E2);
  static const Color grayText = Color(0xFF8A8F8A);
  static const Color labelText = Color(0xFF3A4B3D);

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _priceController = TextEditingController();
  final TextEditingController _stockController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();

  String? _selectedCategory;
  int? _selectedCategoryId;
  String? _selectedUnit = 'kg';
  String? _selectedHarvestDate;
  bool _availableForDelivery = true;
  bool _isSubmitting = false;
  File? _pickedImageFile;

  final ImagePicker _picker = ImagePicker();

  Future<void> _showImageSourceSheet() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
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
              const Text(
                'Upload Product Photo',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: darkGreen,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Choose a clear photo of your fresh farm harvest',
                style: TextStyle(fontSize: 12, color: grayText),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF3EB),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.camera_alt_outlined, color: darkGreen),
                ),
                title: const Text('Take Photo with Camera', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF3EB),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.photo_library_outlined, color: darkGreen),
                ),
                title: const Text('Choose from Photo Gallery', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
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
      final XFile? picked = await _picker.pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 85,
      );
      if (picked != null) {
        setState(() {
          _pickedImageFile = File(picked.path);
        });
      }
    } catch (e) {
      _showError('Failed to select image: $e');
    }
  }

  List<Category> _apiCategories = [];
  final List<String> _defaultCategories = [
    'Vegetables',
    'Fruits',
    'Grains',
    'Herbs & Spices',
    'Root Crops',
  ];

  final List<String> _units = const ['kg', 'bundle', 'box', 'sack', 'piece'];

  @override
  void initState() {
    super.initState();
    _loadCategories();
  }

  Future<void> _loadCategories() async {
    try {
      final categories = await productService.getCategories();
      if (mounted) {
        setState(() {
          _apiCategories = categories;
          if (_apiCategories.isNotEmpty) {
            _selectedCategory = _apiCategories.first.name;
            _selectedCategoryId = _apiCategories.first.id;
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    _stockController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  List<String> get availableCategories {
    if (_apiCategories.isNotEmpty) {
      return _apiCategories.map((c) => c.name).toList();
    }
    return _defaultCategories;
  }

  Future<void> _publishProduct() async {
    final int currentCount = ProductRepository.instance.count;
    if (!subscriptionService.canAddProduct(currentCount)) {
      final plan = subscriptionService.currentPlan;
      showDialog(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text(
            'Product Limit Reached',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: darkGreen,
            ),
          ),
          content: Text(
            "You've reached the ${plan.maximumProducts}-product limit of the ${plan.name} plan.",
            style: const TextStyle(color: Color(0xFF26302A), fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel', style: TextStyle(color: grayText)),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogCtx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SellerSubscriptionScreen(),
                  ),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: darkGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text('View Plans'),
            ),
          ],
        ),
      );
      return;
    }

    final name = _nameController.text.trim();
    final priceStr = _priceController.text.trim();
    final stockStr = _stockController.text.trim();
    final description = _descriptionController.text.trim();

    if (name.isEmpty) {
      _showError('Product name is required');
      return;
    }

    final price = double.tryParse(priceStr);
    if (price == null || price <= 0) {
      _showError('Please enter a valid price greater than 0');
      return;
    }

    final stock = double.tryParse(stockStr) ?? 0.0;

    setState(() {
      _isSubmitting = true;
    });

    try {
      final payload = <String, dynamic>{
        'name': name,
        'description': description,
        'price': price.toStringAsFixed(2),
        'quantity': stock.toStringAsFixed(2),
        'unit': _selectedUnit ?? 'kg',
        'is_available': true,
      };

      if (_selectedCategoryId != null) {
        payload['category_id'] = _selectedCategoryId;
      }

      final createdProduct = await productService.createProduct(
        payload,
        imagePath: _pickedImageFile?.path,
      );

      // Refresh product repository to ensure newly added product is immediately visible
      await ProductRepository.instance.fetchProducts();

      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Product "${createdProduct.name}" published successfully!')),
        );
        Navigator.pop(context, createdProduct);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
        _showError(e.toString());
      }
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: _buildAppBar(context),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildUploadBox(),
              const SizedBox(height: 20),

              _buildLabel('Product Name'),
              _buildTextField(
                controller: _nameController,
                hint: 'e.g. Sweet Benguet Strawberries',
              ),
              const SizedBox(height: 16),

              _buildLabel('Category'),
              _buildDropdown(
                hint: 'Select category',
                value: _selectedCategory,
                items: availableCategories,
                onChanged: (value) {
                  setState(() {
                    _selectedCategory = value;
                    final match = _apiCategories.where((c) => c.name == value).firstOrNull;
                    _selectedCategoryId = match?.id;
                  });
                },
              ),
              const SizedBox(height: 16),

              _buildLabel('Price per unit'),
              _buildTextField(
                controller: _priceController,
                hint: '80',
                prefixText: '₱ ',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 16),

              _buildLabel('Unit'),
              _buildDropdown(
                hint: 'e.g. kg, bundle, box',
                value: _selectedUnit,
                items: _units,
                onChanged: (value) {
                  setState(() => _selectedUnit = value);
                },
              ),
              const SizedBox(height: 16),

              _buildLabel('Stock Quantity'),
              _buildTextField(
                controller: _stockController,
                hint: 'e.g. 100',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 16),

              _buildLabel('Description'),
              _buildTextField(
                controller: _descriptionController,
                hint:
                    'Provide a short description of the quality, organic '
                    'status, and source of your crop.',
                maxLines: 4,
              ),
              const SizedBox(height: 16),

              _buildLabel('Harvest Date'),
              _buildDatePickerField(context),
              const SizedBox(height: 16),

              _buildDeliverySwitch(),
              const SizedBox(height: 24),

              _buildPublishButton(),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    return AppBar(
      backgroundColor: Colors.white,
      elevation: 0,
      centerTitle: false,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back, color: darkGreen),
        onPressed: () => Navigator.pop(context),
      ),
      title: const Text(
        'Add Product',
        style: TextStyle(
          color: darkGreen,
          fontWeight: FontWeight.bold,
          fontSize: 17,
        ),
      ),
      shape: const Border(
        bottom: BorderSide(color: Color(0xFFE7E7E7), width: 1),
      ),
    );
  }

  Widget _buildUploadBox() {
    if (_pickedImageFile != null) {
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: mediumGreen, width: 1.5),
        ),
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: Image.file(
                _pickedImageFile!,
                width: double.infinity,
                height: 180,
                fit: BoxFit.cover,
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Row(
                children: [
                  GestureDetector(
                    onTap: _showImageSourceSheet,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 4)],
                      ),
                      child: const Icon(Icons.edit, size: 18, color: mediumGreen),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _pickedImageFile = null;
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 4)],
                      ),
                      child: const Icon(Icons.close, size: 18, color: Colors.redAccent),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return InkWell(
      onTap: _showImageSourceSheet,
      borderRadius: BorderRadius.circular(12),
      child: DottedBorderBox(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          child: Column(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: Color(0xFFEAF3EB),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.camera_alt_outlined,
                  color: mediumGreen,
                  size: 22,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Upload Product Photos',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: labelText,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Tap to take photo or choose from gallery',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: grayText),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: labelText,
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    String? prefixText,
    int maxLines = 1,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      style: const TextStyle(fontSize: 13, color: Colors.black87),
      decoration: InputDecoration(
        hintText: hint,
        prefixText: prefixText,
        hintStyle: const TextStyle(fontSize: 13, color: grayText),
        filled: true,
        fillColor: fieldFill,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: borderGray),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: borderGray),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: mediumGreen, width: 1.4),
        ),
      ),
    );
  }

  Widget _buildDropdown({
    required String hint,
    required String? value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: fieldFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderGray),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: items.contains(value) ? value : null,
          isExpanded: true,
          hint: Text(
            hint,
            style: const TextStyle(fontSize: 13, color: grayText),
          ),
          icon: const Icon(Icons.keyboard_arrow_down, color: grayText),
          style: const TextStyle(fontSize: 13, color: Colors.black87),
          items: items
              .map((item) => DropdownMenuItem(value: item, child: Text(item)))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildDatePickerField(BuildContext context) {
    return InkWell(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: DateTime.now(),
          firstDate: DateTime(2020),
          lastDate: DateTime(2100),
        );
        if (picked != null) {
          setState(() {
            _selectedHarvestDate =
                '${_monthName(picked.month)} ${picked.day}, ${picked.year}';
          });
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: fieldFill,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderGray),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _selectedHarvestDate ?? 'e.g. August 1, 2025',
              style: TextStyle(
                fontSize: 13,
                color: _selectedHarvestDate == null ? grayText : Colors.black87,
              ),
            ),
            const Icon(Icons.keyboard_arrow_down, color: grayText),
          ],
        ),
      ),
    );
  }

  String _monthName(int month) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return months[month - 1];
  }

  Widget _buildDeliverySwitch() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text(
                'Available for Delivery',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: labelText,
                ),
              ),
              SizedBox(height: 3),
              Text(
                'Enable for doorstep and logistics partner pickups',
                style: TextStyle(fontSize: 11, color: grayText),
              ),
            ],
          ),
        ),
        Switch(
          value: _availableForDelivery,
          activeThumbColor: Colors.white,
          activeTrackColor: mediumGreen,
          onChanged: (value) {
            setState(() => _availableForDelivery = value);
          },
        ),
      ],
    );
  }

  Widget _buildPublishButton() {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton(
        onPressed: _isSubmitting ? null : _publishProduct,
        style: ElevatedButton.styleFrom(
          backgroundColor: darkGreen,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: _isSubmitting
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
              )
            : const Text(
                'Publish Product',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
      ),
    );
  }
}

class DottedBorderBox extends StatelessWidget {
  const DottedBorderBox({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _DashedBorderPainter(), child: child);
  }
}

class _DashedBorderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFBFD3C2)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    const double dashWidth = 6;
    const double dashSpace = 4;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, 0, size.width, size.height),
      const Radius.circular(12),
    );

    final path = Path()..addRRect(rrect);
    final metrics = path.computeMetrics();

    for (final metric in metrics) {
      double distance = 0;
      while (distance < metric.length) {
        final next = distance + dashWidth;
        canvas.drawPath(
          metric.extractPath(distance, next.clamp(0, metric.length)),
          paint,
        );
        distance = next + dashSpace;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
