import 'package:flutter/material.dart';
import '../../models/address.dart';
import '../../services/address_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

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
          const SnackBar(content: Text('Could not save the address. Please try again.')),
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
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        style: const TextStyle(fontSize: 16),
        decoration: InputDecoration(labelText: label),
        validator: required
            ? (v) => v == null || v.trim().isEmpty ? 'Please fill this in' : null
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const softBorder = Color(0xFFD9E5DC);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 700),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.maybePop(context),
                        tooltip: 'Back',
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: darkGreen,
                          size: 26,
                        ),
                      ),
                      const Expanded(
                        child: Text(
                          'Add address',
                          style: TextStyle(
                            color: darkGreen,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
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
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3F8F4),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: softBorder),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Flexible(
                                  child: Text(
                                    'Use as my main address',
                                    style: TextStyle(fontSize: 15),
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
                          const SizedBox(height: 18),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: _isSaving ? null : _saveAddress,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: darkGreen,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                child: _isSaving
                                    ? const SizedBox(
                                        height: 20,
                                        width: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          valueColor:
                                              AlwaysStoppedAnimation<Color>(
                                                  Colors.white),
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
