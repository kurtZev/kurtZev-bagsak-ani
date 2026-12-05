/// Data shapes of the BagsakAni AI chat API (`/api/ai/...`).
/// See docs/AI_CHAT_API.md for the server contract.
library;

import 'package:bagsak_ani/localization/l10n.dart';

/// Where part of an answer came from.
class AiSource {
  /// `knowledge_base`, `marketplace_data`, `your_account` or `general_knowledge`.
  final String type;
  final String? title;
  final String? section;
  final String? tool;
  final DateTime? asOf;

  const AiSource({required this.type, this.title, this.section, this.tool, this.asOf});

  factory AiSource.fromJson(Map<String, dynamic> json) => AiSource(
        type: (json['type'] ?? '').toString(),
        title: json['title']?.toString(),
        section: json['section']?.toString(),
        tool: json['tool']?.toString(),
        asOf: DateTime.tryParse(json['as_of']?.toString() ?? '')?.toLocal(),
      );

  bool get isDocumentation => type == 'knowledge_base';
  bool get isMarketplaceData => type == 'marketplace_data';
  bool get isAccountData => type == 'your_account';
  bool get isGeneralKnowledge => type == 'general_knowledge';

  /// Short chip label.
  String get label {
    if (isDocumentation) return title?.isNotEmpty == true ? title! : l10n.bagsakaniHelp;
    if (isMarketplaceData) return l10n.marketplaceData;
    if (isAccountData) return l10n.yourAccount;
    if (isGeneralKnowledge) return l10n.generalInformation;
    return l10n.source;
  }

  /// One-line explanation for the source details sheet.
  String get description {
    if (isDocumentation) {
      final where = (section?.isNotEmpty == true ? section : title) ?? l10n.bagsakaniHelpDocumentation;
      return l10n.officialBagsakaniHelp(where);
    }
    if (isMarketplaceData) return l10n.liveBagsakaniMarketplaceData;
    if (isAccountData) return l10n.yourOwnBagsakaniAccountData;
    if (isGeneralKnowledge) return l10n.generalFarmingKnowledgeNotBagsakaniData;
    return l10n.source;
  }

  @override
  bool operator ==(Object other) =>
      other is AiSource && other.type == type && other.title == title && other.section == section &&
      other.tool == tool;

  @override
  int get hashCode => Object.hash(type, title, section, tool);
}

/// Something in the answer the user can open: a product, a shop or one of their orders.
class AiCard {
  final String type; // product | seller | order
  final int id;

  const AiCard({required this.type, required this.id});

  static AiCard? tryParse(dynamic json) {
    if (json is! Map) return null;
    final id = int.tryParse(json['id']?.toString() ?? '');
    final type = json['type']?.toString() ?? '';
    if (id == null || !const {'product', 'seller', 'order'}.contains(type)) return null;
    return AiCard(type: type, id: id);
  }

  String get label {
    switch (type) {
      case 'product':
        return l10n.viewProduct;
      case 'seller':
        return l10n.viewShop;
      default:
        return l10n.viewOrder;
    }
  }
}

class AiClarification {
  final String question;
  final List<String> options;

  const AiClarification({required this.question, this.options = const []});

  static AiClarification? tryParse(dynamic json) {
    if (json is! Map) return null;
    final options = (json['options'] is List ? json['options'] as List : const [])
        .map((o) => o.toString())
        .where((o) => o.trim().isNotEmpty)
        .toList();
    return AiClarification(question: (json['question'] ?? '').toString(), options: options);
  }
}

enum AiMessageRole { user, assistant }

enum AiDeliveryState { sending, sent, failed }

/// One bubble on the AI chat screen.
class AiChatMessage {
  final String localId;
  final AiMessageRole role;
  final String text;
  final DateTime createdAt;

  // User messages
  final AiDeliveryState delivery;
  final String? errorMessage;

  // Assistant messages
  final String status; // answered | clarification | unsupported
  final String intent;
  final bool verified;
  final List<AiSource> sources;
  final List<AiCard> cards;
  final AiClarification? clarification;
  final String generalInformation;

  const AiChatMessage({
    required this.localId,
    required this.role,
    required this.text,
    required this.createdAt,
    this.delivery = AiDeliveryState.sent,
    this.errorMessage,
    this.status = '',
    this.intent = '',
    this.verified = true,
    this.sources = const [],
    this.cards = const [],
    this.clarification,
    this.generalInformation = '',
  });

