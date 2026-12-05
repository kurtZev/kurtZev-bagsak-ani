import 'package:flutter/material.dart';

import '../../widgets/app_avatar.dart';
import '../../models/chat_conversation.dart';
import '../../services/chat_service.dart';
import 'chat_with_seller_screen.dart';
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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
          _errorMessage = l10n.couldNotLoadYourChats;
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
          tooltip: l10n.back,
          icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
        ),
        title: Text(l10n.chat),
        actions: [
          IconButton(
            onPressed: _loadConversations,
            tooltip: l10n.refresh,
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
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                  itemCount: 8,
                  semanticLabel: l10n.loadingConversations,
                  separator: Divider(
                    height: 1,
                    color: AppColors.elevatedSurface,
                    indent: 72,
                  ),
                  itemBuilder: (_, _) => const SkeletonMessageTile(),
                )
              : _errorMessage != null
                  ? Center(
                      child: SingleChildScrollView(
                        child: StateView.error(
                          title: l10n.couldNotLoadYourChats2,
                          message: _errorMessage,
                          onAction: _loadConversations,
                        ),
                      ),
                    )
                  : _conversations.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                            child: StateView.empty(
                              title: l10n.noChatsYet,
                              message: l10n.tapChatOnAProductTo,
                              icon: Icons.chat_bubble_outline,
                            ),
                          ),
                        )
                      : RefreshIndicator(
                          color: AppColors.primaryGreen,
                          onRefresh: _loadConversations,
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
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
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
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
                padding: const EdgeInsets.all(AppSpace.xxs),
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
                fontSize: AppTextSize.bodyLarge,
                fontWeight: hasUnread ? FontWeight.w700 : FontWeight.w600,
                color: AppColors.primaryText,
              ),
            ),
          ),
          if (timeStr.isNotEmpty)
            Text(
              timeStr,
              style: TextStyle(
                fontSize: AppTextSize.caption,
                color: hasUnread ? AppColors.primaryGreen : AppColors.secondaryText,
                fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: AppSpace.xs),
        child: Row(
          children: [
            Expanded(
              child: Text(
                conv.latestMessageType == 'image'
                    ? l10n.sentAPhoto
                    : (conv.latestMessageContent ?? l10n.noMessagesYet),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppTextSize.body,
                  color: hasUnread ? AppColors.primaryText : AppColors.secondaryText,
                  fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            if (hasUnread)
              Container(
                margin: const EdgeInsets.only(left: AppSpace.sm),
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs),
                decoration: BoxDecoration(
                  color: AppColors.primaryGreen,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Text(
                  conv.unreadCount > 99 ? '99+' : conv.unreadCount.toString(),
                  style: TextStyle(
                    color: AppColors.onPrimary,
                    fontSize: AppTextSize.caption,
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
      final period = dt.hour >= 12 ? l10n.timePm : l10n.timeAm;
      return '$hour:$minute $period';
    } else if (diff.inDays == 1) {
      return l10n.yesterday;
    } else {
      return formatShortDate(dt);
    }
  }
}
