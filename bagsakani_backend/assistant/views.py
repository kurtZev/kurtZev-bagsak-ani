"""
BagsakAni AI API (mounted at /api/ai/). Separate from the order and product
APIs; it reaches marketplace data only through assistant.tools.

    POST   /api/ai/chat/                       ask a question (optionally in a conversation)
    GET    /api/ai/conversations/              the caller's conversations (paginated)
    POST   /api/ai/conversations/              create an empty conversation
    GET    /api/ai/conversations/{id}/         one conversation's summary
    PATCH  /api/ai/conversations/{id}/         rename it
    DELETE /api/ai/conversations/{id}/         delete it
    GET    /api/ai/conversations/{id}/messages/  its messages, one page at a time

Every view requires the existing JWT authentication and filters by
request.user. Client-supplied user ids are ignored.
"""
import logging

from ai_services.messages import localize
from django.conf import settings
from django.db import DatabaseError
from rest_framework import generics, permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from config.pagination import StandardResultsPagination
from config.throttling import ScopedReadThrottle, ScopedWriteThrottle

from .models import AIConversation
from .router import AssistantError
from .serializers import (AIConversationSerializer, AIMessageSerializer, ChatRequestSerializer,
                          ConversationTitleSerializer)
from .services import (chat, create_conversation, delete_conversation, get_conversation, message_page,
                       rename_conversation)
from .throttling import AIChatBurstThrottle, AIChatDailyThrottle

logger = logging.getLogger(__name__)


def _error(code, message, http_status):
    return Response({'code': code, 'error': localize(message)}, status=http_status)


SERVICE_UNAVAILABLE = 'BagsakAni is temporarily unavailable. Please try again in a moment.'


class DatabaseOutageMixin:
    """
    A database outage (e.g. the Supabase pooler unreachable) becomes a clean
    503 with a retryable message instead of a generic 500 (diagnostic BUG-4).
    Connection details stay in the server log.
    """

    def handle_exception(self, exc):
        if isinstance(exc, DatabaseError):
            logger.error('AI API database error in %s: %s', type(self).__name__, type(exc).__name__)
            return _error('SERVICE_UNAVAILABLE', SERVICE_UNAVAILABLE, status.HTTP_503_SERVICE_UNAVAILABLE)
        return super().handle_exception(exc)


class AIChatView(DatabaseOutageMixin, APIView):
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'ai_chat'
    throttle_classes = [ScopedWriteThrottle, AIChatBurstThrottle, AIChatDailyThrottle]

    def post(self, request):
        max_bytes = int(getattr(settings, 'AI_CHAT_MAX_BODY_BYTES', 16384))
        try:
            length = int(request.META.get('CONTENT_LENGTH') or 0)
        except ValueError:
            length = 0
        if length > max_bytes:
            return _error('REQUEST_TOO_LARGE', 'The request is too large.', status.HTTP_413_REQUEST_ENTITY_TOO_LARGE)

        if not isinstance(request.data, dict):
            return _error('INVALID_REQUEST', 'Send a JSON object.', status.HTTP_400_BAD_REQUEST)
        raw_message = request.data.get('message')
        if raw_message is not None and not isinstance(raw_message, str):
            # DRF's CharField would silently turn 123 into "123".
            return _error('INVALID_REQUEST', '"message" must be text.', status.HTTP_400_BAD_REQUEST)
        serializer = ChatRequestSerializer(data=request.data)
        if not serializer.is_valid():
            code, message = serializer.first_error()
            return _error(code, message, status.HTTP_400_BAD_REQUEST)
        data = serializer.validated_data

        try:
            conversation, message, reply = chat(request.user, data['message'],
                                                conversation_id=data.get('conversation_id'))
        except AssistantError as exc:
            log = logger.warning if exc.http_status < 500 else logger.error
            log('AI chat refused: user=%s code=%s status=%s', request.user.pk, exc.code, exc.http_status)
            return _error(exc.code, exc.user_message, exc.http_status)
        except DatabaseError as exc:
            logger.error('AI chat database error: user=%s %s', request.user.pk, type(exc).__name__)
            return _error('SERVICE_UNAVAILABLE', SERVICE_UNAVAILABLE, status.HTTP_503_SERVICE_UNAVAILABLE)
        except Exception:
            # The traceback goes to the server log; nothing internal reaches the client.
            logger.exception('AI chat failed unexpectedly: user=%s', request.user.pk)
            return _error('AI_ERROR', 'The assistant could not answer right now. Please try again.',
                          status.HTTP_500_INTERNAL_SERVER_ERROR)

        return Response({
            'conversation_id': str(conversation.id),
            'message_id': message.id,
            'status': reply.status,
            'reply': reply.reply,
            'intent': reply.intent,
            'verified': reply.verified,
            'sources': reply.sources,
            'cards': reply.cards,
            'clarification': reply.clarification,
            'general_information': reply.general_information,
            'unsupported_reason': reply.unsupported_reason,
            'tools_used': [{'tool': r['tool'], 'category': r['category'], 'ok': r['ok'],
                            'data_status': r['data_status'], 'error': r['error']} for r in reply.route],
            'data': reply.data,
            'created_at': message.created_at.isoformat(),
        }, status=status.HTTP_200_OK)


