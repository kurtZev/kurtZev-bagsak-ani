"""
Seller identity verification API (/api/seller-verification/).

Every endpoint needs the signed-in user (JWT or Firebase-exchanged session)
and only ever touches that user's own verification: no endpoint accepts a
user or verification id. ID Analyzer is called from the workflow service,
never from the app.
"""
from django.conf import settings
from rest_framework import permissions, status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.response import Response
from rest_framework.views import APIView

from sellers.models import SellerProfile

from . import documents
from .models import SellerVerification
from .serializers import (
    DocumentSubmitSerializer,
    SelfieSubmitSerializer,
    SellerVerificationStatusSerializer,
    StartSerializer,
)
from .services import id_analyzer_service, workflow


def status_payload(user, verification=None):
    profile = SellerProfile.objects.filter(user=user).first()
    verification = verification or workflow.latest_for(user)
    problems = id_analyzer_service.configuration_problems()
    payload = {
        'status': verification.status if verification else SellerVerification.Status.NOT_STARTED,
        'is_seller': profile is not None and profile.status != SellerProfile.Status.REJECTED,
        'identity_verified': bool(profile and profile.identity_verified),
        'service_available': not problems,
        'mobile_step': workflow.mobile_step_enabled(),
        'supported_documents': documents.as_api_list(),
        'verification': SellerVerificationStatusSerializer(verification).data if verification else None,
    }
    if settings.DEBUG and problems:
        # Development only: which settings are missing (names, never values).
        payload['configuration'] = problems
    return payload


class _VerificationView(APIView):
    permission_classes = [permissions.IsAuthenticated]


class StatusView(_VerificationView):
    """GET: where the signed-in seller's verification stands."""

    def get(self, request):
        return Response(status_payload(request.user))


class StartView(_VerificationView):
    """POST {restart?}: begin (or resume / restart) a verification."""
    throttle_scope = 'seller_verification_start'

    def post(self, request):
        serializer = StartSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        verification = workflow.start(request.user, restart=serializer.validated_data['restart'])
        return Response(status_payload(request.user, verification), status=status.HTTP_200_OK)


class DocumentView(_VerificationView):
    """POST multipart: document_type, document_front, document_back (optional)."""
    parser_classes = [MultiPartParser, FormParser]
    throttle_scope = 'seller_verification_document'

    def post(self, request):
        serializer = DocumentSubmitSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        data = serializer.validated_data
        verification, feedback = workflow.submit_document(
            request.user, data['document_type'], data['document_front'], data.get('document_back'),
        )
        return Response({**status_payload(request.user, verification), 'result': feedback})


class SelfieView(_VerificationView):
    """POST multipart: selfie (1-3 frames captured live with the camera)."""
    parser_classes = [MultiPartParser, FormParser]
    throttle_scope = 'seller_verification_selfie'

    def post(self, request):
        serializer = SelfieSubmitSerializer(data={'selfie': request.FILES.getlist('selfie')})
        serializer.is_valid(raise_exception=True)
        verification, feedback = workflow.submit_selfie(request.user, serializer.validated_data['selfie'])
        return Response({**status_payload(request.user, verification), 'result': feedback})


class MobileConfirmView(_VerificationView):
    """
    POST (no body): use the account's phone number, verified with Firebase
    Phone Authentication through /api/auth/firebase/phone/verify/, for this
    verification. Moves on to the ID (or, for an older attempt whose ID and
    selfie are done, to admin review).
    """
    throttle_scope = 'seller_verification_mobile_confirm'

    def post(self, request):
        verification = workflow.confirm_mobile(request.user)
        return Response(status_payload(request.user, verification))
