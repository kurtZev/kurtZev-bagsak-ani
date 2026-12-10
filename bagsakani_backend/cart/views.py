from rest_framework import generics, status
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import Cart, CartItem
from .serializers import (
    CartSerializer,
    CartItemSerializer,
    CartItemAddSerializer,
    CartItemUpdateSerializer,
)
from .permissions import IsBuyerUser, IsCartOwner


class CartDetailView(generics.RetrieveAPIView):
    """
    GET /api/cart/
    Retrieve the current authenticated buyer's shopping cart.
    Creates an empty cart automatically if none exists.
    """
    serializer_class = CartSerializer
    permission_classes = [IsAuthenticated, IsBuyerUser]

    def get_object(self):
        from products.services.listing import upcoming_sales_prefetch

        # Bulk tiers and sales up front: pricing each line read them again for
        # the unit price, subtotal and savings (~16 queries per line).
        cart, _ = Cart.objects.prefetch_related(
            'items__product__seller',
            'items__product__category',
            'items__product__bulk_prices',
            upcoming_sales_prefetch('items__product__scheduled_sales'),
            'items__variant',
        ).get_or_create(user=self.request.user)
        from orders.price_guard import refresh_cart_snapshot

        refresh_cart_snapshot(cart.items.all())
        return cart


class CartItemCreateView(generics.CreateAPIView):
    """
    POST /api/cart/items/
    Add a product to the buyer's cart or increment quantity if already present.
    Strictly validates product existence, availability, and stock against the database.
    """
    permission_classes = [IsAuthenticated, IsBuyerUser]
    serializer_class = CartItemAddSerializer

    def create(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data, context={'request': request})
        serializer.is_valid(raise_exception=True)
        cart_item = serializer.save()

        # Return full serialized CartItem
        response_serializer = CartItemSerializer(cart_item)
        return Response(response_serializer.data, status=status.HTTP_201_CREATED)


class CartItemDetailView(generics.RetrieveUpdateDestroyAPIView):
    """
    GET /api/cart/items/{id}/ - Retrieve a single cart item.
    PATCH /api/cart/items/{id}/ - Update quantity of a cart item.
    DELETE /api/cart/items/{id}/ - Remove a single cart item from the cart.
    """
    permission_classes = [IsAuthenticated, IsBuyerUser, IsCartOwner]
    lookup_field = 'id'

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and (user.is_staff or user.is_superuser or getattr(user, 'is_admin_user', False)):
            return CartItem.objects.select_related('product', 'product__seller', 'variant', 'cart').all()
        return CartItem.objects.filter(cart__user=user).select_related(
            'product', 'product__seller', 'variant', 'cart'
        )

    def get_serializer_class(self):
        if self.request.method in ['PATCH', 'PUT']:
            return CartItemUpdateSerializer
        return CartItemSerializer

    def update(self, request, *args, **kwargs):
        partial = kwargs.pop('partial', True)
        instance = self.get_object()
        serializer = self.get_serializer(instance, data=request.data, partial=partial)
        serializer.is_valid(raise_exception=True)
        self.perform_update(serializer)

        # Return the updated detailed item representation
        response_serializer = CartItemSerializer(instance)
        return Response(response_serializer.data, status=status.HTTP_200_OK)


class CartClearView(APIView):
    """
    DELETE /api/cart/clear/
    Removes all items from the authenticated buyer's cart.
    """
    permission_classes = [IsAuthenticated, IsBuyerUser]

    def delete(self, request, *args, **kwargs):
        try:
            cart = Cart.objects.get(user=request.user)
            cart.items.all().delete()
        except Cart.DoesNotExist:
            pass
        return Response(status=status.HTTP_204_NO_CONTENT)
