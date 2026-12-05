from django.conf import settings
from rest_framework import permissions, serializers, status

from ai_services.budget import time_budget
from rest_framework.response import Response
from rest_framework.views import APIView

from .answering import RAGError, answer_for_user


class AskSerializer(serializers.Serializer):
    question = serializers.CharField(max_length=4000, trim_whitespace=True)
    category = serializers.SlugField(max_length=100, required=False)
    top_k = serializers.IntegerField(min_value=1, max_value=10, required=False)


class AskKnowledgeBaseView(APIView):
    """
    POST /api/knowledge-base/ask/   {"question": "...", "category"?: "help", "top_k"?: 5}

    Answers from the BagsakAni documentation the caller may read (derived from
    the authenticated user, never from the request). The similarity threshold
    is server-side only.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'knowledge_base_ask'

    def post(self, request):
        serializer = AskSerializer(data=request.data)
        if not serializer.is_valid():
            return Response({'code': 'INVALID_QUESTION', 'error': 'Please type a question.',
                             'details': serializer.errors}, status=status.HTTP_400_BAD_REQUEST)
        data = serializer.validated_data
        try:
            # Embedding + LLM must finish within one budget (ai_services.budget).
            with time_budget(getattr(settings, 'AI_RAG_TIME_BUDGET_SECONDS', 60)):
                result = answer_for_user(request.user, data['question'],
                                         category=data.get('category'), top_k=data.get('top_k'))
        except RAGError as exc:
            return Response({'code': exc.code, 'error': exc.user_message}, status=exc.http_status)
        return Response(result.to_dict(), status=status.HTTP_200_OK)
