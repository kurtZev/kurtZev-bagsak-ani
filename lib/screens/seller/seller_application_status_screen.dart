import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/api_service.dart';
import '../../services/auth_provider.dart';
import 'seller_dashboard_screen.dart';
import 'seller_registration_screen.dart';

class SellerApplicationStatusScreen extends StatefulWidget {
  const SellerApplicationStatusScreen({
    super.key,
    this.applicationNumber = 'BSA-SELLER-001',
    this.dateSubmitted = 'August 16, 2026',
  });

  final String applicationNumber;
  final String dateSubmitted;

  @override
  State<SellerApplicationStatusScreen> createState() =>
      _SellerApplicationStatusScreenState();
}

class _SellerApplicationStatusScreenState
    extends State<SellerApplicationStatusScreen> {
  // COLORS
  static const Color darkGreen = Color(0xFF1D5128);
  static const Color mediumGreen = Color(0xFF4E7B57);
  static const Color lightGreen = Color(0xFFF0F8F1);
  static const Color borderGreen = Color(0xFFDCE8DD);
  static const Color backgroundColor = Color(0xFFF8F9F8);
  static const Color grayText = Color(0xFF777777);
  static const Color lightGray = Color(0xFF999999);

  bool _isLoading = true;
  String _status = 'PENDING'; // 'PENDING', 'APPROVED', 'REJECTED'
  String _shopName = 'Your Farm';
  String _sellerTypeDisplay = 'Individual Local Farmer';
  String? _rejectionReason;
  String _dateSubmitted = '';

  @override
  void initState() {
    super.initState();
    _dateSubmitted = widget.dateSubmitted;
    _fetchApplicationStatus();
  }

  Future<void> _fetchApplicationStatus() async {
    setState(() => _isLoading = true);

    try {
      final response = await apiService.get('/api/seller/application-status/');
      if (response is Map<String, dynamic> && response['has_applied'] == true) {
        setState(() {
          _status = response['status']?.toString().toUpperCase() ?? 'PENDING';
          _shopName = response['shop_name']?.toString() ?? 'Your Farm';
          _sellerTypeDisplay = response['seller_type_display']?.toString() ?? 'Individual Local Farmer';
          _rejectionReason = response['rejection_reason']?.toString();
          if (response['created_at'] != null) {
            _dateSubmitted = response['created_at'].toString().split('T').first;
          }
          _isLoading = false;
        });
        return;
      }
    } catch (_) {}

    // Fallback from SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    final localStatus = prefs.getString('seller_application_status') ?? 'PENDING';
    final localFarm = prefs.getString('seller_farm_name') ?? 'Your Farm';

    setState(() {
      _status = localStatus;
      _shopName = localFarm;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F5),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Scaffold(
              backgroundColor: backgroundColor,
              body: Column(
                children: [
                  // APP BAR
                  Container(
                    height: 58,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(
                        bottom: BorderSide(color: Color(0xFFE7E7E7), width: 1),
                      ),
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: 16),
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            size: 18,
                            color: darkGreen,
                          ),
                        ),
                        const Expanded(
                          child: Center(
                            child: Padding(
                              padding: EdgeInsets.only(right: 48),
                              child: Text(
                                'Seller Application Status',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: darkGreen,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // MAIN CONTENT
                  Expanded(
                    child: _isLoading
                        ? const Center(
                            child: CircularProgressIndicator(color: darkGreen),
                          )
                        : RefreshIndicator(
                            color: darkGreen,
                            onRefresh: _fetchApplicationStatus,
                            child: SingleChildScrollView(
                              physics: const AlwaysScrollableScrollPhysics(
                                parent: BouncingScrollPhysics(),
                              ),
                              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                              child: Column(
                                children: [
                                  // Status Card
                                  _buildStatusCard(),

                                  const SizedBox(height: 16),

                                  // Application Progress Card
                                  _buildProgressCard(),

                                  const SizedBox(height: 20),

                                  // Action Button
                                  _buildActionButton(),

                                  const SizedBox(height: 16),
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
      ),
    );
  }

  // ==============================================================
  // STATUS CARD
  // ==============================================================
  Widget _buildStatusCard() {
    final isApproved = _status == 'APPROVED';
    final isRejected = _status == 'REJECTED';

    Color cardIconBg = lightGreen;
    Color cardIconColor = darkGreen;
    IconData cardIcon = Icons.access_time_filled_rounded;
    String title = 'Application Under Review';
    String message =
        'Your application for "$_shopName" ($_sellerTypeDisplay) is currently being reviewed by the BagSakAni Administration.';

    if (isApproved) {
      cardIconBg = const Color(0xFFDDF2E1);
      cardIconColor = const Color(0xFF2E7D32);
      cardIcon = Icons.check_circle_rounded;
      title = 'Application Approved!';
      message =
          'Congratulations! Your seller verification has been approved. You can now access your Seller Dashboard and start listing crops.';
    } else if (isRejected) {
      cardIconBg = const Color(0xFFFFECEC);
      cardIconColor = const Color(0xFFD32F2F);
      cardIcon = Icons.cancel_rounded;
      title = 'Application Needs Revision';
      message = _rejectionReason != null && _rejectionReason!.isNotEmpty
          ? 'Review feedback: "$_rejectionReason"'
          : 'Your application could not be verified. Please ensure your ID/Permit is clearly legible and re-apply.';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderGreen),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: cardIconBg,
              shape: BoxShape.circle,
            ),
            child: Icon(cardIcon, color: cardIconColor, size: 26),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: isRejected ? Colors.red.shade800 : darkGreen,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11.5, height: 1.4, color: grayText),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE9EDE9)),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('CATEGORY', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w600, color: lightGray)),
                  const SizedBox(height: 2),
                  Text(_sellerTypeDisplay, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF303530))),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text('DATE SUBMITTED', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w600, color: lightGray)),
                  const SizedBox(height: 2),
                  Text(_dateSubmitted.isNotEmpty ? _dateSubmitted : 'Recently', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF303530))),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==============================================================
  // PROGRESS CARD
  // ==============================================================
  Widget _buildProgressCard() {
    final isApproved = _status == 'APPROVED';
    final isRejected = _status == 'REJECTED';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderGreen),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Verification Timeline',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.bold,
              color: Color(0xFF303A31),
            ),
          ),
          const SizedBox(height: 12),
          _buildProgressItem(
            title: 'Application & ID Submitted',
            subtitle: 'Form and photo received by system',
            isCompleted: true,
            isLast: false,
          ),
          _buildProgressItem(
            title: 'Admin Verification Review',
            subtitle: isApproved
                ? 'Identity and farm location verified'
                : isRejected
                    ? 'Review completed with remarks'
                    : 'Currently in queue for review',
            isCompleted: isApproved || isRejected,
            isLast: false,
          ),
          _buildProgressItem(
            title: isApproved
                ? 'Seller Account Activated'
                : isRejected
                    ? 'Application Rejected'
                    : 'Account Activation',
            subtitle: isApproved
                ? 'Seller role assigned & store live'
                : isRejected
                    ? 'Requires revision & resubmission'
                    : 'Pending admin approval',
            isCompleted: isApproved,
            isLast: true,
          ),
        ],
      ),
    );
  }

  Widget _buildProgressItem({
    required String title,
    required String subtitle,
    required bool isCompleted,
    required bool isLast,
  }) {
    return SizedBox(
      height: isLast ? 40 : 46,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            child: Column(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: isCompleted ? lightGreen : const Color(0xFFF5F5F5),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isCompleted ? darkGreen : const Color(0xFFCCCCCC),
                      width: 1.2,
                    ),
                  ),
                  child: Icon(
                    isCompleted ? Icons.check_rounded : Icons.circle,
                    size: isCompleted ? 12 : 5,
                    color: isCompleted ? darkGreen : const Color(0xFF999999),
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 1.5,
                      color: isCompleted ? mediumGreen : const Color(0xFFE0E0E0),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isCompleted ? const Color(0xFF3A4B3D) : grayText,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 9, color: Color(0xFF8A8F8A)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==============================================================
  // ACTION BUTTON
  // ==============================================================
  Widget _buildActionButton() {
    if (_status == 'APPROVED') {
      return SizedBox(
        width: double.infinity,
        height: 44,
        child: ElevatedButton(
          onPressed: () async {
            await authProvider.switchMode('seller');
            if (context.mounted) {
              Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                  builder: (context) => const SellerDashboardScreen(),
                ),
              );
            }
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: darkGreen,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.dashboard_outlined, size: 18),
              SizedBox(width: 8),
              Text(
                'Go to Seller Dashboard',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      );
    }

    if (_status == 'REJECTED') {
      return SizedBox(
        width: double.infinity,
        height: 44,
        child: ElevatedButton(
          onPressed: () {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(
                builder: (context) => const SellerRegistrationScreen(),
              ),
            );
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: darkGreen,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.refresh_rounded, size: 18),
              SizedBox(width: 8),
              Text(
                'Edit & Re-Submit Application',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      );
    }

    // PENDING
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: OutlinedButton.icon(
        onPressed: _fetchApplicationStatus,
        icon: const Icon(Icons.sync_rounded, size: 17),
        label: const Text(
          'Refresh Application Status',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: darkGreen,
          side: const BorderSide(color: darkGreen, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}
