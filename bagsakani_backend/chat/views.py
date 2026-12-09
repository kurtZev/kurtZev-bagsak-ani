import logging

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.db.models import Q
from django.utils import timezone
from rest_framework import generics, permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework.pagination import PageNumberPagination
from .models import Conversation, Message
from .serializers import (
    ConversationSerializer,
    ConversationCreateSerializer,
    MessageSerializer,
    MessageCreateSerializer,
)


logger = logging.getLogger(__name__)


class StandardResultsPagination(PageNumberPagination):
    page_size = 30
    page_size_query_param = 'page_size'
    max_page_size = 100


class ConversationListCreateView(generics.ListCreateAPIView):
    """
    GET: List all conversations for the authenticated user (as buyer or farmer).
    POST: Start or retrieve an existing conversation.
    """
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = StandardResultsPagination
    throttle_scope = 'chat_conversation'

    def get_queryset(self):
        user = self.request.user
        return Conversation.objects.filter(
            Q(buyer=user) | Q(farmer=user)
        ).select_related('buyer', 'farmer', 'product').prefetch_related('messages').order_by('-updated_at')

    def get_serializer_class(self):
        if self.request.method == 'POST':
            return ConversationCreateSerializer
        return ConversationSerializer

    def create(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data)
        if not serializer.is_valid():
            # Logged in full so the real reason is visible server-side; the
            # client still receives DRF's normal 400 payload.
            logger.warning(
                'Conversation create rejected for user %s. payload=%s errors=%s',
                request.user.id, dict(request.data), serializer.errors,
            )
            return Response(serializer.errors, status=status.HTTP_400_BAD_REQUEST)

        conversation = serializer.save()
        created = serializer.context.get('created', False)

        logger.info(
            'Conversation %s for user %s (buyer=%s farmer=%s) %s',
            conversation.id, request.user.id, conversation.buyer_id,
            conversation.farmer_id, 'created' if created else 'reused',
        )

        read_serializer = ConversationSerializer(conversation, context={'request': request})
        return Response(
            read_serializer.data,
            status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
        )


class ConversationDetailView(generics.RetrieveAPIView):
    """
    GET: Retrieve details of a single conversation.
    """
    permission_classes = [permissions.IsAuthenticated]
    serializer_class = ConversationSerializer

    def get_queryset(self):
        user = self.request.user
        return Conversation.objects.filter(
            Q(buyer=user) | Q(farmer=user)
        ).select_related('buyer', 'farmer', 'product')


class MessageListCreateView(generics.ListCreateAPIView):
    """
    GET: List paginated messages in a conversation.
    POST: Create a new message (text or image attachment).
    Broadcasts newly created message to the conversation's WebSocket channel layer group.
    """
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = StandardResultsPagination
    # Shared with ChatConsumer, so REST and WebSocket sends draw on one budget.
    throttle_scope = 'chat_message'

    def get_conversation(self):
        conv_id = self.kwargs['conversation_id']
        user = self.request.user
        try:
            conv = Conversation.objects.get(id=conv_id)
            if not conv.is_participant(user):
                return None
            return conv
        except Conversation.DoesNotExist:
            return None

    def get_queryset(self):
        conv = self.get_conversation()
        if not conv:
            return Message.objects.none()
        return conv.messages.select_related('sender').order_by('created_at')

    def get_serializer_class(self):
        if self.request.method == 'POST':
            return MessageCreateSerializer
        return MessageSerializer

    def create(self, request, *args, **kwargs):
        conv = self.get_conversation()
        if not conv:
            return Response(
                {'detail': 'Conversation not found or access denied.'},
                status=status.HTTP_404_NOT_FOUND
            )

        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        msg = serializer.save(
            conversation=conv,
            sender=request.user
        )
        conv.save(update_fields=['updated_at'])

        read_serializer = MessageSerializer(msg, context={'request': request})
        serialized_data = read_serializer.data
        from .contact_mask import record_attempts

        warning = record_attempts(msg)

        # Broadcast message to Channels group so WebSocket connected clients receive it
        channel_layer = get_channel_layer()
        if channel_layer:
            async_to_sync(channel_layer.group_send)(
                f"chat_{conv.id}",
                {
                    'type': 'chat_message',
                    'message': {
                        'id': msg.id,
                        'conversation_id': conv.id,
                        'sender_id': request.user.id,
                        'sender_name': request.user.name,
                        'sender_role': request.user.role,
                        'message_type': msg.message_type,
                        # Both participants get this: the same view as the REST list.
                        'content': serialized_data.get('content', ''),
                        'image': request.build_absolute_uri(msg.image.url) if msg.image else None,
                        'created_at': msg.created_at.isoformat(),
                        'is_read': msg.is_read,
                        'read_at': msg.read_at.isoformat() if msg.read_at else None,
                    },
                }
            )

        # Dispatch push notification if recipient is not actively in chat

        try:
            from .consumers import ChatConsumer
            from notifications.services import NotificationService
            recipient = conv.get_other_participant(request.user)
            is_in_chat = ChatConsumer.is_user_in_conversation(conv.id, recipient.id)
            NotificationService.notify_chat_message(
                message=msg,
                recipient=recipient,
                is_recipient_in_chat=is_in_chat,
            )
        except Exception:
            # The message is already committed above. Push delivery is a
            # side-effect only: a missing, expired or rejected FCM token must
            # never turn a saved message into a failed request.
            logger.exception(
                'Chat push notification failed for message %s; message itself was saved.',
                msg.id,
            )

        if warning:
            serialized_data = {**serialized_data, 'contact_warning': warning}
        return Response(serialized_data, status=status.HTTP_201_CREATED)