  bool get isUser => role == AiMessageRole.user;
  bool get isFailed => delivery == AiDeliveryState.failed;
  bool get isSending => delivery == AiDeliveryState.sending;

  AiChatMessage copyWith({AiDeliveryState? delivery, String? errorMessage, bool clearError = false}) =>
      AiChatMessage(
        localId: localId,
        role: role,
        text: text,
        createdAt: createdAt,
        delivery: delivery ?? this.delivery,
        errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
        status: status,
        intent: intent,
        verified: verified,
        sources: sources,
        cards: cards,
        clarification: clarification,
        generalInformation: generalInformation,
      );

  /// A stored message from `GET /api/ai/conversations/{id}/`.
  factory AiChatMessage.fromHistoryJson(Map<String, dynamic> json) {
    final role = json['role'] == 'user' ? AiMessageRole.user : AiMessageRole.assistant;
    return AiChatMessage(
      localId: 'server-${json['id']}',
      role: role,
      text: (json['content'] ?? '').toString(),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now(),
      status: (json['status'] ?? '').toString(),
      intent: (json['intent'] ?? '').toString(),
      verified: json['verified'] != false,
      sources: _sources(json['sources']),
      cards: _cards(json['cards']),
      clarification: AiClarification.tryParse(json['clarification']),
      generalInformation: (json['general_information'] ?? '').toString(),
    );
  }

  static List<AiSource> _sources(dynamic list) {
    if (list is! List) return const [];
    final seen = <AiSource>{};
    for (final item in list) {
      if (item is Map<String, dynamic>) seen.add(AiSource.fromJson(item));
    }
    return seen.toList();
  }

  static List<AiCard> _cards(dynamic list) {
    if (list is! List) return const [];
    return list.map(AiCard.tryParse).whereType<AiCard>().toList();
  }
}

/// The reply to `POST /api/ai/chat/`.
class AiChatReply {
  final String conversationId;
  final AiChatMessage message;

  const AiChatReply({required this.conversationId, required this.message});

  factory AiChatReply.fromJson(Map<String, dynamic> json) {
    return AiChatReply(
      conversationId: (json['conversation_id'] ?? '').toString(),
      message: AiChatMessage(
        localId: 'server-${json['message_id'] ?? DateTime.now().microsecondsSinceEpoch}',
        role: AiMessageRole.assistant,
        text: (json['reply'] ?? '').toString(),
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now(),
        status: (json['status'] ?? '').toString(),
        intent: (json['intent'] ?? '').toString(),
        verified: json['verified'] != false,
        sources: AiChatMessage._sources(json['sources']),
        cards: AiChatMessage._cards(json['cards']),
        clarification: AiClarification.tryParse(json['clarification']),
        generalInformation: (json['general_information'] ?? '').toString(),
      ),
    );
  }
}

/// One page of `GET /api/ai/conversations/{id}/messages/` (oldest-first).
class AiMessagePage {
  final List<AiChatMessage> messages;
  final bool hasMore;

  /// Pass as `before` to load the older page.
  final int? nextBefore;

  const AiMessagePage({required this.messages, required this.hasMore, this.nextBefore});
}

/// One page of `GET /api/ai/conversations/`.
class AiConversationPage {
  final List<AiConversationSummary> items;
  final bool hasMore;

  const AiConversationPage({required this.items, required this.hasMore});
}

/// A row of `GET /api/ai/conversations/`.
class AiConversationSummary {
  final String id;
  final String title;
  final int messageCount;
  final DateTime updatedAt;

  const AiConversationSummary({
    required this.id,
    required this.title,
    required this.messageCount,
    required this.updatedAt,
  });

  AiConversationSummary copyWith({String? title}) =>
      AiConversationSummary(id: id, title: title ?? this.title, messageCount: messageCount, updatedAt: updatedAt);

  factory AiConversationSummary.fromJson(Map<String, dynamic> json) => AiConversationSummary(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        messageCount: int.tryParse(json['message_count']?.toString() ?? '') ?? 0,
        updatedAt: DateTime.tryParse(json['updated_at']?.toString() ?? '')?.toLocal() ?? DateTime.now(),
      );
}
