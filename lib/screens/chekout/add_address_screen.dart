import 'package:flutter/material.dart';
import '../../models/address.dart';
import '../../services/address_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
class AddAddressScreen extends StatefulWidget {
  const AddAddressScreen({super.key});

  @override
  State<AddAddressScreen> createState() => _AddAddressScreenState();
}

class _AddAddressScreenState extends State<AddAddressScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _street = TextEditingController();
  final _postal = TextEditingController();
  // Typed in rather than picked from a short fixed list, which only held
  // Metro Manila / Benguet places and none of the towns BagsakAni serves.
  final _barangay = TextEditingController();
  final _city = TextEditingController();
  final _province = TextEditingController(text: 'Iloilo');
  bool isDefault = false;
  bool _isSaving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _street.dispose();
    _postal.dispose();
    _barangay.dispose();
    _city.dispose();
    _province.dispose();
    super.dispose();
  }

  Future<void> _saveAddress() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    try {
      final a = Address(
        id: '',
        fullName: _name.text.trim(),
        phone: _phone.text.trim(),
        province: _province.text.trim(),
        city: _city.text.trim(),
        barangay: _barangay.text.trim(),
        street: _street.text.trim(),
        postalCode: _postal.text.trim(),
        isDefault: isDefault,
      );
      await addressService.add(a, makeDefault: isDefault);
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          SnackBar(
          content: Text('Could not save the address. Please try again.'),
          backgroundColor: AppColors.error,
        ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool required = false,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.lg),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        style: const TextStyle(fontSize: AppTextSize.bodyLarge),
        decoration: InputDecoration(labelText: label),
        validator: required
            ? (v) => v == null || v.trim().isEmpty ? 'Please fill this in' : null
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.sm, AppSpace.sm, AppSpace.sm),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        tooltip: 'Back',
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          'Add address',
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          _field(_name, 'Name', required: true),
                          _field(
                            _phone,
                            'Phone number',
                            required: true,
                            keyboardType: TextInputType.phone,
                          ),
                          _field(_street, 'House no., street or purok', required: true),
                          _field(_barangay, 'Barangay', required: true),
                          _field(_city, 'Town or city', required: true),
                          _field(_province, 'Province', required: true),
                          _field(
                            _postal,
                            'Postal code',
                            required: true,
                            keyboardType: TextInputType.number,
                          ),
                          const SizedBox(height: AppSpace.xs),
                          Container(
                            padding: const EdgeInsets.all(AppSpace.md),
                            decoration: BoxDecoration(
                              color: AppColors.inputBackground,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Flexible(
                                  child: Text(
                                    'Use as my main address',
                                    style: TextStyle(fontSize: AppTextSize.body),
                                  ),
                                ),
                                Switch(
                                  value: isDefault,
                                  onChanged: (v) =>
                                      setState(() => isDefault = v),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpace.lg),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: _isSaving ? null : _saveAddress,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
                                child: _isSaving
                                    ? SizedBox(
                                        height: 20,
                                        width: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          valueColor:
                                              AlwaysStoppedAnimation<Color>(
                                                  AppColors.onPrimary),
                                        ),
                                      )
                                    : const Text('Save address'),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
