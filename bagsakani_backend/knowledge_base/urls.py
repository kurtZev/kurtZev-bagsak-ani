from django.urls import path

from .views import AskKnowledgeBaseView

urlpatterns = [
    path('ask/', AskKnowledgeBaseView.as_view(), name='knowledge_base_ask'),
]
