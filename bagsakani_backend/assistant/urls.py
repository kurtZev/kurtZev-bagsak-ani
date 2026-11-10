from django.urls import path

from .views import AIChatView, AIConversationDetailView, AIConversationListView, AIConversationMessagesView

urlpatterns = [
    path('chat/', AIChatView.as_view(), name='ai_chat'),
    path('conversations/', AIConversationListView.as_view(), name='ai_conversations'),
    path('conversations/<uuid:id>/', AIConversationDetailView.as_view(), name='ai_conversation_detail'),
    path('conversations/<uuid:id>/messages/', AIConversationMessagesView.as_view(), name='ai_conversation_messages'),
]
