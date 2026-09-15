import '../../services/seller_tools_service.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../widgets/app_avatar.dart';
import 'package:provider/provider.dart';
import '../../models/chat_message.dart';
import '../../services/api_service.dart';
import '../../services/chat_provider.dart';
import '../../services/chat_service.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

class ChatWithSellerScreen extends StatefulWidget {
  final int? conversationId;
  /// User id of the other participant. Works in both directions, so a seller
  /// can open a chat with a buyer. Unlike [sellerId] this is never a
  /// SellerProfile id.
  final int? participantId;
  final int? sellerId;
  final int? farmerId;
  final String sellerName;
  final String shopName;
  final String? sellerImage;
  final int? productId;
  final String? productName;
  final String? productPrice;
  final String? productImage;

  const ChatWithSellerScreen({
    super.key,
    this.conversationId,
    this.participantId,
    this.sellerId,
    this.farmerId,
    this.sellerName = 'Mang Mar',
    this.shopName = "Mang Mario's Farm",
    this.sellerImage,
    this.productId,
    this.productName = 'Organic Tomatoes',
    this.productPrice = '₱80 / kg',
    this.productImage,
  });

  @override
  State<ChatWithSellerScreen> createState() => _ChatWithSellerScreenState();
}

class _ChatWithSellerScreenState extends State<ChatWithSellerScreen> {
  int? _resolvedConversationId;
  int? _currentUserId;
  bool _isResolving = true;
  String? _resolveError;

  @override
  void initState() {
    super.initState();
    _resolveConversation();
  }

  Future<void> _resolveConversation() async {
    setState(() {
      _isResolving = true;
      _resolveError = null;
    });

    try {
      final user = await ApiService().getUser();
      if (user != null) {
        _currentUserId = user['id'] is int ? user['id'] as int : int.tryParse(user['id']?.toString() ?? '');
      }

      if (widget.conversationId != null && widget.conversationId! > 0) {
        _resolvedConversationId = widget.conversationId;
      } else {
        // Resolve or create via REST
        final conv = await chatService.getOrCreateConversation(
          participantId: widget.participantId,
          sellerId: widget.sellerId,
          farmerId: widget.farmerId,
          productId: widget.productId,
        );
        _resolvedConversationId = conv.id;
      }
    } catch (e) {
      debugPrint('[ChatScreen] Error resolving conversation: $e');
      // Surface why it failed rather than one catch-all string. The full
      // request/response trace is logged by ChatService.
      _resolveError = ChatService.describeStartFailure(e);
    } finally {
      if (mounted) {
        setState(() {
          _isResolving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isResolving) {
      return Scaffold(
        backgroundColor: const Color(0xFFF7FAF8),
        appBar: AppBar(
          elevation: 0,
          backgroundColor: Colors.white,
          leading: IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back_ios_new, size: 19, color: Color(0xFF173D20)),
          ),
          title: Text(
            widget.sellerName,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Color(0xFF252B27)),
          ),
        ),
        body: const Center(
          child: CircularProgressIndicator(color: Color(0xFF185C26)),
        ),
      );
    }

    if (_resolveError != null || _resolvedConversationId == null) {
      return Scaffold(
        backgroundColor: const Color(0xFFF7FAF8),
        appBar: AppBar(
          elevation: 0,
          backgroundColor: Colors.white,
          leading: IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back_ios_new, size: 19, color: Color(0xFF173D20)),
          ),
          title: Text(widget.sellerName),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48, color: Colors.grey),
                const SizedBox(height: 12),
                Text(
                  _resolveError ?? 'Unable to connect to chat.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Color(0xFF6E7870), fontSize: 13),
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _resolveConversation,
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF185C26)),
                  child: const Text('Retry', style: TextStyle(color: Colors.white)),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ChangeNotifierProvider(
      create: (_) => ChatProvider(
        conversationId: _resolvedConversationId!,
        currentUserId: _currentUserId,
      ),
      child: _ChatScreenContent(
        sellerName: widget.sellerName,
        shopName: widget.shopName,
        sellerImage: widget.sellerImage,
        productName: widget.productName,
        productPrice: widget.productPrice,
        productImage: widget.productImage,
        conversationId: _resolvedConversationId,
        productId: widget.productId,
        // Suggestions are for a buyer who started this chat with a seller.
        showSuggestions: widget.productId != null || widget.sellerId != null || widget.farmerId != null,
      ),
    );
  }
}

