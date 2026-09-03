import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/product_service.dart';
import '../../services/subscription_service.dart';
import 'product_repository_screen.dart';
import 'seller_subscription_screen.dart';

/// SELLER EDIT / ADD PRODUCT SCREEN
class SellerEditProductScreen extends StatefulWidget {
  final Product? product;

  const SellerEditProductScreen({super.key, required this.product});

  @override
  State<SellerEditProductScreen> createState() =>
      _SellerEditProductScreenState();
}

class _SellerEditProductScreenState extends State<SellerEditProductScreen> {
  // COLORS
  static const Color darkGreen = Color(0xFF1B4332);

  // FORM
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _priceController;
  late final TextEditingController _stockController;
  late final TextEditingController _descriptionController;

  // PRODUCT DATA
  String? _category;
  String? _unit;

  DateTime? _harvestDate;

  String _imageUrl = '';
  File? _pickedImageFile;
  final ImagePicker _picker = ImagePicker();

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
      _showError('Failed to select photo: $e');
    }
  }
  static const List<String> _categories = [
    'Vegetables',
    'Fruits',
    'Grains',
    'Herbs',
    'Dairy',
    'Others',
  ];

  static const List<String> _units = [
    'kg',
    'g',
    'piece',
    'bundle',
    'pack',
    'liter',
  ];

  // GETTERS
  bool get _isEditing {
    return widget.product != null;
  }

  // INIT
  @override
  void initState() {
    super.initState();

    final Product? product = widget.product;

    _nameController = TextEditingController(text: product?.name ?? '');

    _priceController = TextEditingController(
      text: product != null ? product.pricePerUnit.toStringAsFixed(2) : '',
    );

    _stockController = TextEditingController(
      text: product != null ? product.stockQty.toString() : '',
    );

    _descriptionController = TextEditingController(
      text: product?.description ?? '',
    );

    _category = product != null && _categories.contains(product.category)
        ? product.category
        : null;

    _unit = product != null && _units.contains(product.unit)
        ? product.unit
        : null;

    _harvestDate = product?.harvestDate;

    _availableForDelivery = product?.availableForDelivery ?? true;

    _imageUrl = product?.imageUrl ?? '';
  }

  // DISPOSE
  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    _stockController.dispose();
    _descriptionController.dispose();

    super.dispose();
  }

  // ==========================================================================
  // HARVEST DATE
  // ==========================================================================

  Future<void> _pickHarvestDate() async {
    final DateTime now = DateTime.now();

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _harvestDate ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 1),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(
              context,
            ).colorScheme.copyWith(primary: darkGreen),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _harvestDate = picked;
      });
    }
  }

  // ==========================================================================
  // PHOTO SHEET
  // ==========================================================================

  Future<void> _changePhoto() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 16, bottom: 4),
                child: Text(
                  'Change Product Photo',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),

              ListTile(
                leading: const Icon(
                  Icons.photo_camera_outlined,
                  color: darkGreen,
                ),
                title: const Text('Take Photo'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.camera);
                },
              ),

              ListTile(
                leading: const Icon(
                  Icons.photo_library_outlined,
                  color: darkGreen,
                ),
                title: const Text('Choose from Gallery'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickImage(ImageSource.gallery);
                },
              ),

              if (_imageUrl.isNotEmpty || _pickedImageFile != null)
                ListTile(
                  leading: const Icon(Icons.delete_outline, color: Colors.red),
                  title: const Text(
                    'Remove Photo',
                    style: TextStyle(color: Colors.red),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() {
                      _imageUrl = '';
                      _pickedImageFile = null;
                    });
                  },
                ),

              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  // ==========================================================================
  // FORMAT DATE
  // ==========================================================================

  String _formatDate(DateTime date) {
    const List<String> months = [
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

    return '${months[date.month - 1]} '
        '${date.day}, '
        '${date.year}';
  }

  // SAVE
  void _save() {
    if (!_isEditing) {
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
                child: const Text('Cancel', style: TextStyle(color: Colors.black54)),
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
    }

    final bool isValid = _formKey.currentState?.validate() ?? false;

    if (!isValid) {
      return;
    }

    if (_category == null) {
      _showError('Please select a category');

      return;
    }

    if (_unit == null) {
      _showError('Please select a unit');

      return;
    }

    final double? price = double.tryParse(_priceController.text.trim());

    final int? stock = int.tryParse(_stockController.text.trim());

    if (price == null || price < 0) {
      _showError('Please enter a valid price');

      return;
    }

    if (stock == null || stock < 0) {
      _showError('Please enter a valid stock quantity');

      return;
    }

    final Product product = Product(
      id: widget.product?.id ?? 0,
      name: _nameController.text.trim(),
      category: _category!,
      pricePerUnit: price,
      unit: _unit!,
      stockQty: stock,
      description: _descriptionController.text.trim(),
      harvestDate: _harvestDate,
      availableForDelivery: _availableForDelivery,
      isActive: widget.product?.isActive ?? true,
      imageUrl: _imageUrl,
    );

    // If editing existing product, persist directly through ProductRepository
    if (_isEditing && widget.product != null) {
      ProductRepository.instance.updateProduct(
        product,
        imagePath: _pickedImageFile?.path,
      ).then((_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Product updated successfully!')),
          );
        }
      }).catchError((e) {
        if (mounted) {
          _showError('Failed to update product: $e');
        }
      });
    }

    Navigator.pop(context, product);
  }

  // ==========================================================================
  // ERROR
  // ==========================================================================

  void _showError(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // ==========================================================================
  // BUILD
  // ==========================================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F3F3),

      body: SafeArea(
        child: Form(
          key: _formKey,

          child: Column(
            children: [
              _buildAppBar(),

              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                  children: [
                    _buildPhotoPicker(),

                    const SizedBox(height: 20),

                    _fieldLabel('Product Name'),

                    _textField(
                      controller: _nameController,
                      hint: 'e.g. Organic Tomatoes',
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Product name is required';
                        }

                        return null;
                      },
                    ),

                    const SizedBox(height: 16),

                    _fieldLabel('Category'),

                    _dropdownField(
                      value: _category,
                      hint: 'Select category',
                      items: _categories,
                      onChanged: (value) {
                        setState(() {
                          _category = value;
                        });
                      },
                    ),

                    const SizedBox(height: 16),

                    _fieldLabel('Price per unit'),

                    _textField(
                      controller: _priceController,
                      hint: '0.00',
                      prefixText: '₱ ',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Price is required';
                        }

                        final double? number = double.tryParse(value.trim());

                        if (number == null || number < 0) {
                          return 'Enter a valid price';
                        }

                        return null;
                      },
                    ),

                    const SizedBox(height: 16),

                    _fieldLabel('Unit'),

                    _dropdownField(
                      value: _unit,
                      hint: 'Select unit',
                      items: _units,
                      onChanged: (value) {
                        setState(() {
                          _unit = value;
                        });
                      },
                    ),

                    const SizedBox(height: 16),

                    _fieldLabel('Stock Quantity'),

                    _textField(
                      controller: _stockController,
                      hint: '0',
                      keyboardType: TextInputType.number,
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Stock quantity is required';
                        }

                        final int? number = int.tryParse(value.trim());

                        if (number == null || number < 0) {
                          return 'Enter a valid whole number';
                        }

                        return null;
                      },
                    ),

                    const SizedBox(height: 16),

                    _fieldLabel('Description'),

                    _textField(
                      controller: _descriptionController,
                      hint: 'Describe your product...',
                      maxLines: 3,
                    ),

                    const SizedBox(height: 16),

                    _fieldLabel('Harvest Date'),

                    _datePickerField(),

                    const SizedBox(height: 16),

                    _buildDeliverySwitch(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),

      bottomNavigationBar: _buildSaveButton(),
    );
  }

  // ==========================================================================
  // APP BAR
  // ==========================================================================

  Widget _buildAppBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, color: darkGreen),
            onPressed: () {
              Navigator.maybePop(context);
            },
          ),

          Text(
            _isEditing ? 'Edit Product' : 'Add Product',
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: darkGreen,
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================================
  // PHOTO PICKER
  // ==========================================================================

  Widget _buildPhotoPicker() {
    final bool hasFile = _pickedImageFile != null;
    final bool hasNetworkImage = _imageUrl.isNotEmpty;

    return GestureDetector(
      onTap: _changePhoto,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 170,
          width: double.infinity,
          color: Colors.grey.shade300,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (hasFile)
                Image.file(
                  _pickedImageFile!,
                  fit: BoxFit.cover,
                )
              else if (hasNetworkImage)
                Image.network(
                  _imageUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) {
                    return _photoPlaceholder();
                  },
                )
              else
                _photoPlaceholder(),

              Container(color: Colors.black.withValues(alpha: 0.25)),

              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.camera_alt_outlined,
                        color: Colors.black87,
                        size: 20,
                      ),
                    ),

                    const SizedBox(height: 8),

                    const Text(
                      'Change Product Photo',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _photoPlaceholder() {
    return Container(
      color: Colors.grey.shade300,
      child: const Icon(Icons.image_outlined, size: 40, color: Colors.grey),
    );
  }

  // ==========================================================================
  // FIELD LABEL
  // ==========================================================================

  Widget _fieldLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Colors.black87,
        ),
      ),
    );
  }

  // ==========================================================================
  // TEXT FIELD
  // ==========================================================================

  Widget _textField({
    required TextEditingController controller,
    String? hint,
    String? prefixText,
    TextInputType? keyboardType,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      maxLines: maxLines,
      validator: validator,
      decoration: _decoration(hint: hint, prefixText: prefixText),
    );
  }

  // ==========================================================================
  // DROPDOWN
  // ==========================================================================

  Widget _dropdownField({
    required String? value,
    required String hint,
    required List<String> items,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      decoration: _decoration(hint: hint),
      icon: const Icon(Icons.keyboard_arrow_down),
      items: items
          .map(
            (item) => DropdownMenuItem<String>(value: item, child: Text(item)),
          )
          .toList(),
      onChanged: onChanged,
    );
  }

  // ==========================================================================
  // DECORATION
  // ==========================================================================

  InputDecoration _decoration({String? hint, String? prefixText}) {
    return InputDecoration(
      hintText: hint,
      prefixText: prefixText,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: darkGreen),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Colors.redAccent),
      ),
    );
  }

  // ==========================================================================
  // DATE PICKER
  // ==========================================================================

  Widget _datePickerField() {
    return InkWell(
      onTap: _pickHarvestDate,
      borderRadius: BorderRadius.circular(10),
      child: InputDecorator(
        decoration: _decoration(hint: 'Select harvest date'),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _harvestDate != null
                  ? _formatDate(_harvestDate!)
                  : 'Select harvest date',
              style: TextStyle(
                color: _harvestDate != null
                    ? Colors.black87
                    : Colors.grey.shade600,
              ),
            ),

            const Icon(Icons.keyboard_arrow_down, color: Colors.black54),
          ],
        ),
      ),
    );
  }

  // ==========================================================================
  // DELIVERY SWITCH
  // ==========================================================================

  Widget _buildDeliverySwitch() {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Available for Delivery',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),

              const SizedBox(height: 2),

              Text(
                'Enable for doorstep and '
                'logistics partner pickups',
                style: TextStyle(fontSize: 11.5, color: Colors.grey[600]),
              ),
            ],
          ),
        ),

        Switch(
          value: _availableForDelivery,
          activeThumbColor: Colors.white,
          activeTrackColor: darkGreen,
          onChanged: (value) {
            setState(() {
              _availableForDelivery = value;
            });
          },
        ),
      ],
    );
  }

  // ==========================================================================
  // SAVE BUTTON
  // ==========================================================================

  Widget _buildSaveButton() {
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SizedBox(
        width: double.infinity,
        height: 52,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: darkGreen,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _save,
          child: Text(
            _isEditing ? 'Save Changes' : 'Add Product',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 15,
            ),
          ),
        ),
      ),
    );
  }
}
