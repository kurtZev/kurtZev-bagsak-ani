import 'package:flutter/material.dart';

import '../../widgets/app_avatar.dart';
import '../../models/chat_conversation.dart';
import '../../services/chat_service.dart';
import 'chat_with_seller_screen.dart';

class ConversationsScreen extends StatefulWidget {
  const ConversationsScreen({super.key});

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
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
          _errorMessage = 'Unable to load conversations. Please try again.';
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const primary = Color(0xFF185C26);

    return Scaffold(
      backgroundColor: const Color(0xFFF7FAF8),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_ios_new, size: 19, color: Color(0xFF173D20)),
        ),
        title: const Text(
          'Messages',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Color(0xFF252B27),
          ),
        ),
        actions: [
          IconButton(
            onPressed: _loadConversations,
            icon: const Icon(Icons.refresh, color: Color(0xFF173D20), size: 20),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: _isLoading
              ? const Center(child: CircularProgressIndicator(color: primary))
              : _errorMessage != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.error_outline, size: 48, color: Colors.grey),
                            const SizedBox(height: 12),
                            Text(_errorMessage!, style: const TextStyle(color: Color(0xFF6E7870))),
                            const SizedBox(height: 16),
                            ElevatedButton(
                              onPressed: _loadConversations,
                              style: ElevatedButton.styleFrom(backgroundColor: primary),
                              child: const Text('Retry', style: TextStyle(color: Colors.white)),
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
                              Icon(Icons.chat_outlined, size: 54, color: Colors.grey.shade300),
                              const SizedBox(height: 12),
                              const Text(
                                'No messages yet',
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Color(0xFF252B27)),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Connect with buyers and local farmers to start chatting.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, color: Color(0xFF89918C)),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          color: primary,
                          onRefresh: _loadConversations,
                          child: ListView.separated(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: _conversations.length,
                            separatorBuilder: (context, index) => const Divider(
                              height: 1,
                              color: Color(0xFFF0F4F1),
                              indent: 72,
                            ),
                            itemBuilder: (context, index) {
                              final conv = _conversations[index];
                              return _buildConversationTile(conv);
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          UserAvatar(
            imageUrl: conv.otherUserImage,
            radius: 24,
            background: const Color(0xFFE4EEE6),
            foreground: const Color(0xFF6E8872),
          ),
          if (conv.otherUserRole == 'SELLER')
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(
                  color: Color(0xFF185C26),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.storefront, size: 10, color: Colors.white),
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
                fontSize: 14,
                fontWeight: hasUnread ? FontWeight.w700 : FontWeight.w600,
                color: const Color(0xFF252B27),
              ),
            ),
          ),
          if (timeStr.isNotEmpty)
            Text(
              timeStr,
              style: TextStyle(
                fontSize: 10,
                color: hasUnread ? const Color(0xFF185C26) : const Color(0xFF89918C),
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
                  fontSize: 12,
                  color: hasUnread ? const Color(0xFF252B27) : const Color(0xFF89918C),
                  fontWeight: hasUnread ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
            if (hasUnread)
              Container(
                margin: const EdgeInsets.only(left: 8),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF185C26),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  conv.unreadCount > 99 ? '99+' : conv.unreadCount.toString(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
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
              productName: conv.productName ?? 'Produce',
              productPrice: conv.productPrice ?? '',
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
