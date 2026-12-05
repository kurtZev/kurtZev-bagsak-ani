from rest_framework import permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from . import services
from .models import SellerAgreementAcceptance
from .serializers import (
    AcceptInputSerializer,
    SellerAgreementAcceptanceSerializer,
    SellerAgreementSerializer,
)


def _seller(user):
    return getattr(user, 'seller_profile', None)


class CurrentSellerAgreementView(APIView):
    """GET /api/seller-agreement/current/ -- the agreement text and the caller's status."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        agreement = services.current_agreement()
        if agreement is None:
            return Response({'agreement': None, 'status': services.status_for(_seller(request.user))})
        return Response({
            'agreement': SellerAgreementSerializer(agreement).data,
            'status': services.status_for(_seller(request.user)),
        })


class SellerAgreementStatusView(APIView):
    """GET /api/seller-agreement/status/ -- whether the caller must accept before selling."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        return Response(services.status_for(_seller(request.user)))


class AcceptSellerAgreementView(APIView):
    """
    POST /api/seller-agreement/accept/ {"version": "1.0", "agreed": true}

    Only the version currently in force can be accepted, so an app showing
    an outdated text cannot record consent to it. Repeating the request is
    harmless: the first acceptance is returned.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'seller_agreement'

    def post(self, request):
        seller = _seller(request.user)
        if seller is None:
            return Response({'detail': 'Only seller accounts accept the Seller Agreement.'},
                            status=status.HTTP_403_FORBIDDEN)
        data = AcceptInputSerializer(data=request.data)
        data.is_valid(raise_exception=True)
        agreement = services.current_agreement()
        if agreement is None:
            return Response({'detail': 'No Seller Agreement is in effect.'}, status=status.HTTP_404_NOT_FOUND)
        if data.validated_data['version'] != agreement.version:
            return Response(
                {'detail': 'The Seller Agreement was updated. Please review the latest version.',
                 'current_version': agreement.version},
                status=status.HTTP_409_CONFLICT,
            )
        acceptance, created = services.accept(seller, request.user, agreement, request)
        return Response(
            {'acceptance': SellerAgreementAcceptanceSerializer(acceptance).data,
             'status': services.status_for(seller)},
            status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
        )


class SellerAgreementHistoryView(APIView):
    """GET /api/seller-agreement/history/ -- the caller's own acceptances, newest first."""
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = _seller(request.user)
        rows = SellerAgreementAcceptance.objects.filter(seller=seller) if seller else []
        return Response(SellerAgreementAcceptanceSerializer(rows, many=True).data)
