"""
Conversation storage for BagsakAni AI.

Every function takes the authenticated user (request.user) and only ever
queries `AIConversation.objects.filter(user=user, ...)`, so another user's
conversation is indistinguishable from a missing one (404, never 403).

Privacy
  * Titles are summaries shown in lists: they are cleaned of e-mail
    addresses, phone numbers, order numbers and long number runs, whether
    taken from the first message or typed by the user.
  * Only what the user saw is stored with an answer: text, status, sources
    (type / title / section / tool / time -- no query scope), cards
    (type + id), a clarification and general information. Raw tool results,
    routing internals and scopes are not stored.
  * Conversations are capped per user (oldest removed), purged after
    AI_CONVERSATION_RETENTION_DAYS, and removed with the account.

Performance
  * Messages are read in pages with a keyset cursor (`before` = message id),
    newest first in the query and returned oldest-first, using the
    (conversation, -id) index. A whole history is never loaded at once.
  * Model context for follow-ups uses only the last AI_CONVERSATION_HISTORY_TURNS rows.
"""
import re
from typing import Dict, List, Optional, Tuple

from django.conf import settings
from django.db import transaction
from django.db.models import F
from django.utils import timezone

from .models import AIConversation, AIMessage
from .router import AssistantError, AssistantReply, handle_message

DEFAULT_TITLE = 'New conversation'
MAX_TITLE_CHARS = 80
DEFAULT_PAGE_SIZE = 30
MAX_PAGE_SIZE = 50


class ConversationNotFound(AssistantError):
    code = 'CONVERSATION_NOT_FOUND'
    http_status = 404
    user_message = 'That conversation was not found.'


class ConversationFull(AssistantError):
    code = 'CONVERSATION_FULL'
    http_status = 409
    user_message = 'This conversation is full. Please start a new conversation.'


class InvalidTitle(AssistantError):
    code = 'INVALID_TITLE'
    http_status = 400
    user_message = 'Please enter a title of up to 80 characters.'


class InvalidPage(AssistantError):
    code = 'INVALID_REQUEST'
    http_status = 400
    user_message = '"before" must be a message id and "limit" a number from 1 to 50.'


# ── Titles ────────────────────────────────────────────────────────────────

_REDACTIONS = [
    (re.compile(r'[\w.+-]+@[\w-]+(\.[\w-]+)+'), '[email]'),
    (re.compile(r'(?<!\w)(\+?63|0)\s?9\d{2}[\s-]?\d{3}[\s-]?\d{4}(?!\d)'), '[phone]'),
    (re.compile(r'\bBSA-[A-Z0-9]{4,}\b', re.IGNORECASE), '[order]'),
    (re.compile(r'\d[\d\s-]{6,}\d'), '[number]'),
]
_CONTROL = re.compile(r'[\x00-\x1f\x7f]')


def safe_title(text: str) -> str:
    """A list-safe summary: one line, no contact details or order numbers, at most 80 characters."""
    title = ' '.join(_CONTROL.sub(' ', text or '').split())
    for pattern, replacement in _REDACTIONS:
        title = pattern.sub(replacement, title)
    if len(title) > MAX_TITLE_CHARS:
        title = title[:MAX_TITLE_CHARS - 1].rstrip() + '…'
    return title


# ── Conversations ─────────────────────────────────────────────────────────


def get_conversation(user, conversation_id) -> AIConversation:
    conversation = AIConversation.objects.filter(id=conversation_id, user=user).first()
    if conversation is None:
        raise ConversationNotFound()
    return conversation


def _enforce_conversation_cap(user):
    limit = int(getattr(settings, 'AI_MAX_CONVERSATIONS_PER_USER', 100))
    stale = list(AIConversation.objects.filter(user=user).order_by('-updated_at', '-created_at')
                 .values_list('id', flat=True)[limit:])
    if stale:
        AIConversation.objects.filter(user=user, id__in=stale).delete()


def create_conversation(user, title: str = '') -> AIConversation:
    title = safe_title(title) or DEFAULT_TITLE
    with transaction.atomic():
        conversation = AIConversation.objects.create(user=user, title=title)
        _enforce_conversation_cap(user)
    return conversation