class _ChatScreenContent extends StatefulWidget {
  final String sellerName;
  final String shopName;
  final String? sellerImage;
  final String? productName;
  final String? productPrice;
  final String? productImage;

  final int? conversationId;
  final int? productId;
  final bool showSuggestions;

  const _ChatScreenContent({
    required this.sellerName,
    required this.shopName,
    this.sellerImage,
    this.productName,
    this.productPrice,
    this.productImage,
    this.conversationId,
    this.productId,
    this.showSuggestions = false,
  });

  @override
  State<_ChatScreenContent> createState() => _ChatScreenContentState();
}

class _ChatScreenContentState extends State<_ChatScreenContent> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();
  List<String> _suggestions = const [];

  @override
  void initState() {
    super.initState();
    if (widget.showSuggestions) _loadSuggestions();
  }

  Future<void> _loadSuggestions() async {
    try {
      final list = await sellerToolsService.messageSuggestions(
        productId: widget.productId,
        conversationId: widget.productId == null ? widget.conversationId : null,
      );
      if (mounted) setState(() => _suggestions = list);
    } catch (_) {
      // Suggestions are optional; the chat works without them.
    }
  }

  /// Puts a suggestion in the message box. It is never sent automatically —
  /// the buyer can edit it and presses Send themselves.
  void _useSuggestion(String text) {
    _textController.text = text;
    _textController.selection = TextSelection.collapsed(offset: text.length);
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent + 80,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  void _sendMessage() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    final provider = context.read<ChatProvider>();
    provider.sendText(text);
    _textController.clear();
    Future.delayed(const Duration(milliseconds: 100), _scrollToBottom);
  }

  Future<void> _pickAndSendImage(ImageSource source) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (file == null || !mounted) return;

      _showImagePreviewDialog(file.path);
    } catch (e) {
      debugPrint('[ChatScreen] Pick image error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showAppSnackBar(
          const SnackBar(content: Text('Could not access selected image.')),
        );
      }
    }
  }

  void _showImagePreviewDialog(String imagePath) {
    final captionController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Text(
            'Send Image',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFF252B27)),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(imagePath),
                    height: 180,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: captionController,
                  decoration: const InputDecoration(
                    hintText: 'Add an optional caption...',
                    hintStyle: TextStyle(fontSize: 12),
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: Color(0xFF6E7870))),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                final provider = context.read<ChatProvider>();
                provider.sendImage(imagePath, caption: captionController.text.trim());
                Future.delayed(const Duration(milliseconds: 100), _scrollToBottom);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF185C26),
                foregroundColor: Colors.white,
              ),
              child: const Text('Send'),
            ),
          ],
        );
      },
    );
  }

  void _showAttachmentOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFE7F4E9),
                    child: Icon(Icons.camera_alt, color: Color(0xFF185C26)),
                  ),
                  title: const Text('Take a Photo', style: TextStyle(fontWeight: FontWeight.w500)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickAndSendImage(ImageSource.camera);
                  },
                ),
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFE7F4E9),
                    child: Icon(Icons.photo_library, color: Color(0xFF185C26)),
                  ),
                  title: const Text('Choose from Gallery', style: TextStyle(fontWeight: FontWeight.w500)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickAndSendImage(ImageSource.gallery);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _viewFullScreenImage(String imageUrl) {
    showDialog(
      context: context,
      builder: (ctx) {
        return Dialog(
          backgroundColor: Colors.black,
          insetPadding: EdgeInsets.zero,
          child: Stack(
            children: [
              InteractiveViewer(
                child: Center(
                  child: imageUrl.startsWith('http')
                      ? Image.network(imageUrl)
                      : Image.file(File(imageUrl)),
                ),
              ),
              Positioned(
                top: 40,
                right: 16,
                child: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white, size: 28),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ChatProvider>();

    return Scaffold(
      backgroundColor: const Color(0xFFF7FAF8),

      // HEADER
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        automaticallyImplyLeading: false,
        toolbarHeight: 70,
        titleSpacing: 0,

        title: Row(
          children: [
            // Back button
            IconButton(
              onPressed: () {
                Navigator.pop(context);
              },
              icon: const Icon(
                Icons.arrow_back_ios_new,
                size: 19,
                color: Color(0xFF173D20),
              ),
            ),

            // Seller profile
            _SellerAvatar(imageUrl: widget.sellerImage, isOnline: provider.isConnected),

            const SizedBox(width: 10),

            // Seller information
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.sellerName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF252B27),
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),

                      // Verified badge
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE7F4E9),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.verified, size: 8, color: Color(0xFF4E8A57)),
                            SizedBox(width: 2),
                            Text(
                              'Verified',
                              style: TextStyle(
                                fontSize: 7,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF4E8A57),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 2),

                  // Active status / typing
                  Text(
                    provider.isOtherUserTyping
                        ? 'typing...'
                        : (provider.isConnected ? 'Active now' : 'Connecting...'),
                    style: TextStyle(
                      fontSize: 9,
                      color: provider.isOtherUserTyping
                          ? const Color(0xFF185C26)
                          : (provider.isConnected ? const Color(0xFF75B57C) : const Color(0xFF9AA39D)),
                      fontWeight: provider.isOtherUserTyping ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),

      // BODY
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
          children: [
            // PRODUCT CARD (if available)
            if (widget.productName != null && widget.productName!.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE6ECE8)),
                ),
                child: Row(
                  children: [
                    _ProductImage(imageUrl: widget.productImage),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.productName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF303631),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${widget.productPrice ?? ''} · ${widget.shopName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 8, color: Color(0xFF89918C)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

            // DISCONNECTED BANNER
            if (!provider.isConnected)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 4),
                color: const Color(0xFFFFF3CD),
                alignment: Alignment.center,
                child: const Text(
                  'Reconnecting real-time chat...',
                  style: TextStyle(fontSize: 10, color: Color(0xFF856404), fontWeight: FontWeight.w500),
                ),
              ),

            // CHAT MESSAGES LIST
            Expanded(
              child: provider.isLoading
                  ? const Center(child: CircularProgressIndicator(color: Color(0xFF185C26)))
                  : provider.messages.isEmpty
                      ? _buildEmptyState()
                      : ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          itemCount: provider.messages.length,
                          itemBuilder: (context, index) {
                            final msg = provider.messages[index];
                            return _buildMessageBubble(msg, provider);
                          },
                        ),
            ),

            // TYPING INDICATOR BUBBLE
            if (provider.isOtherUserTyping)
              Padding(
                padding: const EdgeInsets.only(left: 16, bottom: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE6ECE8)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${widget.sellerName} is typing',
                          style: const TextStyle(fontSize: 10, color: Color(0xFF6E7870)),
                        ),
                        const SizedBox(width: 4),
                        const SizedBox(
                          width: 8,
                          height: 8,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: Color(0xFF185C26),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // SUGGESTED QUESTIONS (tap to fill the message box)
            if (_suggestions.isNotEmpty)
              Container(
                key: const Key('chatSuggestions'),
                color: Colors.white,
                height: 44,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  scrollDirection: Axis.horizontal,
                  itemCount: _suggestions.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, i) => ActionChip(
                    label: Text(_suggestions[i], style: const TextStyle(fontSize: 12, color: Color(0xFF185C26))),
                    backgroundColor: const Color(0xFFEAF4EB),
                    side: const BorderSide(color: Color(0xFFD9E5DC)),
                    onPressed: () => _useSuggestion(_suggestions[i]),
                  ),
                ),
              ),

            // MESSAGE INPUT
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  top: BorderSide(color: Color(0xFFE7ECE9), width: 0.8),
                ),
              ),
              child: Row(
                children: [
                  // Attachment button
                  IconButton(
                    onPressed: _showAttachmentOptions,
                    splashRadius: 20,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 40,
                    ),
                    icon: const Icon(
                      Icons.attach_file,
                      size: 22,
                      color: Color(0xFF9AA39D),
                    ),
                  ),

                  const SizedBox(width: 3),

                  // Text field
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                      onChanged: (val) => provider.onInputChanged(val),
                      decoration: InputDecoration(
                        hintText: 'Type a message...',
                        hintStyle: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFFAAB2AD),
                        ),
                        filled: true,
                        fillColor: const Color(0xFFF7F9F8),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 11,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  // Send button
                  Material(
                    color: const Color(0xFF185C26),
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: _sendMessage,
                      child: const SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(
                          Icons.send_rounded,
                          size: 19,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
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

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.chat_bubble_outline_rounded, size: 48, color: Colors.grey.shade300),
          const SizedBox(height: 10),
          const Text(
            'No messages yet',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF4A554D)),
          ),
          const SizedBox(height: 4),
          const Text(
            'Send a message to start communicating.',
            style: TextStyle(fontSize: 11, color: Color(0xFF89918C)),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage msg, ChatProvider provider) {
    final bool isMine = msg.isMine;
    final timeStr = _formatTime(msg.createdAt);

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75,
        ),
        child: Column(
          crossAxisAlignment: isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: msg.isImage ? 6 : 14,
                vertical: msg.isImage ? 6 : 10,
              ),
              decoration: BoxDecoration(
                color: isMine ? const Color(0xFF185C26) : Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(isMine ? 14 : 3),
                  bottomRight: Radius.circular(isMine ? 3 : 14),
                ),
                border: isMine ? null : Border.all(color: const Color(0xFFE6ECE8)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // IMAGE CONTENT
                  if (msg.isImage && msg.imageUrl != null)
                    GestureDetector(
                      onTap: () => _viewFullScreenImage(msg.imageUrl!),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: msg.imageUrl!.startsWith('http')
                            ? Image.network(
                                msg.imageUrl!,
                                width: 220,
                                height: 160,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) => const SizedBox(
                                  width: 220,
                                  height: 100,
                                  child: Center(child: Icon(Icons.broken_image, color: Colors.grey)),
                                ),
                              )
                            : Image.file(
                                File(msg.imageUrl!),
                                width: 220,
                                height: 160,
                                fit: BoxFit.cover,
                              ),
                      ),
                    ),

                  // TEXT CONTENT
                  if (msg.content.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(top: msg.isImage ? 6 : 0),
                      child: Text(
                        msg.content,
                        style: TextStyle(
                          fontSize: 12,
                          color: isMine ? Colors.white : const Color(0xFF252B27),
                          height: 1.3,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            const SizedBox(height: 3),

            // TIME & STATUS ROW
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  timeStr,
                  style: const TextStyle(fontSize: 8, color: Color(0xFF89918C)),
                ),
                if (isMine) ...[
                  const SizedBox(width: 4),
                  if (msg.isPending)
                    const Icon(Icons.access_time, size: 10, color: Color(0xFF89918C))
                  else if (msg.hasError)
                    GestureDetector(
                      onTap: () => provider.retryMessage(msg),
                      child: const Row(
                        children: [
                          Icon(Icons.error_outline, size: 11, color: Colors.red),
                          SizedBox(width: 2),
                          Text('Retry', style: TextStyle(fontSize: 8, color: Colors.red, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    )
                  else if (msg.isRead)
                    const Icon(Icons.done_all, size: 11, color: Color(0xFF185C26))
                  else
                    const Icon(Icons.done, size: 10, color: Color(0xFF89918C)),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime time) {
    final hour = time.hour > 12 ? time.hour - 12 : (time.hour == 0 ? 12 : time.hour);
    final minute = time.minute.toString().padLeft(2, '0');
    final period = time.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }
}

// SELLER AVATAR
class _SellerAvatar extends StatelessWidget {
  final String? imageUrl;
  final bool isOnline;

  const _SellerAvatar({this.imageUrl, this.isOnline = true});

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        UserAvatar(
          imageUrl: imageUrl,
          radius: 17,
          background: const Color(0xFFE4EEE6),
          foreground: const Color(0xFF6E8872),
        ),

        // Online indicator
        if (isOnline)
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: const Color(0xFF62B86C),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
            ),
          ),
      ],
    );
  }
}

// PRODUCT IMAGE
class _ProductImage extends StatelessWidget {
  final String? imageUrl;

  const _ProductImage({this.imageUrl});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 43,
      decoration: BoxDecoration(
        color: const Color(0xFFE9EFEA),
        borderRadius: BorderRadius.circular(7),
        image: imageUrl != null && imageUrl!.startsWith('http')
            ? DecorationImage(image: NetworkImage(imageUrl!), fit: BoxFit.cover)
            : null,
      ),
      child: (imageUrl == null || !imageUrl!.startsWith('http'))
          ? const Icon(
              Icons.shopping_basket_outlined,
              size: 22,
              color: Color(0xFF719077),
            )
          : null,
    );
  }
}
