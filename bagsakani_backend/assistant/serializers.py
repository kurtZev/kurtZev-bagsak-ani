from django.conf import settings
from ai_services.messages import localize
from rest_framework import serializers

from .models import AIConversation, AIMessage

ERROR_MESSAGES = {
    'EMPTY_MESSAGE': 'Please type a question.',
    'MESSAGE_TOO_LONG': 'Please keep your message under {limit} characters.',
    'INVALID_CONVERSATION_ID': 'conversation_id must be a conversation id returned by this API.',
    'INVALID_REQUEST': 'The request is not valid.',
}


class ChatRequestSerializer(serializers.Serializer):
    """
    {"message": str, "conversation_id"?: uuid}

    Any other field (user_id, buyer_id, seller_id, history, ...) is ignored:
    identity comes from the JWT and history from the stored conversation.
    """
    message = serializers.CharField(allow_blank=True, trim_whitespace=True,
                                    error_messages={'required': 'EMPTY_MESSAGE', 'null': 'EMPTY_MESSAGE',
                                                    'invalid': 'INVALID_REQUEST'})
    conversation_id = serializers.UUIDField(required=False, allow_null=True,
                                            error_messages={'invalid': 'INVALID_CONVERSATION_ID'})

    @staticmethod
    def limit() -> int:
        return int(getattr(settings, 'AI_ASSISTANT_MAX_MESSAGE_CHARS', 1000))

    def validate_message(self, value):
        if not value.strip():
            raise serializers.ValidationError('EMPTY_MESSAGE')
        if len(value) > self.limit():
            raise serializers.ValidationError('MESSAGE_TOO_LONG')
        return value

    def first_error(self):
        """(code, message) for the first validation error, in this API's error format."""
        for field in ('message', 'conversation_id'):
            if field in self.errors:
                code = str(self.errors[field][0])
                code = code if code in ERROR_MESSAGES else 'INVALID_REQUEST'
                return code, localize(ERROR_MESSAGES[code]).format(limit=self.limit())
        return 'INVALID_REQUEST', localize(ERROR_MESSAGES['INVALID_REQUEST'])


class AIMessageSerializer(serializers.ModelSerializer):
    sources = serializers.SerializerMethodField()
    cards = serializers.SerializerMethodField()
    clarification = serializers.SerializerMethodField()
    general_information = serializers.SerializerMethodField()

    class Meta:
        model = AIMessage
        fields = ['id', 'role', 'content', 'intent', 'status', 'verified', 'sources', 'cards',
                  'clarification', 'general_information', 'created_at']

    def get_sources(self, obj):
        return obj.metadata.get('sources', [])

    def get_cards(self, obj):
        return obj.metadata.get('cards', [])

    def get_clarification(self, obj):
        return obj.metadata.get('clarification')

    def get_general_information(self, obj):
        return obj.metadata.get('general_information', '')


class AIConversationSerializer(serializers.ModelSerializer):
    class Meta:
        model = AIConversation
        fields = ['id', 'title', 'message_count', 'created_at', 'updated_at']


class ConversationTitleSerializer(serializers.Serializer):
    """POST (optional) and PATCH (required) body: {"title": "..."}. Cleaned in assistant.services."""
    title = serializers.CharField(max_length=200, allow_blank=True, trim_whitespace=True, required=False)
