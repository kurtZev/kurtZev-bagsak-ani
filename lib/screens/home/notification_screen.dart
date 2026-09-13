import 'package:flutter/material.dart';
import '../../models/notification_item.dart';
import '../../services/notification_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key});

  static const Color darkGreen = Color(0xFF175B2A);
  static const Color textColor = Color(0xFF26352B);
  static const Color lightText = Color(0xFF667067);
  static const Color borderColor = Color(0xFFE2E9E3);

  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadNotifications();
  }

  Future<void> _loadNotifications() async {
    setState(() => _isLoading = true);
    await notificationService.fetchNotifications();
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _handleNotificationTap(NotificationItem item) async {
    if (!item.isRead) {
      await notificationService.markAsRead(item.id);
      if (mounted) setState(() {});
    }

    if (!mounted) return;
    await notificationService.handleNotificationTap(context, item);
  }

  void _showNotificationSettings() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => const _NotificationSettingsSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final notifications = notificationService.notifications;

    return Scaffold(
      backgroundColor: const Color(0xFFF5F7F5),
      body: SafeArea(
        child: Column(
          children: [
            // HEADER
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(12, 12, 16, 14),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      color: NotificationScreen.darkGreen,
                      size: 19,
                    ),
                  ),
                  const Expanded(
                    child: Text(
                      'Notifications',
                      style: TextStyle(
                        color: NotificationScreen.darkGreen,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Notification Settings',
                    onPressed: _showNotificationSettings,
                    icon: const Icon(
                      Icons.tune_rounded,
                      color: NotificationScreen.darkGreen,
                      size: 22,
                    ),
                  ),
                  if (notifications.any((n) => !n.isRead))
                    TextButton(
                      onPressed: () async {
                        await notificationService.markAllAsRead();
                        if (mounted) setState(() {});
                      },
                      child: const Text(
                        'Mark all read',
                        style: TextStyle(
                          color: NotificationScreen.darkGreen,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // NOTIFICATION LIST
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: NotificationScreen.darkGreen))
                  : notifications.isEmpty
                      ? _buildEmptyState()
                      : RefreshIndicator(
                          color: NotificationScreen.darkGreen,
                          onRefresh: _loadNotifications,
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: notifications.length,
                            separatorBuilder: (_, _) => const Divider(
                              height: 1,
                              color: NotificationScreen.borderColor,
                            ),
                            itemBuilder: (context, index) {
                              final notif = notifications[index];
                              return _buildNotificationTile(notif);
                            },
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF5EB),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.notifications_none_outlined,
              size: 48,
              color: NotificationScreen.darkGreen,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'No notifications yet',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: NotificationScreen.textColor,
            ),
          ),
          const SizedBox(height: 6),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              'You will receive smart notifications when nearby farmers post produce relevant to you.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: NotificationScreen.lightText,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationTile(NotificationItem notif) {
    IconData iconData;
    Color iconColor;
    Color iconBg;

    switch (notif.notificationType) {
      case 'ORDER_CONFIRMED':
      case 'ORDER_HARVESTED':
      case 'ORDER_SHIPPED':
      case 'ORDER_OUT_FOR_DELIVERY':
      case 'ORDER_DELIVERED':
      case 'ORDER_UPDATE':
        iconData = Icons.local_shipping_outlined;
        iconColor = const Color(0xFF1E88E5);
        iconBg = const Color(0xFFE3F2FD);
        break;
      case 'ORDER_CANCELLED':
        iconData = Icons.cancel_outlined;
        iconColor = const Color(0xFFE53935);
        iconBg = const Color(0xFFFFEBEE);
        break;
      case 'NEW_ORDER':
        iconData = Icons.receipt_long_outlined;
        iconColor = const Color(0xFF2E7D32);
        iconBg = const Color(0xFFE8F5E9);
        break;
      case 'NEW_CHAT_MESSAGE':
        iconData = Icons.chat_bubble_outline_rounded;
        iconColor = const Color(0xFF00897B);
        iconBg = const Color(0xFFE0F2F1);
        break;
      case 'BAGSAK_PRESYO':
        iconData = Icons.local_fire_department_rounded;
        iconColor = const Color(0xFFE65100);
        iconBg = const Color(0xFFFFF3E0);
        break;
      case 'PRODUCT_RECOMMENDATION':
        iconData = Icons.eco_outlined;
        iconColor = const Color(0xFF175B2A);
        iconBg = const Color(0xFFEAF5EB);
        break;
      case 'SUBSCRIPTION_RENEWAL_REMINDER':
      case 'SUBSCRIPTION_RENEWED':
      case 'SUBSCRIPTION_EXPIRED':
        iconData = Icons.stars_rounded;
        iconColor = const Color(0xFF8E24AA);
        iconBg = const Color(0xFFF3E5F5);
        break;
      default:
        iconData = Icons.notifications_active_outlined;
        iconColor = const Color(0xFFF59E0B);
        iconBg = const Color(0xFFFEF3C7);
    }

    return InkWell(
      onTap: () => _handleNotificationTap(notif),
      child: Container(
        color: notif.isRead ? Colors.white : const Color(0xFFF0F7F2),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Icon
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: iconBg,
                shape: BoxShape.circle,
              ),
              child: Icon(iconData, color: iconColor, size: 22),
            ),
            const SizedBox(width: 14),

            // Content
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          notif.title,
                          style: TextStyle(
                            color: NotificationScreen.textColor,
                            fontSize: 14,
                            fontWeight: notif.isRead ? FontWeight.w600 : FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        notif.timeAgo,
                        style: const TextStyle(
                          color: NotificationScreen.lightText,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    notif.message,
                    style: const TextStyle(
                      color: NotificationScreen.lightText,
                      fontSize: 13,
                      height: 1.3,
                    ),
                  ),
                  if (notif.formattedDistance != null || notif.distanceTier.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (notif.formattedDistance != null)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEAF5EB),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFC7E2CC)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.near_me, size: 10, color: NotificationScreen.darkGreen),
                                const SizedBox(width: 3),
                                Text(
                                  notif.formattedDistance!,
                                  style: const TextStyle(
                                    color: NotificationScreen.darkGreen,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (notif.distanceTier.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: Colors.grey.shade300),
                            ),
                            child: Text(
                              notif.distanceTier,
                              style: TextStyle(
                                color: Colors.grey.shade700,
                                fontSize: 10,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // Unread dot
            if (!notif.isRead) ...[
              const SizedBox(width: 8),
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(top: 6),
                decoration: const BoxDecoration(
                  color: NotificationScreen.darkGreen,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NotificationSettingsSheet extends StatefulWidget {
  const _NotificationSettingsSheet();

  @override
  State<_NotificationSettingsSheet> createState() => _NotificationSettingsSheetState();
}

class _NotificationSettingsSheetState extends State<_NotificationSettingsSheet> {
  bool _isLoading = true;
  bool _isSaving = false;

  bool _pushNotifications = true;
  bool _orderUpdates = true;
  bool _chatMessages = true;
  bool _bagsakPresyo = true;
  bool _productRecommendations = true;
  bool _subscriptionAlerts = true;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await notificationService.fetchPreferences();
      if (prefs != null && mounted) {
        setState(() {
          _pushNotifications = prefs['push_notifications'] ?? true;
          _orderUpdates = prefs['order_updates'] ?? true;
          _chatMessages = prefs['chat_messages'] ?? true;
          _bagsakPresyo = prefs['bagsak_presyo'] ?? true;
          _productRecommendations = prefs['product_recommendations'] ?? true;
          _subscriptionAlerts = prefs['subscription_alerts'] ?? true;
          _isLoading = false;
        });
        return;
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _updatePreference(String key, bool value) async {
    setState(() => _isSaving = true);
    final success = await notificationService.updatePreferences({key: value});
    if (mounted) {
      setState(() => _isSaving = false);
      if (!success) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          const SnackBar(content: Text('Failed to update preference')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
        left: 20,
        right: 20,
        top: 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Notification Settings',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: NotificationScreen.textColor,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Choose what alerts you receive on this device',
            style: TextStyle(
              fontSize: 13,
              color: NotificationScreen.lightText,
            ),
          ),
          const SizedBox(height: 16),
          if (_isLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(24.0),
                child: CircularProgressIndicator(color: NotificationScreen.darkGreen),
              ),
            )
          else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: NotificationScreen.darkGreen,
              title: const Text('Allow Push Notifications', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Master toggle for all device alerts', style: TextStyle(fontSize: 12)),
              value: _pushNotifications,
              onChanged: _isSaving
                  ? null
                  : (val) {
                      setState(() => _pushNotifications = val);
                      _updatePreference('push_notifications', val);
                    },
            ),
            const Divider(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: NotificationScreen.darkGreen,
              title: const Text('Order Updates', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Status updates, confirmed, shipped, and delivered orders', style: TextStyle(fontSize: 12)),
              value: _orderUpdates,
              onChanged: (_isSaving || !_pushNotifications)
                  ? null
                  : (val) {
                      setState(() => _orderUpdates = val);
                      _updatePreference('order_updates', val);
                    },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: NotificationScreen.darkGreen,
              title: const Text('Chat Messages', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('New direct messages from buyers and sellers', style: TextStyle(fontSize: 12)),
              value: _chatMessages,
              onChanged: (_isSaving || !_pushNotifications)
                  ? null
                  : (val) {
                      setState(() => _chatMessages = val);
                      _updatePreference('chat_messages', val);
                    },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: NotificationScreen.darkGreen,
              title: const Text('Bagsak Presyo Alerts', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('High discount deals and flash harvest sales nearby', style: TextStyle(fontSize: 12)),
              value: _bagsakPresyo,
              onChanged: (_isSaving || !_pushNotifications)
                  ? null
                  : (val) {
                      setState(() => _bagsakPresyo = val);
                      _updatePreference('bagsak_presyo', val);
                    },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: NotificationScreen.darkGreen,
              title: const Text('Product Recommendations', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Fresh harvest alerts curated for your location and taste', style: TextStyle(fontSize: 12)),
              value: _productRecommendations,
              onChanged: (_isSaving || !_pushNotifications)
                  ? null
                  : (val) {
                      setState(() => _productRecommendations = val);
                      _updatePreference('product_recommendations', val);
                    },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: NotificationScreen.darkGreen,
              title: const Text('Subscription Alerts', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Farmer tier renewal reminders and status changes', style: TextStyle(fontSize: 12)),
              value: _subscriptionAlerts,
              onChanged: (_isSaving || !_pushNotifications)
                  ? null
                  : (val) {
                      setState(() => _subscriptionAlerts = val);
                      _updatePreference('subscription_alerts', val);
                    },
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
