import 'package:flutter/material.dart';

import '../../services/address_service.dart';
import '../../models/address.dart';
import 'add_address_screen.dart';
import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/localization/l10n.dart';
class SelectAddressScreen extends StatefulWidget {
  const SelectAddressScreen({super.key});

  @override
  State<SelectAddressScreen> createState() => _SelectAddressScreenState();
}

class _SelectAddressScreenState extends State<SelectAddressScreen> {
  final AddressService _svc = addressService;

  @override
  void initState() {
    super.initState();
    _svc.addListener(_onServiceUpdate);
    _svc.fetchAddresses();
  }

  @override
  void dispose() {
    _svc.removeListener(_onServiceUpdate);
    super.dispose();
  }

  void _onServiceUpdate() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final svc = _svc;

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
                        tooltip: l10n.back,
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          l10n.myAddresses,
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => svc.fetchAddresses(),
                    color: AppColors.primaryGreen,
                    child: svc.addresses.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              const SizedBox(height: AppSpace.xxl),
                              // Loading, failed and empty are three different
                              // answers; only the last one is "no address".
                              if (svc.isLoading)
                                const Center(child: CircularProgressIndicator())
                              else if (svc.error != null)
                                StateView.offline(
                                  title: l10n.couldNotLoadYourAddresses,
                                  message: svc.error,
                                  onAction: () => svc.fetchAddresses(),
                                )
                              else
                                StateView.empty(
                                  title: l10n.noAddressYet,
                                  message: l10n.addOneSoTheSellerKnows,
                                  icon: Icons.location_on_outlined,
                                ),
                            ],
                          )
                        : ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                            itemCount: svc.addresses.length,
                            itemBuilder: (context, index) {
                              final Address a = svc.addresses[index];
                              final isSelected = svc.selected?.id == a.id;
                              return GestureDetector(
                                onTap: () {
                                  svc.select(a);
                                  setState(() {});
                                },
                                child: Container(
                                  margin: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                                  padding: const EdgeInsets.all(AppSpace.md),
                                  decoration: BoxDecoration(
                                    color: AppColors.surface,
                                    border: Border.all(
                                      color: isSelected
                                          ? AppColors.brightAccent
                                          : AppColors.border,
                                      width: isSelected ? 1.5 : 1.0,
                                    ),
                                    borderRadius: BorderRadius.circular(AppRadius.md),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Row(
                                              children: [
                                                Icon(
                                                  isSelected
                                                      ? Icons.radio_button_checked
                                                      : Icons.radio_button_unchecked,
                                                  size: 26,
                                                  color: isSelected
                                                      ? AppColors.brightAccent
                                                      : AppColors.secondaryText,
                                                ),
                                                const SizedBox(width: AppSpace.sm),
                                                Flexible(
                                                  child: Text(
                                                    a.fullName,
                                                    style: const TextStyle(
                                                      fontSize: AppTextSize.bodyLarge,
                                                      fontWeight: FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (a.isDefault)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: AppSpace.sm,
                                                vertical: AppSpace.xxs,
                                              ),
                                              decoration: BoxDecoration(
                                                color: AppColors.elevatedSurface,
                                                borderRadius:
                                                    BorderRadius.circular(AppRadius.xs),
                                              ),
                                              child: Text(
                                                l10n.main,
                                                style: TextStyle(
                                                  color: AppColors.brightAccent,
                                                  fontSize: AppTextSize.small,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: AppSpace.sm),
                                      Text(
                                        a.displayAddress,
                                        style: context.text.bodyMedium,
                                      ),
                                      const SizedBox(height: AppSpace.xs),
                                      Text(
                                        a.phone,
                                        style: TextStyle(fontSize: AppTextSize.body, color: AppColors.secondaryText),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.md),
                  child: Column(
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const AddAddressScreen(),
                              ),
                            );
                            svc.fetchAddresses();
                          },
                          icon: const Icon(Icons.add_rounded, size: 24),
                          label: Text(l10n.addAddress),
                        ),
                      ),
                      if (svc.addresses.isNotEmpty) ...[
                        const SizedBox(height: AppSpace.md),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: () {
                              Navigator.pop(context);
                            },
                            child: Text(l10n.done),
                          ),
                        ),
                      ],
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
}
