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
  String region = 'Metro Manila';
  String city = 'Quezon City';
  String barangay = 'Diliman';
  bool isDefault = false;
  bool _isSaving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _street.dispose();
    _postal.dispose();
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
        province: region,
        region: region,
        city: city,
        barangay: barangay,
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
          SnackBar(content: Text('Failed to save address: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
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
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: darkGreen,
                        ),
                        splashRadius: 20,
                      ),
                      const Expanded(
                        child: Text(
                          'Add New Address',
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
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          TextFormField(
                            controller: _name,
                            decoration: const InputDecoration(
                              labelText: 'Full Name',
                            ),
                            validator: (v) =>
                                v == null || v.isEmpty ? 'Required' : null,
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _phone,
                            decoration: const InputDecoration(
                              labelText: 'Phone Number',
                            ),
                            validator: (v) =>
                                v == null || v.isEmpty ? 'Required' : null,
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField(
                            initialValue: region,
                            decoration: const InputDecoration(
                              labelText: 'Region',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'Metro Manila',
                                child: Text('Metro Manila'),
                              ),
                              DropdownMenuItem(
                                value: 'Benguet',
                                child: Text('Benguet'),
                              ),
                              DropdownMenuItem(
                                value: 'Cavite',
                                child: Text('Cavite'),
                              ),
                              DropdownMenuItem(
                                value: 'Laguna',
                                child: Text('Laguna'),
                              ),
                            ],
                            onChanged: (v) =>
                                setState(() => region = v as String),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField(
                            initialValue: city,
                            decoration: const InputDecoration(
                              labelText: 'City / Municipality',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'Quezon City',
                                child: Text('Quezon City'),
                              ),
                              DropdownMenuItem(
                                value: 'Baguio City',
                                child: Text('Baguio City'),
                              ),
                              DropdownMenuItem(
                                value: 'Manila',
                                child: Text('Manila'),
                              ),
                              DropdownMenuItem(
                                value: 'Makati',
                                child: Text('Makati'),
                              ),
                            ],
                            onChanged: (v) =>
                                setState(() => city = v as String),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField(
                            initialValue: barangay,
                            decoration: const InputDecoration(
                              labelText: 'Barangay',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'Diliman',
                                child: Text('Diliman'),
                              ),
                              DropdownMenuItem(
                                value: 'Session Road',
                                child: Text('Session Road'),
                              ),
                              DropdownMenuItem(
                                value: 'San Antonio',
                                child: Text('San Antonio'),
                              ),
                              DropdownMenuItem(
                                value: 'Bel-Air',
                                child: Text('Bel-Air'),
                              ),
                            ],
                            onChanged: (v) =>
                                setState(() => barangay = v as String),
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _street,
                            decoration: const InputDecoration(
                              labelText: 'Street Address',
                            ),
                            validator: (v) =>
                                v == null || v.isEmpty ? 'Required' : null,
                          ),
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _postal,
                            decoration: const InputDecoration(
                              labelText: 'Postal Code',
                            ),
                            validator: (v) =>
                                v == null || v.isEmpty ? 'Required' : null,
                          ),
                          const SizedBox(height: 12),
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
                                Flexible(
                                  child: const Text('Set as Default Address'),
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
                                    : const Text('Save Address'),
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
