import logging

from django.shortcuts import get_object_or_404
from rest_framework import generics, permissions, status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.response import Response
from rest_framework.views import APIView

from orders.models import Order
from products.models import Product
from sellers.models import SellerProfile
from .models import Review
from .serializers import (
    ReviewCreateSerializer,
    ReviewSerializer,
    ReviewUpdateSerializer,
)
from .services import (
    order_review_state,
    product_rating_summary,
    rating_summary,
)

logger = logging.getLogger(__name__)


def _review_queryset():
    return (
        Review.objects
        .select_related('buyer', 'seller', 'order', 'product')
        .prefetch_related('photos')
    )


class ReviewCreateView(APIView):
    """
    POST /api/reviews/
    Creates a review for a completed order. Accepts JSON, or multipart with
    one or more `photos` files.
    """
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser, JSONParser]
    throttle_scope = 'review_create'

    def post(self, request):
        serializer = ReviewCreateSerializer(data=request.data, context={'request': request})
        serializer.is_valid(raise_exception=True)
        review = serializer.save()

        # Reuse the existing notification pipeline; a failure here must never
        # cost the buyer their review.
        try:
            from notifications.services import NotificationService
            NotificationService.notify_new_review(review)
        except Exception as exc:
            logger.error(f'Error triggering new review notification: {exc}')

        return Response(
            {
                'message': 'Thank you! Your review has been submitted.',
                'review': ReviewSerializer(review, context={'request': request}).data,
                'seller_rating': rating_summary(review.seller),
            },
            status=status.HTTP_201_CREATED,
        )


class ReviewDetailView(APIView):
    """
    GET    /api/reviews/{id}/  - Retrieve a single review.
    PATCH  /api/reviews/{id}/  - Buyer edits their own review inside the window.
    DELETE /api/reviews/{id}/  - Buyer withdraws their own review.
    """
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser, JSONParser]
    throttle_scope = 'review_modify'

    def get(self, request, id):
        review = get_object_or_404(_review_queryset(), id=id)
        return Response(
            ReviewSerializer(review, context={'request': request}).data,
            status=status.HTTP_200_OK,
        )

    def _owned(self, request, id):
        review = get_object_or_404(_review_queryset(), id=id)
        if review.buyer_id != request.user.id:
            return None, Response(
                {'detail': 'You can only change your own review.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        return review, None

    def patch(self, request, id):
        review, error = self._owned(request, id)
        if error is not None:
            return error

        serializer = ReviewUpdateSerializer(
            instance=review, data=request.data, partial=True, context={'request': request}
        )
        serializer.is_valid(raise_exception=True)
        review = serializer.save()

        return Response(
            {
                'message': 'Your review has been updated.',
                'review': ReviewSerializer(review, context={'request': request}).data,
                'seller_rating': rating_summary(review.seller),
            },
            status=status.HTTP_200_OK,
        )

    def delete(self, request, id):
        review, error = self._owned(request, id)
        if error is not None:
            return error

        review.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class SellerReviewsView(generics.ListAPIView):
    """
    GET /api/reviews/sellers/{seller_id}/
    Public list of reviews for one seller, newest first. `?limit=` trims the
    list for compact previews such as the product page.
    """
    serializer_class = ReviewSerializer
    permission_classes = [permissions.AllowAny]
    pagination_class = None

    def get_queryset(self):
        queryset = _review_queryset().filter(seller_id=self.kwargs['seller_id'])

        rating = self.request.query_params.get('rating')
        if rating and rating.isdigit():
            queryset = queryset.filter(rating=int(rating))

        limit = self.request.query_params.get('limit')
        if limit and limit.isdigit():
            queryset = queryset[:int(limit)]

        return queryset

    def list(self, request, *args, **kwargs):
        seller = get_object_or_404(SellerProfile, id=self.kwargs['seller_id'])
        serializer = self.get_serializer(self.get_queryset(), many=True)
        return Response(
            {
                'seller_id': seller.id,
                'shop_name': seller.shop_name,
                **rating_summary(seller),
                'reviews': serializer.data,
            },
            status=status.HTTP_200_OK,
        )


class ProductReviewsView(APIView):
    """
    GET /api/reviews/products/{product_id}/
    Public reviews of exactly this product (never its seller's other
    listings), with the product's own rating plus the shop's overall rating
    for the header. `?limit=` and `?rating=` work as on the seller list.
    """
    permission_classes = [permissions.AllowAny]

    def get(self, request, product_id):
        product = get_object_or_404(
            Product.objects.select_related('seller'), id=product_id
        )
        queryset = _review_queryset().filter(
            product_id=product.id, seller_id=product.seller_id
        )

        rating = request.query_params.get('rating')
        if rating and rating.isdigit():
            queryset = queryset.filter(rating=int(rating))

        limit = request.query_params.get('limit')
        if limit and limit.isdigit():
            queryset = queryset[:int(limit)]

        return Response(
            {
                'product_id': product.id,
                'product_name': product.name,
                'seller_id': product.seller_id,
                'shop_name': product.seller.shop_name,
                **product_rating_summary(product),
                'seller_rating': rating_summary(product.seller),
                'reviews': ReviewSerializer(queryset, many=True, context={'request': request}).data,
            },
            status=status.HTTP_200_OK,
        )


class SellerRatingSummaryView(APIView):
    """
    GET /api/reviews/sellers/{seller_id}/summary/
    Average rating, review count and star distribution only.
    """
    permission_classes = [permissions.AllowAny]

    def get(self, request, seller_id):
        seller = get_object_or_404(SellerProfile, id=seller_id)
        return Response(
            {'seller_id': seller.id, 'shop_name': seller.shop_name, **rating_summary(seller)},
            status=status.HTTP_200_OK,
        )


class MyReviewsView(generics.ListAPIView):
    """
    GET /api/reviews/me/
    Reviews written by the authenticated buyer.
    """
    serializer_class = ReviewSerializer
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = None

    def get_queryset(self):
        return _review_queryset().filter(buyer=self.request.user)


class MyShopReviewsView(APIView):
    """
    GET /api/reviews/my-shop/
    Reviews received by the authenticated seller, for the seller dashboard.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        seller = getattr(request.user, 'seller_profile', None)
        if seller is None:
            return Response(
                {'detail': 'Only registered sellers can view shop reviews.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        queryset = _review_queryset().filter(seller=seller)
        limit = request.query_params.get('limit')
        if limit and limit.isdigit():
            queryset = queryset[:int(limit)]

        return Response(
            {
                'seller_id': seller.id,
                'shop_name': seller.shop_name,
                **rating_summary(seller),
                'reviews': ReviewSerializer(queryset, many=True, context={'request': request}).data,
            },
            status=status.HTTP_200_OK,
        )


class OrderReviewStatusView(APIView):
    """
    GET /api/reviews/orders/{order_id}/
    Tells the buyer whether this transaction can still be reviewed, which
    sellers are outstanding, and returns any review already submitted.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request, order_id):
        order = get_object_or_404(Order, id=order_id)
        if order.user_id != request.user.id:
            return Response(
                {'detail': 'You can only view the review status of your own orders.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        state = order_review_state(order, request.user)
        reviews = _review_queryset().filter(order=order, buyer=request.user)

        return Response(
            {
                'order_id': order.id,
                'order_number': order.order_number,
                'status': order.status,
                **state,
                'reviews': ReviewSerializer(reviews, many=True, context={'request': request}).data,
            },
            status=status.HTTP_200_OK,
        )
