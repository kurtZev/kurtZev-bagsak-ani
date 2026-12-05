from django.urls import path

from .views import (
    MyReviewsView,
    MyShopReviewsView,
    OrderReviewStatusView,
    ProductReviewsView,
    ReviewCreateView,
    ReviewDetailView,
    SellerRatingSummaryView,
    SellerReviewsView,
)

urlpatterns = [
    # Buyer review submission & history
    path('', ReviewCreateView.as_view(), name='review_create'),
    path('me/', MyReviewsView.as_view(), name='my_reviews'),

    # Seller-facing
    path('my-shop/', MyShopReviewsView.as_view(), name='my_shop_reviews'),

    # Public seller reviews
    path('sellers/<int:seller_id>/', SellerReviewsView.as_view(), name='seller_reviews'),
    path('sellers/<int:seller_id>/summary/', SellerRatingSummaryView.as_view(), name='seller_rating_summary'),

    # Public reviews of one exact product
    path('products/<int:product_id>/', ProductReviewsView.as_view(), name='product_reviews'),

    # Per-transaction review status
    path('orders/<int:order_id>/', OrderReviewStatusView.as_view(), name='order_review_status'),

    # Single review (kept last so it does not shadow the routes above)
    path('<int:id>/', ReviewDetailView.as_view(), name='review_detail'),
]
