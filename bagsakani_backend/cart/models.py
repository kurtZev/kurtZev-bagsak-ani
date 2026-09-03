from decimal import Decimal
from django.db import models
from django.conf import settings
from django.core.validators import MinValueValidator
from django.utils.translation import gettext_lazy as _


class Cart(models.Model):
    """
    Shopping Cart model belonging to one authenticated BUYER.
    """
    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name='cart',
        db_index=True
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Cart')
        verbose_name_plural = _('Carts')
        ordering = ['-created_at']

    def __str__(self):
        return f"Cart of {self.user.email}"

    @property
    def total_items(self):
        """Total quantity of all items in cart."""
        return sum(item.quantity for item in self.items.all())

    @property
    def total_unique_items(self):
        """Count of distinct products in cart."""
        return self.items.count()

    @property
    def subtotal(self):
        """
        Subtotal calculated purely from database prices: sum(item.quantity * product.price).
        Never trusts client-provided prices or subtotals.
        """
        total = Decimal('0.00')
        for item in self.items.select_related('product').all():
            total += item.subtotal
        return total.quantize(Decimal('0.01'))


class CartItem(models.Model):
    """
    Cart Item model representing a product and its requested quantity in a buyer's cart.
    """
    cart = models.ForeignKey(
        Cart,
        on_delete=models.CASCADE,
        related_name='items',
        db_index=True
    )
    product = models.ForeignKey(
        'products.Product',
        on_delete=models.CASCADE,
        related_name='cart_items',
        db_index=True
    )
    quantity = models.PositiveIntegerField(
        default=1,
        validators=[MinValueValidator(1)]
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Cart Item')
        verbose_name_plural = _('Cart Items')
        unique_together = ('cart', 'product')
        ordering = ['created_at']

    def __str__(self):
        return f"{self.quantity} x {self.product.name} (User: {self.cart.user.email})"

    @property
    def unit_price(self):
        """Current unit price from database."""
        return self.product.price

    @property
    def subtotal(self):
        """Line item subtotal calculated dynamically from database product price."""
        return (Decimal(self.quantity) * self.product.price).quantize(Decimal('0.01'))
