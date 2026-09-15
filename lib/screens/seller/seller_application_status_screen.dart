import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import 'seller_dashboard_screen.dart';
import 'seller_registration_screen.dart';

/// The signed-in user's seller application, exactly as the backend reports it
/// (GET /api/seller/application-status/). Nothing here is guessed: if the
/// request fails the screen says so and offers Try again.
class SellerApplicationStatusScreen extends StatefulWidget {
  const SellerApplicationStatusScreen({super.key});

  @override
  State<SellerApplicationStatusScreen> createState() =>
      _SellerApplicationStatusScreenState();
}

class _SellerApplicationStatusScreenState
    extends State<SellerApplicationStatusScreen> {
  static const Color darkGreen = Color(0xFF1D5128);
  static const Color lightGreen = Color(0xFFF0F8F1);
  static const Color borderGreen = Color(0xFFDCE8DD);
  static const Color textDark = Color(0xFF26352B);
  static const Color softText = Color(0xFF5C665F);

  bool _isLoading = true;
  String? _loadError;
  bool _hasApplied = false;
  String _status = '';
  String _shopName = '';
  String _sellerTypeDisplay = '';
  String _rejectionReason = '';
  DateTime? _dateSubmitted;

  @override
  void initState() {
    super.initState();
    _fetchApplicationStatus();
  }

  Future<void> _fetchApplicationStatus() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final response = await apiService.get('/api/seller/application-status/');
      if (!mounted) return;
      if (response is! Map<String, dynamic>) {
        throw const FormatException('Unexpected response');
      }
      setState(() {
        _hasApplied = response['has_applied'] == true;
        _status = response['status']?.toString().toUpperCase() ?? '';
        _shopName = response['shop_name']?.toString() ?? '';
        _sellerTypeDisplay = response['seller_type_display']?.toString() ?? '';
        _rejectionReason = response['rejection_reason']?.toString() ?? '';
        _dateSubmitted = DateTime.tryParse(response['created_at']?.toString() ?? '')?.toLocal();
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Could not load your application.';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F9F8),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),
            child: Column(
              children: [
                // APP BAR
                Container(
                  constraints: const BoxConstraints(minHeight: 60),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(bottom: BorderSide(color: Color(0xFFE7E7E7))),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(Icons.arrow_back_rounded, size: 26, color: darkGreen),
                      ),
                      const SizedBox(width: 4),
                      const Expanded(
                        child: Text(
                          'Seller application',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: darkGreen,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator(color: darkGreen))
                      : RefreshIndicator(
                          color: darkGreen,
                          onRefresh: _fetchApplicationStatus,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
                            children: [
                              if (_loadError != null)
                                _buildErrorCard()
                              else if (!_hasApplied)
                                _buildNotAppliedCard()
                              else ...[
                                _buildStatusCard(),
                                const SizedBox(height: 20),
                                _buildActionButton(),
                              ],
                            ],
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

  Widget _card({required List<Widget> children}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderGreen),
      ),
      child: Column(children: children),
    );
  }

  Widget _statusIcon(IconData icon, Color color, Color background) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: Icon(icon, color: color, size: 36),
    );
  }

  Widget _buildErrorCard() {
    return _card(children: [
      _statusIcon(Icons.wifi_off_rounded, Colors.orange, const Color(0xFFFFF3E0)),
      const SizedBox(height: 12),
      Text(
        _loadError!,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: textDark),
      ),
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: _fetchApplicationStatus,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Try again'),
        ),
      ),
    ]);
  }

  Widget _buildNotAppliedCard() {
    return _card(children: [
      _statusIcon(Icons.storefront_outlined, darkGreen, lightGreen),
      const SizedBox(height: 12),
      const Text(
        'No application yet',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: textDark),
      ),
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const SellerRegistrationScreen()),
            );
          },
          icon: const Icon(Icons.edit_note_rounded),
          label: const Text('Apply to sell'),
        ),
      ),
    ]);
  }

  Widget _buildStatusCard() {
    final isApproved = _status == 'APPROVED';
    final isRejected = _status == 'REJECTED';

    final String title;
    final Widget icon;
    if (isApproved) {
      title = 'Approved';
      icon = _statusIcon(Icons.check_circle_rounded, const Color(0xFF2E7D32), const Color(0xFFDDF2E1));
    } else if (isRejected) {
      title = 'Not approved';
      icon = _statusIcon(Icons.cancel_rounded, const Color(0xFFC62828), const Color(0xFFFFECEC));
    } else {
      title = 'Waiting for review';
      icon = _statusIcon(Icons.hourglass_top_rounded, const Color(0xFFB84A00), const Color(0xFFFFF3E0));
    }

    final date = _dateSubmitted;

    return _card(children: [
      icon,
      const SizedBox(height: 12),
      Text(
        title,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: isRejected ? const Color(0xFFB3261E) : darkGreen,
        ),
      ),
      if (isRejected && _rejectionReason.trim().isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(
          'Reason: ${_rejectionReason.trim()}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, height: 1.4, color: textDark),
        ),
      ],
      const SizedBox(height: 14),
      const Divider(height: 1),
      const SizedBox(height: 12),
      if (_shopName.isNotEmpty) _detailRow('Shop', _shopName),
      if (_sellerTypeDisplay.isNotEmpty) _detailRow('Type', _sellerTypeDisplay),
      if (date != null) _detailRow('Sent on', '${date.month}/${date.day}/${date.year}'),
    ]);
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(label, style: const TextStyle(fontSize: 15, color: softText)),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: textDark),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton() {
    if (_status == 'APPROVED') {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () async {
            await authProvider.switchMode('seller');
            if (!mounted) return;
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const SellerDashboardScreen()),
            );
          },
          icon: const Icon(Icons.storefront_rounded),
          label: const Text('Go to Seller Mode'),
        ),
      );
    }

    if (_status == 'REJECTED') {
      return SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: () {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (_) => const SellerRegistrationScreen()),
            );
          },
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Apply again'),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _fetchApplicationStatus,
        icon: const Icon(Icons.refresh_rounded, size: 22),
        label: const Text('Check again'),
      ),
    );
  }
}