class MarkMessagesReadView(APIView):
    """
    POST: Mark messages in a conversation as read.
    Payload: { "message_ids": [1, 2, 3] } (or empty to mark all unread messages)
    """
    permission_classes = [permissions.IsAuthenticated]

    def post(self, request, conversation_id):
        user = request.user
        try:
            conv = Conversation.objects.get(id=conversation_id)
            if not conv.is_participant(user):
                return Response(
                    {'detail': 'Access denied.'},
                    status=status.HTTP_403_FORBIDDEN
                )
        except Conversation.DoesNotExist:
            return Response(
                {'detail': 'Conversation not found.'},
                status=status.HTTP_404_NOT_FOUND
            )

        message_ids = request.data.get('message_ids')
        now = timezone.now()

        qs = conv.messages.filter(is_read=False).exclude(sender=user)
        if message_ids and isinstance(message_ids, list):
            qs = qs.filter(id__in=message_ids)

        updated_ids = list(qs.values_list('id', flat=True))
        if updated_ids:
            qs.update(is_read=True, read_at=now, updated_at=now)

            # Broadcast read event via WebSocket
            channel_layer = get_channel_layer()
            if channel_layer:
                async_to_sync(channel_layer.group_send)(
                    f"chat_{conv.id}",
                    {
                        'type': 'chat_read',
                        'reader_id': user.id,
                        'message_ids': updated_ids,
                    }
                )

        return Response({
            'status': 'success',
            'marked_count': len(updated_ids),
            'marked_ids': updated_ids,
        }, status=status.HTTP_200_OK)


class MessageSuggestionsView(APIView):
    """
    GET /api/chat/suggestions/?product_id=12   (or ?conversation_id=5)

    Context-aware questions a buyer can tap to put into the message box. They
    are never sent automatically. Built from the product's live data, e.g. a
    pre-order question only for pre-order products, a bulk question only when
    the seller has wholesale tiers.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        from products.models import Product

        product = None
        product_id = request.query_params.get('product_id')
        conversation_id = request.query_params.get('conversation_id')
        if product_id:
            product = Product.objects.select_related('seller').filter(pk=product_id).first()
        elif conversation_id:
            conversation = Conversation.objects.select_related('product__seller').filter(
                pk=conversation_id,
            ).filter(Q(buyer=request.user) | Q(farmer=request.user)).first()
            product = conversation.product if conversation else None

        return Response({'suggestions': build_message_suggestions(product)})


def build_message_suggestions(product):
    if product is None:
        return [
            'Hello! What fresh produce do you have available today?',
            'Do you offer delivery?',
            'When can I pick up an order?',
        ]

    name = product.name
    suggestions = []
    if product.is_preorder:
        when = f' on {product.expected_harvest_date:%b %d}' if product.expected_harvest_date else ''
        suggestions.append(f'Can I pre-order {name} for the harvest{when}?')
    elif product.quantity <= 0:
        suggestions.append(f'Will {name} be back in stock soon?')
    else:
        suggestions.append(f'Is {name} still available?')
    suggestions.append(f'Is the {name} freshly harvested?')
    suggestions.append('What is the minimum order?')
    if product.bulk_prices.exists():
        suggestions.append('Can you tell me more about your bulk pricing?')
    else:
        suggestions.append('Do you offer bulk pricing?')
    suggestions.append('When can I pick this up?')
    if product.seller and product.seller.delivery_enabled:
        suggestions.append('Can you deliver to my area?')
    else:
        suggestions.append('Do you offer delivery?')
    if not product.is_preorder:
        suggestions.append('Can I pre-order for the next harvest?')
    return suggestions
