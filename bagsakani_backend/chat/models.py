from django.conf import settings
from django.db import models
from django.utils import timezone

from config.storage_backends import get_chat_storage


class Conversation(models.Model):
    """
    A conversation thread between a Buyer and a Farmer/Seller.
    May optionally be anchored to a specific Product.
    """
    buyer = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='buyer_conversations',
        db_index=True
    )
    farmer = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='farmer_conversations',
        db_index=True
    )
    product = models.ForeignKey(
        'products.Product',
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='conversations'
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True, db_index=True)

    class Meta:
        ordering = ['-updated_at']
        indexes = [
            models.Index(fields=['buyer', 'farmer']),
            models.Index(fields=['-updated_at']),
        ]
        constraints = [
            # One thread per pair. Role assignment is deterministic (the
            # participant owning a seller profile is always the farmer), so two
            # concurrent requests to open the same chat collide here instead of
            # producing duplicate conversations.
            models.UniqueConstraint(
                fields=['buyer', 'farmer'],
                name='uniq_conversation_participants',
            ),
        ]

    def __str__(self):
        prod_title = f" [{self.product.name}]" if self.product else ""
        return f"Chat #{self.id}: {self.buyer.name} <-> {self.farmer.name}{prod_title}"

    def is_participant(self, user):
        """Check if a given user is either the buyer or the farmer."""
        if not user or not user.is_authenticated:
            return False
        return user.id == self.buyer_id or user.id == self.farmer_id

    def get_other_participant(self, user):
        """Return the other participant relative to the given user."""
        if user.id == self.buyer_id:
            return self.farmer
        return self.buyer

    def unread_count_for(self, user):
        """Count unread messages sent by the other party."""
        if not user or not user.is_authenticated:
            return 0
        return self.messages.filter(is_read=False).exclude(sender_id=user.id).count()

    @property
    def latest_message(self):
        return self.messages.order_by('-created_at').first()


# Longest text message accepted over REST or the WebSocket. The column is an
# unbounded TextField, so without this a single frame could store megabytes
# and fan them out to the other participant.
MAX_MESSAGE_CHARS = 2000


def chat_image_upload_to(instance, filename):
    """
    A random name for every chat photo. The bucket is private (signed URLs
    only, see config.storage_backends.SupabaseChatStorage); the random name
    also keeps the uploader's own file name (often a timestamp) out of it.
    """
    import os
    import uuid
    ext = os.path.splitext(filename)[1].lower()[:10]
    return f'chat_images/{uuid.uuid4().hex}{ext}'


class Message(models.Model):
    """
    A persistent chat message within a Conversation.
    Supports text and image attachments, and delivery / read receipts.
    """
    class MessageType(models.TextChoices):
        TEXT = 'text', 'Text'
        IMAGE = 'image', 'Image'

    conversation = models.ForeignKey(
        Conversation,
        on_delete=models.CASCADE,
        related_name='messages',
        db_index=True
    )
    sender = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='sent_messages',
        db_index=True
    )
    message_type = models.CharField(
        max_length=20,
        choices=MessageType.choices,
        default=MessageType.TEXT
    )
    content = models.TextField(blank=True, default='')
    image = models.ImageField(
        upload_to=chat_image_upload_to,
        storage=get_chat_storage,
        blank=True,
        null=True
    )
    is_read = models.BooleanField(default=False, db_index=True)
    read_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['created_at', 'id']
        indexes = [
            models.Index(fields=['conversation', 'created_at']),
            models.Index(fields=['conversation', 'is_read']),
        ]

    def __str__(self):
        snippet = (self.content[:30] + '...') if len(self.content) > 30 else self.content
        return f"Msg #{self.id} by {self.sender.name} ({self.message_type}): {snippet}"

    def mark_as_read(self):
        if not self.is_read:
            self.is_read = True
            self.read_at = timezone.now()
            self.save(update_fields=['is_read', 'read_at', 'updated_at'])


class ContactShareAttempt(models.Model):
    """
    Someone typed contact details in a chat before the pair had a paid order
    (the message was shown with them hidden). Only the kind is kept, never
    the text. Used for a gentle warning and the staff overview; never a ban.
    """

    class Kind(models.TextChoices):
        PHONE = 'phone', 'Phone number'
        EMAIL = 'email', 'Email'
        SOCIAL = 'social', 'Chat app / social contact'
        NUMBER_WORDS = 'number_words', 'Number written in words'

    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='contact_share_attempts')
    conversation = models.ForeignKey(Conversation, on_delete=models.CASCADE, related_name='contact_share_attempts')
    kind = models.CharField(max_length=16, choices=Kind.choices)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        ordering = ['-created_at']
        indexes = [models.Index(fields=['user', '-created_at'])]

    def __str__(self):
        return f'{self.user_id} {self.kind} in chat {self.conversation_id}'
