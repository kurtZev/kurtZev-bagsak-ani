import '../../services/seller_tools_service.dart';
import 'package:flutter/material.dart';
import 'package:bagsak_ani/utils/local_image.dart';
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

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/widgets/state_view.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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
  /// The seller's name, or "Seller" in the app language when none was given.
  String get _sellerName => widget.sellerName == 'Seller' ? l10n.seller : widget.sellerName;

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
            tooltip: l10n.back,
            icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
          ),
          title: Text(
            _sellerName,
            style: context.text.titleLarge,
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
            tooltip: l10n.back,
            icon: Icon(Icons.arrow_back_rounded, size: 26, color: AppColors.primaryGreen),
          ),
          title: Text(_sellerName),
        ),
        body: Center(
          child: SingleChildScrollView(
            child: StateView.error(
              title: l10n.couldNotOpenTheChat,
              message: _resolveError,
              onAction: _resolveConversation,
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
        sellerName: _sellerName,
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

  /// Null until known; false while phone numbers are hidden (no paid
  /// order between the two yet).
  bool? _contactsVisible;

  @override
  void initState() {
    super.initState();
    if (widget.showSuggestions) _loadSuggestions();
    _loadContactsVisible();
  }

  Future<void> _loadContactsVisible() async {
    final id = widget.conversationId;
    if (id == null || id <= 0) return;
    try {
      final conv = await chatService.getConversation(id);
      if (mounted) setState(() => _contactsVisible = conv.contactsVisible);
    } catch (_) {
      // The hint is optional; the chat works without it.
    }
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
          SnackBar(
          content: Text(l10n.couldNotAccessSelectedImage),
          backgroundColor: AppColors.error,
        ),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
          title: Text(l10n.sendPhoto),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: localPickedImage(
                    imagePath,
                    height: 180,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(height: AppSpace.md),
                TextField(
                  controller: captionController,
                  style: const TextStyle(fontSize: AppTextSize.body),
                  decoration: InputDecoration(
                    hintText: l10n.addAMessageOptional,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.cancel, style: TextStyle(color: AppColors.secondaryText)),
            ),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                final provider = context.read<ChatProvider>();
                provider.sendImage(imagePath, caption: captionController.text.trim());
                _scrollToBottomAfterFrame();
              },
              icon: const Icon(Icons.send_rounded, size: 20),
              label: Text(l10n.send),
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
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.lg, horizontal: AppSpace.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: AppColors.elevatedSurface,
                    child: Icon(Icons.camera_alt, color: AppColors.primaryGreen),
                  ),
                  title: Text(l10n.takeAPhoto),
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
                  title: Text(l10n.chooseFromGallery),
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
                      : localPickedImage(imageUrl),
                ),
              ),
              Positioned(
                top: 40,
                right: 16,
                child: IconButton(
                  tooltip: l10n.close,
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
              tooltip: l10n.back,
              icon: Icon(
                Icons.arrow_back_rounded,
                size: 26,
                color: AppColors.primaryGreen,
              ),
            ),

            // Seller profile
            _SellerAvatar(imageUrl: widget.sellerImage),

            const SizedBox(width: AppSpace.md),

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
                    style: context.text.titleMedium,
                  ),
                  if (widget.shopName.isNotEmpty && widget.shopName != widget.sellerName)
                    Text(
                      widget.shopName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall,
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
                margin: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.sm),
                padding: const EdgeInsets.all(AppSpace.md),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  children: [
                    _ProductImage(imageUrl: widget.productImage),
                    const SizedBox(width: AppSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.productName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.text.titleSmall,
                          ),
                          if ((widget.productPrice ?? '').isNotEmpty)
                            Text(
                              widget.productPrice!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppTextSize.body,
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
                padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                color: AppColors.warningSoft,
                alignment: Alignment.center,
                child: Text(
                  l10n.connecting,
                  style: TextStyle(fontSize: AppTextSize.body, color: AppColors.warning, fontWeight: FontWeight.w600),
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
                          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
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
                padding: const EdgeInsets.only(left: AppSpace.lg, bottom: AppSpace.sm),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            l10n.isTyping(widget.sellerName),
                            overflow: TextOverflow.ellipsis,
                            style: context.text.bodySmall,
                          ),
                        ),
                        const SizedBox(width: AppSpace.sm),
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
                height: context.scaledByText(58),
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
                  scrollDirection: Axis.horizontal,
                  itemCount: _suggestions.length,
                  separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
                  itemBuilder: (context, i) => ActionChip(
                    label: Text(_suggestions[i], style: TextStyle(fontSize: AppTextSize.body, color: AppColors.primaryGreen)),
                    backgroundColor: AppColors.elevatedSurface,
                    side: BorderSide(color: AppColors.border),
                    onPressed: () => _useSuggestion(_suggestions[i]),
                  ),
                ),
              ),

            // MESSAGE INPUT
            Container(
              padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.md, AppSpace.md),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border(
                  top: BorderSide(color: AppColors.border, width: 0.8),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
              Row(
                children: [
                  // 📷 Photo button (chat only sends photos, so a camera
                  // reads clearer than a paper clip)
                  IconButton(
                    onPressed: _showAttachmentOptions,
                    tooltip: l10n.sendAPhoto,
                    icon: Icon(
                      Icons.photo_camera_outlined,
                      size: 28,
                      color: AppColors.primaryGreen,
                    ),
                  ),

                  const SizedBox(width: AppSpace.xxs),

                  // Text field
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                      onChanged: (val) => provider.onInputChanged(val),
                      style: const TextStyle(fontSize: AppTextSize.bodyLarge),
                      minLines: 1,
                      maxLines: 4,
                      decoration: InputDecoration(
                        hintText: l10n.typeAMessage,
                        hintStyle: TextStyle(
                          fontSize: AppTextSize.body,
                          color: AppColors.secondaryText,
                        ),
                        filled: true,
                        fillColor: AppColors.inputBackground,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.lg,
                          vertical: AppSpace.md,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.xl),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.xl),
                          borderSide: BorderSide(color: AppColors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.xl),
                          borderSide: BorderSide(color: AppColors.primaryGreen, width: 2),
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: AppSpace.sm),

                  // Send button
                  Semantics(
                    button: true,
                    label: l10n.send,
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
              // Until the two have a paid order the server hides phone
              // numbers in messages; say why, once, under the box.
              // After the user types a number, link or handle the line turns
              // into a gentle warning. Never a block.
              if (provider.contactHidden || _contactsVisible == false)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.xs),
                  child: Row(
                    key: const ValueKey('chat-contact-line'),
                    children: [
                      Icon(
                        provider.contactHidden ? Icons.shield_outlined : Icons.lock_outline_rounded,
                        size: 16,
                        color: provider.contactHidden ? AppColors.warning : AppColors.secondaryText,
                      ),
                      const SizedBox(width: AppSpace.xs),
                      Expanded(
                        child: Text(
                          provider.contactHidden ? l10n.chatContactHiddenWarning : l10n.chatNumbersHiddenHint,
                          style: TextStyle(
                            fontSize: AppTextSize.small,
                            color: provider.contactHidden ? AppColors.primaryText : AppColors.secondaryText,
                          ),
                        ),
                      ),
                    ],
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
      child: SingleChildScrollView(
        child: StateView.empty(
          title: l10n.noMessagesYet,
          message: l10n.askAboutPriceStockOrWhere,
          icon: Icons.chat_bubble_outline_rounded,
        ),
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage msg, ChatProvider provider) {
    final bool isMine = msg.isMine;
    final timeStr = _formatTime(msg.createdAt);

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpace.md),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75,
        ),
        child: Column(
          crossAxisAlignment: isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: msg.isImage ? AppSpace.sm : AppSpace.lg,
                vertical: msg.isImage ? AppSpace.sm : AppSpace.md,
              ),
              decoration: BoxDecoration(
                color: isMine ? AppColors.primaryGreen : AppColors.surface,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(AppRadius.lg),
                  topRight: const Radius.circular(AppRadius.lg),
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
                        borderRadius: BorderRadius.circular(AppRadius.md),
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
                            : localPickedImage(
                                msg.imageUrl!,
                                width: 220,
                                height: 160,
                                fit: BoxFit.cover,
                              ),
                      ),
                    ),

                  // TEXT CONTENT
                  if (msg.content.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(top: msg.isImage ? AppSpace.sm : 0),
                      child: Text(
                        msg.content,
                        style: TextStyle(
                          fontSize: AppTextSize.body,
                          color: isMine ? AppColors.onPrimary : AppColors.primaryText,
                          height: 1.3,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            const SizedBox(height: AppSpace.xs),

            // TIME & STATUS ROW
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  timeStr,
                  style: TextStyle(fontSize: AppTextSize.caption, color: AppColors.secondaryText),
                ),
                if (isMine) ...[
                  const SizedBox(width: AppSpace.xs),
                  if (msg.isPending)
                    Icon(Icons.access_time, size: 15, color: AppColors.secondaryText)
                  else if (msg.hasError)
                    TextButton.icon(
                      onPressed: () => provider.retryMessage(msg),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.error,
                        minimumSize: const Size(48, 36),
                        padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                      ),
                      icon: const Icon(Icons.error_outline, size: 18),
                      label: Text(l10n.notSentTryAgain),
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
    final period = time.hour >= 12 ? l10n.timePm : l10n.timeAm;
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
        borderRadius: BorderRadius.circular(AppRadius.sm),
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
