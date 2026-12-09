import asyncio
import logging
import time
from asgiref.sync import sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer
from channels.db import database_sync_to_async
from django.utils import timezone
from config import throttling
from . import presence
from .models import MAX_MESSAGE_CHARS, Conversation, Message

logger = logging.getLogger(__name__)

# Presence lives in the cache, not the database, so these are plain thread
# offloads rather than database_sync_to_async.
mark_presence_async = sync_to_async(presence.mark_present, thread_sensitive=False)
clear_presence_async = sync_to_async(presence.clear_presence, thread_sensitive=False)
# Rate-limit counters may live in the database cache, so this one does need
# database_sync_to_async's connection cleanup.
rate_limit_hit_async = database_sync_to_async(throttling.hit)


class ChatConsumer(AsyncJsonWebsocketConsumer):
    """
    WebSocket consumer handling real-time messaging, typing indicators,
    and read receipts between a Buyer and a Farmer/Seller.
    """
    @classmethod
    def is_user_in_conversation(cls, conversation_id, user_id):
        """Whether the user holds a live socket on this conversation, in any worker."""
        return presence.is_present(conversation_id, user_id)

    async def connect(self):
        self.user = self.scope.get('user')
        self.conversation_id = self.scope['url_route']['kwargs']['conversation_id']
        self.room_group_name = f"chat_{self.conversation_id}"

        # 1. Reject unauthenticated connections
        if not self.user or not self.user.is_authenticated:
            logger.warning(f"Unauthenticated WebSocket connection attempt for chat {self.conversation_id}")
            await self.close(code=4401)
            return

        # 2. Verify user is a conversation participant
        is_member = await self._is_conversation_member(self.conversation_id, self.user.id)
        if not is_member:
            logger.warning(
                f"Unauthorized WebSocket access: user {self.user.id} is not a member of chat {self.conversation_id}"
            )
            await self.close(code=4403)
            return

        # 3. Join the conversation group and accept
        await self.channel_layer.group_add(
            self.room_group_name,
            self.channel_name
        )
        await self.accept()

        # Track active presence in the shared cache so other workers can see it
        await mark_presence_async(self.conversation_id, self.user.id)
        self._presence_task = asyncio.ensure_future(self._presence_heartbeat())

        # Send connection confirmation
        await self.send_json({
            'type': 'connection',
            'status': 'connected',
            'conversation_id': int(self.conversation_id),
            'user_id': self.user.id,
        })

    async def disconnect(self, close_code):
        # Stop refreshing and drop the presence key. A second device of the same
        # user re-arms it on its own heartbeat, and a worker that dies without
        # reaching this point is covered by the key's TTL.
        task = getattr(self, '_presence_task', None)
        if task:
            task.cancel()
        if getattr(self, 'user', None) and getattr(self.user, 'is_authenticated', False):
            await clear_presence_async(self.conversation_id, self.user.id)

        # Leave room group
        if hasattr(self, 'room_group_name'):
            await self.channel_layer.group_discard(
                self.room_group_name,
                self.channel_name
            )


    async def receive_json(self, content):
        """
        Dispatch incoming events based on event 'type'.
        """
        # A socket outlives the access token it was opened with. Once that
        # token has expired, stop accepting frames on it: 4401 makes the app
        # renew the session and reconnect.
        token_exp = self.scope.get('token_exp')
        if token_exp is not None and time.time() >= float(token_exp):
            await self.close(code=4401)
            return

        if not isinstance(content, dict):
            return
        event_type = content.get('type')

        if event_type == 'message':
            await self._handle_message_event(content)
        elif event_type == 'typing':
            await self._handle_typing_event(content)
        elif event_type == 'read':
            await self._handle_read_event(content)
        else:
            await self.send_json({
                'type': 'error',
                'message': f"Unknown event type: {event_type}",
            })

    async def _handle_message_event(self, content):
        text = content.get('content', '')
        text = text.strip() if isinstance(text, str) else ''
        msg_type = content.get('message_type', 'text')

        # The socket carries JSON only, so an attachment can never arrive here.
        # Accepting one would persist a message with an empty image field.
        if msg_type != Message.MessageType.TEXT:
            await self.send_json({
                'type': 'error',
                'message': 'Attachments must be uploaded via POST /api/chat/conversations/<id>/messages/.',
            })
            return

        if not text:
            await self.send_json({
                'type': 'error',
                'message': 'Message content cannot be empty.',
            })
            return

        if len(text) > MAX_MESSAGE_CHARS:
            await self.send_json({
                'type': 'error',
                'message': f'Messages can be at most {MAX_MESSAGE_CHARS} characters.',
            })
            return

        # WebSocket frames never pass through DRF throttling, so apply the same
        # per-user chat_message budget the REST send endpoint uses.
        allowed, retry_after = await rate_limit_hit_async('chat_message', f'user:{self.user.pk}')
        if not allowed:
            await self.send_json({
                'type': 'error',
                'message': throttling.RATE_LIMITED_MESSAGE,
                'retry_after': retry_after,
            })
            return

        # Persist to database
        saved_msg = await self._save_message(
            conversation_id=self.conversation_id,
            sender=self.user,
            message_type=msg_type,
            content=text,
        )

        # Broadcast to conversation group
        await self.channel_layer.group_send(
            self.room_group_name,
            {
                'type': 'chat_message',
                'message': saved_msg,
            }
        )

        # Dispatch push notification if recipient is not actively viewing this room
        await self._dispatch_push_if_recipient_absent(saved_msg['id'])

        # Contact details hidden from the other person: a gentle note to the sender only.
        warning = await self._record_attempts(saved_msg['id'])
        if warning:
            await self.send_json({'type': 'notice', 'code': 'CONTACT_HIDDEN', 'message': warning})


    async def _handle_typing_event(self, content):
        is_typing = bool(content.get('is_typing', False))

        # Each typing frame is fanned out to the other participant; bound
        # them so a client cannot flood the channel layer. Dropped silently:
        # a missed indicator is harmless.
        allowed, _ = await rate_limit_hit_async('chat_typing', f'user:{self.user.pk}')
        if not allowed:
            return

        # Broadcast typing status without touching database
        await self.channel_layer.group_send(
            self.room_group_name,
            {
                'type': 'chat_typing',
                'sender_id': self.user.id,
                'sender_name': self.user.name,
                'is_typing': is_typing,
            }
        )

    async def _handle_read_event(self, content):
        message_ids = content.get('message_ids', [])
        if not isinstance(message_ids, list):
            return

        updated_ids = await self._mark_messages_read(
            conversation_id=self.conversation_id,
            user_id=self.user.id,
            message_ids=message_ids,
        )

        if updated_ids:
            await self.channel_layer.group_send(
                self.room_group_name,
                {
                    'type': 'chat_read',
                    'reader_id': self.user.id,
                    'message_ids': updated_ids,
                }
            )

    # ============================================================
    # GROUP EVENT HANDLERS (Invoked by channel_layer.group_send)
    # ============================================================

    async def chat_message(self, event):
        """Send message to WebSocket."""
        await self.send_json({
            'type': 'message',
            'message': event['message'],
        })

    async def chat_typing(self, event):
        """Send typing indicator to other party only."""
        if event['sender_id'] != self.user.id:
            await self.send_json({
                'type': 'typing',
                'sender_id': event['sender_id'],
                'sender_name': event['sender_name'],
                'is_typing': event['is_typing'],
            })

    async def chat_read(self, event):
        """Send read receipt notification."""
        await self.send_json({
            'type': 'read',
            'reader_id': event['reader_id'],
            'message_ids': event['message_ids'],
        })

    # ============================================================
    # ASYNC DATABASE HELPERS
    # ============================================================

    @database_sync_to_async
    def _is_conversation_member(self, conversation_id, user_id):
        try:
            conv = Conversation.objects.get(id=conversation_id)
            return conv.buyer_id == user_id or conv.farmer_id == user_id
        except (Conversation.DoesNotExist, ValueError):
            return False

    @database_sync_to_async
    def _save_message(self, conversation_id, sender, message_type, content):
        conv = Conversation.objects.get(id=conversation_id)
        msg = Message.objects.create(
            conversation=conv,
            sender=sender,
            message_type=message_type,
            content=content,
        )
        # Update conversation updated_at
        conv.save(update_fields=['updated_at'])

        from .contact_mask import shown_text

        return {
            'id': msg.id,
            'conversation_id': conv.id,
            'sender_id': sender.id,
            'sender_name': sender.name,
            'sender_role': sender.role,
            'message_type': msg.message_type,
            # Broadcast to both participants: numbers hidden until a paid order.
            'content': shown_text(msg),
            'image': msg.image.url if msg.image else None,
            'created_at': msg.created_at.isoformat(),
            'is_read': msg.is_read,
            'read_at': msg.read_at.isoformat() if msg.read_at else None,
        }

    @database_sync_to_async
    def _record_attempts(self, message_id):
        from .contact_mask import record_attempts

        msg = Message.objects.select_related('conversation').filter(id=message_id).first()
        return record_attempts(msg) if msg else ''

    @database_sync_to_async
    def _mark_messages_read(self, conversation_id, user_id, message_ids):
        now = timezone.now()
        # Only mark messages sent by the OTHER person that are unread
        qs = Message.objects.filter(
            conversation_id=conversation_id,
            id__in=message_ids,
            is_read=False
        ).exclude(sender_id=user_id)

        updated_ids = list(qs.values_list('id', flat=True))
        if updated_ids:
            qs.update(is_read=True, read_at=now, updated_at=now)
        return updated_ids

    @database_sync_to_async
    def _dispatch_push_if_recipient_absent(self, message_id):
        try:
            from notifications.services import NotificationService
            msg = Message.objects.select_related(
                'conversation', 'sender', 'conversation__buyer', 'conversation__farmer'
            ).get(id=message_id)
            recipient = msg.conversation.get_other_participant(msg.sender)
            is_in_chat = presence.is_present(msg.conversation_id, recipient.id)
            NotificationService.notify_chat_message(
                message=msg,
                recipient=recipient,
                is_recipient_in_chat=is_in_chat,
            )
        except Exception as e:
            logger.error(f"Error dispatching chat push notification: {e}")

    # ============================================================
    # PRESENCE HELPERS
    # ============================================================

    async def _presence_heartbeat(self):
        """Keep this user's presence key alive for as long as the socket is open."""
        try:
            while True:
                await asyncio.sleep(presence.PRESENCE_REFRESH_SECONDS)
                await mark_presence_async(self.conversation_id, self.user.id)
        except asyncio.CancelledError:
            raise
        except Exception as e:
            logger.error(f"Presence heartbeat failed for chat {self.conversation_id}: {e}")
