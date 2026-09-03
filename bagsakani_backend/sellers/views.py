from rest_framework import generics, status, permissions
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.parsers import MultiPartParser, FormParser, JSONParser
from django.shortcuts import get_object_or_404

from accounts.permissions import IsAdminRole
from .models import SellerProfile
from .serializers import (
    SellerProfileSerializer,
    SellerPublicSerializer,
    SellerRegistrationSerializer,
    SellerRejectionSerializer,
)


class SellerRegisterView(generics.CreateAPIView):
    """
    POST /api/sellers/apply/ or /api/sellers/register/
    Allows an authenticated BUYER to apply for a seller account with 2-tier verification and photo upload.
    """
    serializer_class = SellerRegistrationSerializer
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser, JSONParser]

    def create(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data, context={'request': request})
        serializer.is_valid(raise_exception=True)
        seller_profile = serializer.save()
        user = request.user
        return Response(
            {
                "status": "success",
                "message": "Seller registration submitted successfully! Your application is pending verification by an administrator.",
                "is_seller": False,
                "current_mode": "buyer",
                "seller": SellerProfileSerializer(seller_profile, context={'request': request}).data,
                "user": {
                    "id": user.id,
                    "name": user.name,
                    "email": user.email,
                    "phone": user.phone or '',
                    "role": user.role,
                    "is_buyer": user.is_buyer,
                    "is_seller": user.is_seller,
                    "has_seller_profile": True,
                    "seller_status": seller_profile.status,
                }
            },
            status=status.HTTP_201_CREATED
        )


class SellerApplicationStatusView(APIView):
    """
    GET /api/sellers/application-status/
    Returns the current seller application status for the logged-in user.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        profile = SellerProfile.objects.filter(user=request.user).first()
        if not profile:
            return Response(
                {
                    "has_applied": False,
                    "status": "NONE",
                    "message": "No seller application found.",
                },
                status=status.HTTP_200_OK
            )

        return Response(
            {
                "has_applied": True,
                "status": profile.status,
                "is_approved": profile.is_approved,
                "is_pending": profile.is_pending,
                "is_rejected": profile.is_rejected,
                "rejection_reason": profile.rejection_reason,
                "seller_type": profile.seller_type,
                "seller_type_display": profile.get_seller_type_display(),
                "shop_name": profile.shop_name,
                "created_at": profile.created_at,
                "seller": SellerProfileSerializer(profile, context={'request': request}).data,
            },
            status=status.HTTP_200_OK
        )


class SellerListView(generics.ListAPIView):
    """
    GET /api/sellers/
    Public listing of all APPROVED seller shops.
    """
    serializer_class = SellerPublicSerializer
    permission_classes = [permissions.AllowAny]

    def get_queryset(self):
        queryset = SellerProfile.objects.filter(status=SellerProfile.Status.APPROVED)
        search = self.request.query_params.get('search')
        if search:
            queryset = queryset.filter(shop_name__icontains=search.strip())
        return queryset


class SellerDetailView(generics.RetrieveAPIView):
    """
    GET /api/sellers/{id}/
    Public view of a specific APPROVED seller shop.
    """
    queryset = SellerProfile.objects.all()
    serializer_class = SellerPublicSerializer
    permission_classes = [permissions.AllowAny]
    lookup_field = 'id'

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and (user.is_staff or user.is_superuser or getattr(user, 'is_admin_user', False)):
            return SellerProfile.objects.all()
        if user.is_authenticated:
            return SellerProfile.objects.filter(models_q_filter(user))
        return SellerProfile.objects.filter(status=SellerProfile.Status.APPROVED)


def models_q_filter(user):
    from django.db.models import Q
    return Q(status=SellerProfile.Status.APPROVED) | Q(user=user)


class SellerProductsView(APIView):
    """
    GET /api/sellers/{id}/products/
    Returns products for a given seller shop.
    """
    permission_classes = [permissions.AllowAny]

    def get(self, request, id):
        from products.serializers import ProductSerializer
        seller = get_object_or_404(SellerProfile, id=id, status=SellerProfile.Status.APPROVED)
        products = seller.products.filter(is_available=True)
        serializer = ProductSerializer(products, many=True, context={'request': request})
        return Response(
            {
                "seller_id": seller.id,
                "shop_name": seller.shop_name,
                "products": serializer.data,
                "count": products.count(),
            },
            status=status.HTTP_200_OK
        )


class MySellerProfileView(generics.RetrieveUpdateAPIView):
    """
    GET /api/sellers/me/
    PATCH /api/sellers/me/
    Allows an authenticated seller to view/update their own seller profile.
    """
    serializer_class = SellerProfileSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_object(self):
        return get_object_or_404(SellerProfile, user=self.request.user)


# ==========================================
# ADMIN SELLER MANAGEMENT ENDPOINTS
# ==========================================

class AdminSellerApplicationsListView(generics.ListAPIView):
    """
    GET /api/sellers/applications/ or /api/admin/sellers/applications/
    Allows administrators to view seller applications.
    """
    serializer_class = SellerProfileSerializer
    permission_classes = [IsAdminRole]

    def get_queryset(self):
        queryset = SellerProfile.objects.all().select_related('user')
        status_param = self.request.query_params.get('status')
        if status_param:
            queryset = queryset.filter(status=status_param.upper())
        return queryset


class AdminApproveSellerView(APIView):
    """
    POST /api/sellers/{id}/approve/ or /api/admin/sellers/{id}/approve/
    Allows an administrator to approve a seller application.
    Promotes user role to SELLER and sets SellerProfile status to APPROVED.
    """
    permission_classes = [IsAdminRole]

    def post(self, request, id):
        seller_profile = get_object_or_404(SellerProfile, id=id)

        if seller_profile.status == SellerProfile.Status.APPROVED:
            return Response(
                {"message": "Seller is already approved.", "seller": SellerProfileSerializer(seller_profile).data},
                status=status.HTTP_200_OK
            )

        seller_profile.approve()

        return Response(
            {
                "message": "Seller application approved successfully. User upgraded to SELLER role.",
                "seller": SellerProfileSerializer(seller_profile).data
            },
            status=status.HTTP_200_OK
        )


class AdminRejectSellerView(APIView):
    """
    POST /api/sellers/{id}/reject/ or /api/admin/sellers/{id}/reject/
    Allows an administrator to reject a seller application.
    """
    permission_classes = [IsAdminRole]

    def post(self, request, id):
        seller_profile = get_object_or_404(SellerProfile, id=id)

        serializer = SellerRejectionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        reason = serializer.validated_data.get('reason', '')

        seller_profile.reject(reason=reason)

        return Response(
            {
                "message": "Seller application rejected.",
                "seller": SellerProfileSerializer(seller_profile).data
            },
            status=status.HTTP_200_OK
        )
