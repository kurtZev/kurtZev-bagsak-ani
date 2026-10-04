import 'package:flutter/material.dart';

import '../../widgets/app_avatar.dart';
import '../../models/chat_conversation.dart';
import '../../services/chat_service.dart';
import 'chat_with_seller_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({super.key});

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  /// Rows animate in on the first load only, not each time they scroll back.
  final _entranceGate = EntranceGate();

  List<ChatConversation> _conversations = [];
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadConversations();
  }

  Future<void> _loadConversations() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final list = await chatService.getConversations();
      if (mounted) {
        setState(() {
          _conversations = list;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('[ConversationsScreen] Error: $e');
      if (mounted) {
        setState(() {
          _errorMessage = 'Could not load your chats.';
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: AppColors.surface,
        surfaceTintColor: AppColors.surface,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          tooltip: 'Back',
          icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
        ),
        title: const Text('Chat'),
        actions: [
          IconButton(
            onPressed: _loadConversations,
            tooltip: 'Refresh',
            icon: Icon(Icons.refresh, color: AppColors.primaryGreen, size: 26),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          // Skeleton on a cold load only; a pull-to-refresh keeps the list.
          child: _isLoading && _conversations.isEmpty
              ? SkeletonList(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: 8,
                  semanticLabel: 'Loading conversations',
                  separator: Divider(
                    height: 1,
                    color: AppColors.elevatedSurface,
                    indent: 72,
                  ),
                  itemBuilder: (_, _) => const SkeletonMessageTile(),
                )
              : _errorMessage != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.error_outline, size: 48, color: AppColors.secondaryText),
                            const SizedBox(height: 12),
                            Text(
                              _errorMessage!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppColors.primaryText, fontSize: 15),
                            ),
                            const SizedBox(height: 16),
                            ElevatedButton.icon(
                              onPressed: _loadConversations,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Try again'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _conversations.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.chat_bubble_outline, size: 60, color: AppColors.secondaryText),
                              const SizedBox(height: 12),
                              Text(
                                'No chats yet',
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.primaryText),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          color: AppColors.primaryGreen,
                          onRefresh: _loadConversations,
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: _conversations.length,
                            separatorBuilder: (context, index) => Divider(
                              height: 1,
                              color: AppColors.elevatedSurface,
                              indent: 72,
                            ),
                            itemBuilder: (context, index) {
                              final conv = _conversations[index];
                              return Entrance(stagger: true, animate: _entranceGate.animate, child: _buildConversationTile(conv));
                            },
                          ),
                        ),
        ),
      ),
    );
  }

  Widget _buildConversationTile(ChatConversation conv) {
    final hasUnread = conv.unreadCount > 0;
    final timeStr = conv.latestMessageTime != null ? _formatDate(conv.latestMessageTime!) : '';

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          UserAvatar(
            imageUrl: conv.otherUserImage,
            radius: 26,
            background: AppColors.elevatedSurface,
            foreground: AppColors.secondaryText,
          ),
          if (conv.otherUserRole == 'SELLER')
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: AppColors.primaryGreen,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.storefront, size: 13, color: AppColors.onPrimary),
              ),
            ),
        ],
      ),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              conv.displayName,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: hasUnread ? FontWeight.w700 : FontWeight.w600,
                color: AppColors.primaryText,
              ),
            ),
          ),
          if (timeStr.isNotEmpty)
            Text(
              timeStr,
              style: TextStyle(
                fontSize: 12,
                color: hasUnread ? AppColors.primaryGreen : AppColors.secondaryText,
                fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Row(
          children: [
            Expanded(
              child: Text(
                conv.latestMessageType == 'image'
                    ? '📷 Photo'
                    : (conv.latestMessageContent ?? 'No messages yet'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: hasUnread ? AppColors.primaryText : AppColors.secondaryText,
                  fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            if (hasUnread)
              Container(
                margin: const EdgeInsets.only(left: 8),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.primaryGreen,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  conv.unreadCount > 99 ? '99+' : conv.unreadCount.toString(),
                  style: TextStyle(
                    color: AppColors.onPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
      ),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChatWithSellerScreen(
              conversationId: conv.id,
              sellerName: conv.displayName,
              shopName: conv.shopName ?? conv.displayName,
              sellerImage: conv.otherUserImage,
              productId: conv.productId,
              productName: conv.productName,
              productPrice: conv.productPrice,
              productImage: conv.productImage,
            ),
          ),
        );
        _loadConversations();
      },
    );
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inDays == 0) {
      final hour = dt.hour > 12 ? dt.hour - 12 : (dt.hour == 0 ? 12 : dt.hour);
      final minute = dt.minute.toString().padLeft(2, '0');
      final period = dt.hour >= 12 ? 'PM' : 'AM';
      return '$hour:$minute $period';
    } else if (diff.inDays == 1) {
      return 'Yesterday';
    } else {
      return '${dt.month}/${dt.day}';
    }
  }
}
