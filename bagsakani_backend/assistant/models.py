"""
Stored AI chat conversations.

A conversation belongs to exactly one user and is only ever read through
queries filtered by request.user. Earlier turns are loaded from here (never
from the client) as context for follow-up questions.

Only what the user saw is stored: the message text, the reply, its sources
(without query scope), cards (type + id) and status. Raw tool results and
routing internals are not persisted. Titles are cleaned of contact details
and order numbers (assistant.services.safe_title). Conversations are capped
per user, removed when the account is deleted (assistant.signals) and after
AI_CONVERSATION_RETENTION_DAYS (manage.py purge_ai_conversations).
"""
import uuid

from django.conf import settings
from django.db import models
from django.utils.translation import gettext_lazy as _


class AIConversation(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name='ai_conversations')
    title = models.CharField(max_length=120, blank=True, default='')
    message_count = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True, db_index=True)

    class Meta:
        verbose_name = _('AI Conversation')
        verbose_name_plural = _('AI Conversations')
        ordering = ['-updated_at']
        indexes = [models.Index(fields=['user', '-updated_at'], name='ai_conv_user_updated_idx')]

    def __str__(self):
        return f'{self.title or "Conversation"} ({self.id})'


class AIMessage(models.Model):
    class Role(models.TextChoices):
        USER = 'user', _('User')
        ASSISTANT = 'assistant', _('Assistant')

    conversation = models.ForeignKey(AIConversation, on_delete=models.CASCADE, related_name='messages')
    role = models.CharField(max_length=10, choices=Role.choices)
    content = models.TextField()
    # Assistant turns only.
    intent = models.CharField(max_length=40, blank=True, default='')
    status = models.CharField(max_length=20, blank=True, default='')
    verified = models.BooleanField(default=True)
    metadata = models.JSONField(default=dict, blank=True)  # sources, cards, route, clarification
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        verbose_name = _('AI Message')
        verbose_name_plural = _('AI Messages')
        ordering = ['created_at', 'id']
        indexes = [
            # Keyset pages: WHERE conversation_id = ? AND id < ? ORDER BY id DESC LIMIT n
            models.Index(fields=['conversation', '-id'], name='ai_msg_conv_id_desc_idx'),
        ]

    def __str__(self):
        return f'{self.role} message in {self.conversation_id}'
