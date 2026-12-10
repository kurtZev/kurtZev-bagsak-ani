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
        # The cart page prefetches its lines with their prices; anywhere else,
        # load each line's product in the same query.
        if 'items' in getattr(self, '_prefetched_objects_cache', {}):
            items = self.items.all()
        else:
            items = self.items.select_related('product')
        for item in items:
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
    variant = models.ForeignKey(
        'products.ProductVariant',
        on_delete=models.CASCADE,
        related_name='cart_items',
        null=True,
        blank=True,
        db_index=True,
        help_text=_('Selected product option, when the product offers variants')
    )
    quantity = models.PositiveIntegerField(
        default=1,
        validators=[MinValueValidator(1)]
    )
    # The unit price last shown to the buyer (orders.price_guard). Checkout
    # refuses a line that now costs more until the buyer agrees.
    seen_unit_price = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Cart Item')
        verbose_name_plural = _('Cart Items')
        # The same product in two different variants is two separate lines.
        unique_together = ('cart', 'product', 'variant')
        ordering = ['created_at']

    def __str__(self):
        label = f" [{self.variant.label}]" if self.variant else ''
        return f"{self.quantity} x {self.product.name}{label} (User: {self.cart.user.email})"

    @property
    def price_quote(self):
        """Server-side price for this line's quantity (variant, sale and bulk rules)."""
        from products.services.pricing import quote

        return quote(self.product, self.variant, self.quantity)

    @property
    def unit_price(self):
        """Current unit price from database: variant override, sale or bulk tier."""
        return self.price_quote.unit_price

    @property
    def standard_unit_price(self):
        return self.price_quote.standard_price

    @property
    def available_stock(self):
        """Stock the buyer may draw from for this line (the pre-order pool for pre-orders)."""
        if self.variant:
            return self.variant.stock
        if self.product.is_preorder:
            return self.product.preorder_quantity or Decimal('0')
        return self.product.quantity

    @property
    def subtotal(self):
        """Line item subtotal calculated dynamically from database prices."""
        return (Decimal(self.quantity) * self.unit_price).quantize(Decimal('0.01'))
