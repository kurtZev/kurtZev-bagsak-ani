"""
The farmer's own tools (owner 2026-12-10):

- StockChange: every change to a post's stock, with who, when and why.
- WalkInSale / WalkInLine: cash sales to people who came to the farm, taken
  from the same stock. BagsakAni takes no fee on them and they are never in
  escrow or statements; they show only in the farmer's own money book.
- Expense: what the farm spent, for the monthly profit in the money book.

Only the farmer writes these. Staff and SmartPath support can read them to help.
"""
from decimal import Decimal

from django.conf import settings
from django.db import models
from django.utils import timezone

MONEY = {'max_digits': 12, 'decimal_places': 2}


class WalkInSale(models.Model):
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='walk_in_sales')
    number = models.CharField(max_length=30, unique=True)
    buyer_name = models.CharField(max_length=120, blank=True, default='')
    note = models.CharField(max_length=300, blank=True, default='')
    total = models.DecimalField(**MONEY, default=Decimal('0.00'))
    by_user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='+')
    sold_at = models.DateTimeField(default=timezone.now, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-sold_at', '-id']
        indexes = [models.Index(fields=['seller', '-sold_at'], name='walkin_seller_sold')]

    def __str__(self):
        return f'{self.number} P{self.total}'


class WalkInLine(models.Model):
    sale = models.ForeignKey(WalkInSale, on_delete=models.CASCADE, related_name='lines')
    product = models.ForeignKey('products.Product', on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='+')
    variant = models.ForeignKey('products.ProductVariant', on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='+')
    product_name = models.CharField(max_length=200)
    variant_label = models.CharField(max_length=120, blank=True, default='')
    unit = models.CharField(max_length=50, blank=True, default='')
    quantity = models.DecimalField(max_digits=10, decimal_places=2)
    unit_price = models.DecimalField(max_digits=10, decimal_places=2)
    line_total = models.DecimalField(**MONEY)

    class Meta:
        ordering = ['id']


class StockChange(models.Model):
    class Reason(models.TextChoices):
        FIRST = 'first', 'First stock'
        ADDED = 'added', 'Added stock'
        ORDER = 'order', 'Online order'
        RETURNED = 'returned', 'Order cancelled, stock back'
        WALK_IN = 'walk_in', 'Walk-in sale'
        SPOILED = 'spoiled', 'Spoiled or damaged'
        CORRECTED = 'corrected', 'Count corrected'
        EDITED = 'edited', 'Changed on the product form'
        HELD = 'held', 'Reserved by a buyer'
        HOLD_BACK = 'hold_back', 'Reservation ended, stock back'
        HARVEST = 'harvest', 'Harvest came in'

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='stock_changes')
    product = models.ForeignKey('products.Product', on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='stock_changes')
    product_name = models.CharField(max_length=200)
    variant = models.ForeignKey('products.ProductVariant', on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='+')
    variant_label = models.CharField(max_length=120, blank=True, default='')
    unit = models.CharField(max_length=50, blank=True, default='')
    change = models.DecimalField(max_digits=10, decimal_places=2)
    after = models.DecimalField(max_digits=10, decimal_places=2)
    reason = models.CharField(max_length=20, choices=Reason.choices, db_index=True)
    note = models.CharField(max_length=300, blank=True, default='')
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    walk_in = models.ForeignKey(WalkInSale, on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='stock_changes')
    by_user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='+')
    at = models.DateTimeField(default=timezone.now, db_index=True)

    class Meta:
        ordering = ['-at', '-id']
        indexes = [
            models.Index(fields=['product', '-at'], name='stockchange_product_at'),
            models.Index(fields=['seller', '-at'], name='stockchange_seller_at'),
        ]

    def __str__(self):
        return f'{self.product_name} {self.change:+} ({self.reason})'


class Expense(models.Model):
    class Category(models.TextChoices):
        SEEDS = 'seeds', 'Seeds and seedlings'
        FERTILIZER = 'fertilizer', 'Fertilizer and spray'
        TRANSPORT = 'transport', 'Transport and fuel'
        PACKAGING = 'packaging', 'Packaging'
        LABOR = 'labor', 'Labor'
        OTHER = 'other', 'Other'

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.CASCADE, related_name='expenses')
    category = models.CharField(max_length=20, choices=Category.choices)
    amount = models.DecimalField(**MONEY)
    spent_on = models.DateField(db_index=True)
    note = models.CharField(max_length=300, blank=True, default='')
    photo = models.ImageField(upload_to='expenses/%Y/%m/', null=True, blank=True)
    by_user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                related_name='+')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-spent_on', '-id']
        indexes = [models.Index(fields=['seller', 'spent_on'], name='expense_seller_day')]

    def __str__(self):
        return f'{self.get_category_display()} P{self.amount}'
