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
import '../../theme/app_colors.dart';
import '../../widgets/skeleton/skeleton.dart';
import '../../widgets/skeleton/skeleton_layouts.dart';
import '../../widgets/motion.dart';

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
    // No sample defaults: the product card only shows for a real product.
    this.sellerName = 'Seller',
    this.shopName = '',
    this.sellerImage,
    this.productId,
    this.productName,
    this.productPrice,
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
        backgroundColor: AppColors.primaryBackground,
        appBar: AppBar(
          elevation: 0,
          backgroundColor: AppColors.surface,
          leading: IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: 'Back',
            icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
          ),
          title: Text(
            widget.sellerName,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.primaryText),
          ),
        ),
        body: const SkeletonChatBubbles(),
      );
    }

    if (_resolveError != null || _resolvedConversationId == null) {
      return Scaffold(
        backgroundColor: AppColors.primaryBackground,
        appBar: AppBar(
          elevation: 0,
          backgroundColor: AppColors.surface,
          leading: IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: 'Back',
            icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
          ),
          title: Text(widget.sellerName),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 48, color: AppColors.secondaryText),
                const SizedBox(height: 12),
                Text(
                  _resolveError ?? 'Could not open the chat.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.primaryText, fontSize: 15),
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  onPressed: _resolveConversation,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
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

  /// How many messages were already there when the conversation first
  /// showed; only messages after these get the arrival animation.
  int? _historyCount;
  final Set<int> _arrived = {};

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
        _scrollController.position.maxScrollExtent,
        duration: AppMotion.medium,
        curve: AppMotion.ease,
      );
    }
  }

  /// Scrolls once the frame that shows the just-sent message is laid out, so
  /// the target is the real bottom instead of a guess.
  void _scrollToBottomAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToBottom();
    });
  }

  void _sendMessage() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    final provider = context.read<ChatProvider>();
    provider.sendText(text);
    _textController.clear();
    _scrollToBottomAfterFrame();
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
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: const Text('Send photo'),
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
                  style: const TextStyle(fontSize: 15),
                  decoration: const InputDecoration(
                    hintText: 'Add a message (optional)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel', style: TextStyle(color: AppColors.secondaryText)),
            ),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                final provider = context.read<ChatProvider>();
                provider.sendImage(imagePath, caption: captionController.text.trim());
                _scrollToBottomAfterFrame();
              },
              icon: const Icon(Icons.send_rounded, size: 20),
              label: const Text('Send'),
            ),
          ],
        );
      },
    );
  }

  void _showAttachmentOptions() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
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
                  leading: CircleAvatar(
                    backgroundColor: AppColors.elevatedSurface,
                    child: Icon(Icons.camera_alt, color: AppColors.primaryGreen),
                  ),
                  title: const Text('Take a photo'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _pickAndSendImage(ImageSource.camera);
                  },
                ),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: AppColors.elevatedSurface,
                    child: Icon(Icons.photo_library, color: AppColors.primaryGreen),
                  ),
                  title: const Text('Choose from gallery'),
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
                  tooltip: 'Close',
                  icon: Icon(Icons.close, color: AppColors.onPrimary, size: 32),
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
      backgroundColor: AppColors.primaryBackground,

      // HEADER
      appBar: AppBar(
        elevation: 0,
        backgroundColor: AppColors.surface,
        surfaceTintColor: AppColors.surface,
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
              tooltip: 'Back',
              icon: Icon(
                Icons.arrow_back_rounded,
                size: 26,
                color: AppColors.primaryGreen,
              ),
            ),

            // Seller profile
            _SellerAvatar(imageUrl: widget.sellerImage),

            const SizedBox(width: 10),

            // Who you are talking to. (The old "Verified" tag and "Active
            // now" line were shown for everyone, whatever the real status.)
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.sellerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryText,
                    ),
                  ),
                  if (widget.shopName.isNotEmpty && widget.shopName != widget.sellerName)
                    Text(
                      widget.shopName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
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
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.border),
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
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primaryText,
                            ),
                          ),
                          if ((widget.productPrice ?? '').isNotEmpty)
                            Text(
                              widget.productPrice!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primaryGreen,
                              ),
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
                padding: const EdgeInsets.symmetric(vertical: 6),
                color: AppColors.warningSoft,
                alignment: Alignment.center,
                child: Text(
                  'Connecting…',
                  style: TextStyle(fontSize: 14, color: AppColors.warning, fontWeight: FontWeight.w600),
                ),
              ),

            // CHAT MESSAGES LIST
            Expanded(
              child: provider.isLoading && provider.messages.isEmpty
                  ? const SkeletonChatBubbles()
                  : provider.messages.isEmpty
                      ? _buildEmptyState()
                      : ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          itemCount: provider.messages.length,
                          itemBuilder: (context, index) {
                            final msg = provider.messages[index];
                            _historyCount ??= provider.messages.length;
                            // New messages fade and slide up into place;
                            // the history that was already there does not.
                            return Entrance(
                              // Once per message, not again when it scrolls
                              // back into view.
                              animate: index >= _historyCount! &&
                                  _arrived.add(index),
                              offsetY: 10,
                              child: _buildMessageBubble(msg, provider),
                            );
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
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            '${widget.sellerName} is typing',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: AppColors.secondaryText),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: AppColors.primaryGreen,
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
                color: AppColors.surface,
                height: 58,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  scrollDirection: Axis.horizontal,
                  itemCount: _suggestions.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => ActionChip(
                    label: Text(_suggestions[i], style: TextStyle(fontSize: 14, color: AppColors.primaryGreen)),
                    backgroundColor: AppColors.elevatedSurface,
                    side: BorderSide(color: AppColors.border),
                    onPressed: () => _useSuggestion(_suggestions[i]),
                  ),
                ),
              ),

            // MESSAGE INPUT
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border(
                  top: BorderSide(color: AppColors.border, width: 0.8),
                ),
              ),
              child: Row(
                children: [
                  // 📷 Photo button (chat only sends photos, so a camera
                  // reads clearer than a paper clip)
                  IconButton(
                    onPressed: _showAttachmentOptions,
                    tooltip: 'Send a photo',
                    icon: Icon(
                      Icons.photo_camera_outlined,
                      size: 28,
                      color: AppColors.primaryGreen,
                    ),
                  ),

                  const SizedBox(width: 2),

                  // Text field
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                      onChanged: (val) => provider.onInputChanged(val),
                      style: const TextStyle(fontSize: 16),
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: 'Type a message',
                        hintStyle: TextStyle(
                          fontSize: 15,
                          color: AppColors.secondaryText,
                        ),
                        filled: true,
                        fillColor: AppColors.inputBackground,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide(color: AppColors.primaryGreen, width: 2),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  // Send button
                  Semantics(
                    button: true,
                    label: 'Send',
                    excludeSemantics: true,
                    child: Material(
                      color: AppColors.primaryGreen,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _sendMessage,
                        child: SizedBox(
                          width: 50,
                          height: 50,
                          child: Icon(
                            Icons.send_rounded,
                            size: 24,
                            color: AppColors.onPrimary,
                          ),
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
          Icon(Icons.chat_bubble_outline_rounded, size: 56, color: AppColors.secondaryText),
          const SizedBox(height: 10),
          Text(
            'No messages yet',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.primaryText),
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
                color: isMine ? AppColors.primaryGreen : AppColors.surface,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(isMine ? 14 : 3),
                  bottomRight: Radius.circular(isMine ? 3 : 14),
                ),
                border: isMine ? null : Border.all(color: AppColors.border),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.shadow.withValues(alpha: 0.03),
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
                                frameBuilder: skeletonImageFrameBuilder,
                                width: 220,
                                height: 160,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) => SizedBox(
                                  width: 220,
                                  height: 100,
                                  child: Center(child: Icon(Icons.broken_image, color: AppColors.secondaryText)),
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
                          fontSize: 15,
                          color: isMine ? AppColors.onPrimary : AppColors.primaryText,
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
                  style: TextStyle(fontSize: 12, color: AppColors.secondaryText),
                ),
                if (isMine) ...[
                  const SizedBox(width: 4),
                  if (msg.isPending)
                    Icon(Icons.access_time, size: 15, color: AppColors.secondaryText)
                  else if (msg.hasError)
                    TextButton.icon(
                      onPressed: () => provider.retryMessage(msg),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.error,
                        minimumSize: const Size(48, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: const Icon(Icons.error_outline, size: 18),
                      label: const Text('Not sent. Try again'),
                    )
                  else if (msg.isRead)
                    Icon(Icons.done_all, size: 16, color: AppColors.primaryGreen)
                  else
                    Icon(Icons.done, size: 15, color: AppColors.secondaryText),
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

  const _SellerAvatar({this.imageUrl});

  @override
  Widget build(BuildContext context) {
    return UserAvatar(
      imageUrl: imageUrl,
      radius: 21,
      background: AppColors.elevatedSurface,
      foreground: AppColors.secondaryText,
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
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: AppColors.border,
        borderRadius: BorderRadius.circular(7),
        image: imageUrl != null && imageUrl!.startsWith('http')
            ? DecorationImage(image: NetworkImage(imageUrl!), fit: BoxFit.cover)
            : null,
      ),
      child: (imageUrl == null || !imageUrl!.startsWith('http'))
          ? Icon(
              Icons.shopping_basket_outlined,
              size: 22,
              color: AppColors.secondaryText,
            )
          : null,
    );
  }
}