class AIConversationListView(DatabaseOutageMixin, generics.ListAPIView):
    """
    GET  /api/ai/conversations/         the caller's conversations, newest activity first (paginated)
    POST /api/ai/conversations/         {"title"?: str} -> a new, empty conversation
    """
    permission_classes = [permissions.IsAuthenticated]
    serializer_class = AIConversationSerializer
    pagination_class = StandardResultsPagination
    read_throttle_scope = 'browse'
    throttle_scope = 'ai_history'
    throttle_classes = [ScopedWriteThrottle, ScopedReadThrottle]

    def get_queryset(self):
        # Summary fields only; messages are never loaded for the list.
        return (AIConversation.objects.filter(user=self.request.user)
                .only('id', 'title', 'message_count', 'created_at', 'updated_at')
                .order_by('-updated_at', '-created_at'))

    def post(self, request):
        body = ConversationTitleSerializer(data=request.data if isinstance(request.data, dict) else {})
        if not body.is_valid():
            return _error('INVALID_TITLE', 'Please enter a title of up to 80 characters.', status.HTTP_400_BAD_REQUEST)
        conversation = create_conversation(request.user, body.validated_data.get('title', ''))
        return Response(AIConversationSerializer(conversation).data, status=status.HTTP_201_CREATED)


class AIConversationDetailView(DatabaseOutageMixin, APIView):
    """
    GET    /api/ai/conversations/{id}/  summary (no messages; see .../messages/)
    PATCH  /api/ai/conversations/{id}/  {"title": str} rename
    DELETE /api/ai/conversations/{id}/  delete with its messages
    Ownership is checked on every call; another user's id is a 404.
    """
    permission_classes = [permissions.IsAuthenticated]
    read_throttle_scope = 'browse'
    throttle_scope = 'ai_history'
    throttle_classes = [ScopedWriteThrottle, ScopedReadThrottle]
    http_method_names = ['get', 'patch', 'delete', 'options']

    def get(self, request, id):
        try:
            conversation = get_conversation(request.user, id)
        except AssistantError as exc:
            return _error(exc.code, exc.user_message, exc.http_status)
        return Response(AIConversationSerializer(conversation).data)

    def patch(self, request, id):
        title = request.data.get('title') if isinstance(request.data, dict) else None
        try:
            conversation = rename_conversation(request.user, id, title)
        except AssistantError as exc:
            return _error(exc.code, exc.user_message, exc.http_status)
        return Response(AIConversationSerializer(conversation).data)

    def delete(self, request, id):
        try:
            delete_conversation(request.user, id)
        except AssistantError as exc:
            return _error(exc.code, exc.user_message, exc.http_status)
        return Response(status=status.HTTP_204_NO_CONTENT)


class AIConversationMessagesView(DatabaseOutageMixin, APIView):
    """
    GET /api/ai/conversations/{id}/messages/?limit=30&before=<message id>

    Newest page by default; pass `next_before` from a response to load older
    messages. Results are oldest-first within the page. `limit` is 1-50.
    """
    permission_classes = [permissions.IsAuthenticated]
    read_throttle_scope = 'browse'
    throttle_classes = [ScopedReadThrottle]

    def get(self, request, id):
        try:
            page = message_page(request.user, id, before=request.query_params.get('before'),
                                limit=request.query_params.get('limit'))
        except AssistantError as exc:
            return _error(exc.code, exc.user_message, exc.http_status)
        return Response({
            'conversation_id': str(page['conversation'].id),
            'results': AIMessageSerializer(page['messages'], many=True).data,
            'has_more': page['has_more'],
            'next_before': page['next_before'],
        })
