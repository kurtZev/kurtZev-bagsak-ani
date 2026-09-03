from decimal import Decimal
from django.db.models import Q
from rest_framework import generics, status, filters
from rest_framework.response import Response

from .models import Category, Product
from .serializers import CategorySerializer, ProductSerializer
from .permissions import IsAdminOrReadOnly, IsProductSellerOrAdminOrReadOnly


class CategoryListCreateView(generics.ListCreateAPIView):
    """
    GET /api/categories/ - List all active categories (or all categories if Admin).
    POST /api/categories/ - Create a new category (Admin only).
    """
    serializer_class = CategorySerializer
    permission_classes = [IsAdminOrReadOnly]

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and (user.is_staff or user.is_superuser or getattr(user, 'is_admin_user', False)):
            return Category.objects.all()
        return Category.objects.filter(is_active=True)


class CategoryDetailView(generics.RetrieveUpdateDestroyAPIView):
    """
    GET /api/categories/{id}/ - Retrieve a category.
    PUT /api/categories/{id}/ - Update a category (Admin only).
    PATCH /api/categories/{id}/ - Partial update a category (Admin only).
    DELETE /api/categories/{id}/ - Delete a category (Admin only).
    """
    queryset = Category.objects.all()
    serializer_class = CategorySerializer
    permission_classes = [IsAdminOrReadOnly]
    lookup_field = 'id'


class ProductListCreateView(generics.ListCreateAPIView):
    """
    GET /api/products/ - List products with search and filtering.
    POST /api/products/ - Create a product (Approved SELLER or ADMIN).
    """
    serializer_class = ProductSerializer
    permission_classes = [IsProductSellerOrAdminOrReadOnly]

    def get_queryset(self):
        queryset = Product.objects.select_related('seller', 'category', 'seller__user').all()

        # Search parameter (?search=tomato)
        search = self.request.query_params.get('search')
        if search:
            search_term = search.strip()
            queryset = queryset.filter(
                Q(name__icontains=search_term) |
                Q(description__icontains=search_term) |
                Q(category__name__icontains=search_term) |
                Q(seller__shop_name__icontains=search_term)
            )

        # Filter by category (?category=1 or ?category_id=1)
        category_id = self.request.query_params.get('category') or self.request.query_params.get('category_id')
        if category_id:
            queryset = queryset.filter(category_id=category_id)

        # Filter by seller (?seller=1 or ?seller_id=1)
        seller_id = self.request.query_params.get('seller') or self.request.query_params.get('seller_id')
        if seller_id:
            queryset = queryset.filter(seller_id=seller_id)

        # Price filtering (?min_price=10&max_price=100)
        min_price = self.request.query_params.get('min_price')
        if min_price:
            try:
                queryset = queryset.filter(price__gte=Decimal(min_price))
            except Exception:
                pass

        max_price = self.request.query_params.get('max_price')
        if max_price:
            try:
                queryset = queryset.filter(price__lte=Decimal(max_price))
            except Exception:
                pass

        # Availability filter (?is_available=true/false)
        is_available = self.request.query_params.get('is_available')
        if is_available is not None:
            val = is_available.lower() in ('true', '1', 't')
            queryset = queryset.filter(is_available=val)

        # Ordering (?ordering=price, -price, created_at, -created_at)
        ordering = self.request.query_params.get('ordering')
        if ordering:
            valid_fields = ['price', '-price', 'created_at', '-created_at', 'name', '-name', 'quantity', '-quantity']
            if ordering in valid_fields:
                queryset = queryset.order_by(ordering)

        return queryset

    def perform_create(self, serializer):
        serializer.save()


class ProductDetailView(generics.RetrieveUpdateDestroyAPIView):
    """
    GET /api/products/{id}/ - Retrieve a product.
    PUT /api/products/{id}/ - Replace a product (Seller owner or Admin).
    PATCH /api/products/{id}/ - Partial update a product (Seller owner or Admin).
    DELETE /api/products/{id}/ - Delete a product (Seller owner or Admin).
    """
    queryset = Product.objects.select_related('seller', 'category', 'seller__user').all()
    serializer_class = ProductSerializer
    permission_classes = [IsProductSellerOrAdminOrReadOnly]
    lookup_field = 'id'


class SellerMyProductsView(generics.ListCreateAPIView):
    """
    GET /api/products/mine/ - Returns only products owned by the authenticated seller.
    POST /api/products/mine/ - Creates a new product for the authenticated seller.
    """
    serializer_class = ProductSerializer
    permission_classes = [IsProductSellerOrAdminOrReadOnly]

    def get_queryset(self):
        user = self.request.user
        if not hasattr(user, 'seller_profile'):
            return Product.objects.none()
        return Product.objects.filter(seller=user.seller_profile).select_related('category').order_by('-created_at')