def rename_conversation(user, conversation_id, title) -> AIConversation:
    if not isinstance(title, str) or not title.strip() or len(title.strip()) > MAX_TITLE_CHARS:
        raise InvalidTitle()
    conversation = get_conversation(user, conversation_id)
    conversation.title = safe_title(title) or DEFAULT_TITLE
    # Renaming is not activity: keep the list order (updated_at) unchanged.
    AIConversation.objects.filter(pk=conversation.pk, user=user).update(title=conversation.title)
    return conversation


def delete_conversation(user, conversation_id) -> None:
    deleted, _ = AIConversation.objects.filter(id=conversation_id, user=user).delete()
    if not deleted:
        raise ConversationNotFound()


def message_page(user, conversation_id, before=None, limit=None) -> Dict:
    """One page of messages, oldest-first, ending just before message id `before` (latest page if None)."""
    try:
        limit = DEFAULT_PAGE_SIZE if limit in (None, '') else int(limit)
        before = None if before in (None, '') else int(before)
    except (TypeError, ValueError):
        raise InvalidPage()
    if not 1 <= limit <= MAX_PAGE_SIZE or (before is not None and before < 1):
        raise InvalidPage()

    conversation = get_conversation(user, conversation_id)
    rows = AIMessage.objects.filter(conversation_id=conversation.id)
    if before is not None:
        rows = rows.filter(id__lt=before)
    page = list(rows.order_by('-id')[:limit + 1])
    has_more = len(page) > limit
    page = page[:limit]
    page.reverse()
    return {
        'conversation': conversation,
        'messages': page,
        'has_more': has_more,
        'next_before': page[0].id if has_more and page else None,
    }


# ── Chat turns ────────────────────────────────────────────────────────────


def _history(conversation: AIConversation) -> List[Dict]:
    turns = int(getattr(settings, 'AI_CONVERSATION_HISTORY_TURNS', 6))
    recent = list(AIMessage.objects.filter(conversation_id=conversation.id).order_by('-id')
                  .values('role', 'content')[:turns])
    return [{'role': m['role'], 'text': m['content'][:500]} for m in reversed(recent)]


def _stored_metadata(reply: AssistantReply) -> Dict:
    """Only what the chat screen shows again later."""
    sources = [{k: s.get(k) for k in ('type', 'title', 'section', 'tool', 'as_of') if s.get(k) is not None}
               for s in reply.sources]
    cards = [{'type': c['type'], 'id': c['id']} for c in reply.cards]
    return {
        'sources': sources,
        'cards': cards,
        'clarification': reply.clarification,
        'general_information': reply.general_information,
        'unsupported_reason': reply.unsupported_reason,
    }


def chat(user, message: str, conversation_id=None, llm=None) -> Tuple[AIConversation, AIMessage, AssistantReply]:
    """
    One question and answer. With `conversation_id` the conversation must be the
    caller's (else 404) and continues with its recent turns as context; without
    it a new conversation is created -- only after a successful answer, so a
    failed request stores nothing.
    """
    conversation: Optional[AIConversation] = None
    history: List[Dict] = []
    if conversation_id is not None:
        conversation = get_conversation(user, conversation_id)
        if conversation.message_count >= int(getattr(settings, 'AI_CONVERSATION_MAX_MESSAGES', 200)):
            raise ConversationFull()
        history = _history(conversation)

    reply = handle_message(user, message, history=history, llm=llm)

    with transaction.atomic():
        if conversation is None:
            conversation = AIConversation.objects.create(user=user, title=safe_title(message) or DEFAULT_TITLE)
            _enforce_conversation_cap(user)
        elif conversation.message_count == 0 and conversation.title == DEFAULT_TITLE:
            # An empty conversation created with POST takes its title from the first question.
            conversation.title = safe_title(message) or DEFAULT_TITLE
            AIConversation.objects.filter(pk=conversation.pk).update(title=conversation.title)
        AIMessage.objects.create(conversation=conversation, role=AIMessage.Role.USER, content=message.strip())
        assistant_message = AIMessage.objects.create(
            conversation=conversation, role=AIMessage.Role.ASSISTANT, content=reply.reply,
            intent=reply.intent, status=reply.status, verified=reply.verified, metadata=_stored_metadata(reply),
        )
        AIConversation.objects.filter(pk=conversation.pk).update(
            message_count=F('message_count') + 2, updated_at=timezone.now())
    conversation.refresh_from_db()
    return conversation, assistant_message, reply
