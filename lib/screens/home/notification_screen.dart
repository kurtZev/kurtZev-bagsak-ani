import 'package:flutter/material.dart';
import '../../models/notification_item.dart';
import '../../services/notification_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key});


  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  /// Rows animate in on the first load only, not each time they scroll back.
  final _entranceGate = EntranceGate();

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    // After the first frame: the fetch notifies the shared service, and the
    // unread badge in the top bar is already listening to it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadNotifications();
    });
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

  void _showNotificationSettings() => NotificationSettingsSheet.show(context);

  @override
  Widget build(BuildContext context) {
    final notifications = notificationService.notifications;

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      body: SafeArea(
        child: Column(
          children: [
            // HEADER
            Container(
              color: AppColors.surface,
              padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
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
                      'Notifications',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.primaryGreen,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Notification settings',
                    onPressed: _showNotificationSettings,
                    icon: Icon(
                      Icons.settings_outlined,
                      color: AppColors.primaryGreen,
                      size: 26,
                    ),
                  ),
                ],
              ),
            ),

            if (notifications.any((n) => !n.isRead))
              Container(
                width: double.infinity,
                color: AppColors.surface,
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
                child: TextButton.icon(
                  onPressed: () async {
                    await notificationService.markAllAsRead();
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.done_all_rounded, size: 22),
                  label: const Text('Mark all as read'),
                ),
              ),

            // NOTIFICATION LIST
            Expanded(
              // Skeleton only on a cold load: notifications already held by the
              // shared service stay on screen while a refresh runs.
              child: _isLoading && notifications.isEmpty
                  ? SkeletonList(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: 7,
                      semanticLabel: 'Loading notifications',
                      separator: Divider(height: 1, color: AppColors.border),
                      itemBuilder: (_, _) => const SkeletonNotificationTile(),
                    )
                  : notifications.isEmpty
                      ? _buildEmptyState()
                      : RefreshIndicator(
                          color: AppColors.primaryGreen,
                          onRefresh: _loadNotifications,
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: notifications.length,
                            separatorBuilder: (_, _) => Divider(
                              height: 1,
                              color: AppColors.border,
                            ),
                            itemBuilder: (context, index) {
                              final notif = notifications[index];
                              return Entrance(stagger: true, animate: _entranceGate.animate, child: _buildNotificationTile(notif));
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
              color: AppColors.elevatedSurface,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.notifications_none_outlined,
              size: 48,
              color: AppColors.primaryGreen,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'No notifications yet',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: AppColors.primaryText,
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
        iconColor = AppColors.brightAccent;
        iconBg = AppColors.elevatedSurface;
        break;
      case 'ORDER_CANCELLED':
        iconData = Icons.cancel_outlined;
        iconColor = AppColors.error;
        iconBg = AppColors.errorSoft;
        break;
      case 'NEW_ORDER':
        iconData = Icons.receipt_long_outlined;
        iconColor = AppColors.primaryGreen;
        iconBg = AppColors.elevatedSurface;
        break;
      case 'NEW_CHAT_MESSAGE':
        iconData = Icons.chat_bubble_outline_rounded;
        iconColor = AppColors.brightAccent;
        iconBg = AppColors.elevatedSurface;
        break;
      case 'BAGSAK_PRESYO':
        iconData = Icons.local_fire_department_rounded;
        iconColor = AppColors.warning;
        iconBg = AppColors.warningSoft;
        break;
      case 'PRODUCT_RECOMMENDATION':
        iconData = Icons.eco_outlined;
        iconColor = AppColors.primaryGreen;
        iconBg = AppColors.elevatedSurface;
        break;
      case 'SUBSCRIPTION_RENEWAL_REMINDER':
      case 'SUBSCRIPTION_RENEWED':
      case 'SUBSCRIPTION_EXPIRED':
        iconData = Icons.stars_rounded;
        iconColor = AppColors.lightAccent;
        iconBg = AppColors.elevatedSurface;
        break;
      default:
        iconData = Icons.notifications_active_outlined;
        iconColor = AppColors.warning;
        iconBg = AppColors.warningSoft;
    }

    return InkWell(
      onTap: () => _handleNotificationTap(notif),
      child: Container(
        color: notif.isRead ? AppColors.surface : AppColors.elevatedSurface,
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
              child: Icon(iconData, color: iconColor, size: 24),
            ),
            const SizedBox(width: 12),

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
                            color: AppColors.primaryText,
                            fontSize: 15,
                            fontWeight: notif.isRead ? FontWeight.w600 : FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        notif.timeAgo,
                        style: TextStyle(
                          color: AppColors.secondaryText,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    notif.message,
                    style: TextStyle(
                      color: AppColors.primaryText,
                      fontSize: 14,
                      height: 1.35,
                    ),
                  ),
                  if (notif.formattedDistance != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.location_on_outlined, size: 18, color: AppColors.primaryGreen),
                        const SizedBox(width: 3),
                        Text(
                          notif.formattedDistance!,
                          style: TextStyle(
                            color: AppColors.primaryGreen,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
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
                width: 10,
                height: 10,
                margin: const EdgeInsets.only(top: 6),
                decoration: BoxDecoration(
                  color: AppColors.primaryGreen,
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

/// The notification switches, saved to the account. Opened from the
/// Notifications screen and from Settings.
class NotificationSettingsSheet extends StatefulWidget {
  const NotificationSettingsSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => const NotificationSettingsSheet(),
    );
  }

  @override
  State<NotificationSettingsSheet> createState() => _NotificationSettingsSheetState();
}

class _NotificationSettingsSheetState extends State<NotificationSettingsSheet> {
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
          const SnackBar(content: Text('Could not save. Please try again.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
        left: 20,
        right: 12,
        top: 12,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Notification settings',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryText,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close, size: 28),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (_isLoading)
            Center(
              child: Padding(
                padding: EdgeInsets.all(24.0),
                child: CircularProgressIndicator(color: AppColors.primaryGreen),
              ),
            )
          else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: AppColors.primaryGreen,
              title: const Text('Allow notifications'),
              subtitle: const Text('Turns all alerts on or off'),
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
              activeThumbColor: AppColors.primaryGreen,
              title: const Text('Orders'),
              subtitle: const Text('When your order changes'),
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
              activeThumbColor: AppColors.primaryGreen,
              title: const Text('Chat'),
              subtitle: const Text('New messages'),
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
              activeThumbColor: AppColors.primaryGreen,
              title: const Text('Bagsak Presyo deals'),
              subtitle: const Text('Big discounts nearby'),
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
              activeThumbColor: AppColors.primaryGreen,
              title: const Text('Suggested products'),
              subtitle: const Text('Fresh harvest near you'),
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
              activeThumbColor: AppColors.primaryGreen,
              title: const Text('Seller plan'),
              subtitle: const Text('Renewal reminders'),
              value: _subscriptionAlerts,
              onChanged: (_isSaving || !_pushNotifications)
                  ? null
                  : (val) {
                      setState(() => _subscriptionAlerts = val);
                      _updatePreference('subscription_alerts', val);
                    },
            ),
          ],
          const SizedBox(height: 16),
        ],
      ),
      ),
    );
  }
}
