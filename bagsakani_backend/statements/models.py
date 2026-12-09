"""
Weekly Statement of Account (SOA) records.

Every number on a statement is computed on the server from real order
records (see ``statements.services``) and stored with the statement, so a
statement reads the same forever even if an order, product or setting
changes later. Rules kept by these models:

* One statement per seller per reporting week (unique constraint).
* An order line is counted as a sale in at most one statement.
* A finalized or paid statement's figures never change; only its payout
  fields may move between Finalized and Paid. Later corrections are
  ``FinancialAdjustment`` rows carried into the seller's next statement.
* Audit-log rows are append-only.
"""
from decimal import Decimal

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import MaxValueValidator, MinValueValidator
from django.db import models
from django.db.models import Q
from django.utils.translation import gettext_lazy as _

MONEY = dict(max_digits=14, decimal_places=2, default=Decimal('0.00'))

OLD_PAYOUT_NOTE = (
    'Buyers pay sellers directly (cash on delivery, GCash, Maya or bank transfer), so BagsakAni does '
    'not hold seller sales money. A statement is marked Paid once BagsakAni confirms it is settled.'
)
DEFAULT_PAYOUT_NOTE = (
    'Cash sales are paid to you by the buyer; the BagsakAni fee on them is added to your balance. Online '
    'payments are held by BagsakAni and released to you, after the fee, once the buyer receives the order. '
    'A statement is marked Paid once BagsakAni confirms it is settled.'
)


class FinancialSettings(models.Model):
    """
    Admin-editable statement configuration (one row).

    The fee a farmer pays is NOT set here. It is fixed on each order line
    when the order is made (market.commission: MarketSettings 5%, or the
    suki rate) and statements copy that stored amount. ``commission_rate_percent``
    is the retired statement-wide rate: kept only so old rows load, never
    read, and hidden from the admin so it cannot disagree with the orders.
    """
    commission_rate_percent = models.DecimalField(
        max_digits=5, decimal_places=2, default=Decimal('0.00'),
        validators=[MinValueValidator(Decimal('0')), MaxValueValidator(Decimal('100'))],
        help_text=_('Retired, not used. The fee comes from each order line (Market settings).'),
    )
    payout_note = models.TextField(default=DEFAULT_PAYOUT_NOTE, help_text=_('Printed on every statement.'))
    auto_generate = models.BooleanField(
        default=True, help_text=_('Generate last week\'s statements automatically every Monday.'),
    )
    updated_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Financial settings')
        verbose_name_plural = _('Financial settings')

    def __str__(self):
        return 'Statement settings'

    def save(self, *args, **kwargs):
        self.pk = 1
        super().save(*args, **kwargs)

    @classmethod
    def load(cls):
        obj, _created = cls.objects.get_or_create(pk=1)
        return obj


class SellerStatement(models.Model):
    class Status(models.TextChoices):
        PENDING = 'PENDING', _('Pending')
        FINALIZED = 'FINALIZED', _('Finalized')
        PAID = 'PAID', _('Paid')

    # Fields that never change once the statement is finalized.
    FINANCIAL_FIELDS = (
        'statement_number', 'seller_id', 'seller_name', 'seller_owner_name', 'seller_account_id',
        'period_start', 'period_end', 'period_start_at', 'period_end_at', 'generated_at',
        'commission_rate_percent', 'commission_rate_label', 'completed_sales_count', 'transaction_count', 'gross_sales',
        'platform_fees', 'refunds_adjustments', 'other_deductions', 'net_earnings',
        'deductions_breakdown', 'finalized_at',
    )

    statement_number = models.CharField(max_length=40, unique=True)
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.PROTECT, related_name='statements')
    seller_name = models.CharField(max_length=255)
    seller_owner_name = models.CharField(max_length=255, blank=True, default='')
    seller_account_id = models.PositiveBigIntegerField(help_text=_('The seller\'s user account ID.'))

    # Monday..Sunday (Asia/Manila); *_at are the exact instants, end exclusive.
    period_start = models.DateField(db_index=True)
    period_end = models.DateField()
    period_start_at = models.DateTimeField()
    period_end_at = models.DateTimeField()

    generated_at = models.DateTimeField()
    finalized_at = models.DateTimeField(null=True, blank=True)
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.FINALIZED, db_index=True)

    # The normal (highest) rate charged on the week's sales; 0 when none were
    # charged. commission_rate_label is what people read, e.g. "5% (3% on
    # suki orders)". Both come from the order lines, never from a setting.
    commission_rate_percent = models.DecimalField(max_digits=5, decimal_places=2, default=Decimal('0.00'))
    commission_rate_label = models.CharField(max_length=80, blank=True, default='')
    completed_sales_count = models.PositiveIntegerField(default=0, help_text=_('Completed orders counted.'))
    transaction_count = models.PositiveIntegerField(default=0, help_text=_('Lines on the statement.'))
    gross_sales = models.DecimalField(**MONEY)
    platform_fees = models.DecimalField(**MONEY)
    refunds_adjustments = models.DecimalField(**MONEY, help_text=_('Signed: refunds are negative.'))
    other_deductions = models.DecimalField(**MONEY)
    net_earnings = models.DecimalField(**MONEY)
    deductions_breakdown = models.JSONField(default=list, blank=True)

    paid_at = models.DateTimeField(null=True, blank=True)
    paid_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )
    payout_reference = models.CharField(max_length=120, blank=True, default='')
    payout_note = models.TextField(blank=True, default='')

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-period_start', 'seller_name']
        verbose_name = _('Seller statement')
        verbose_name_plural = _('Seller statements')
        constraints = [
            models.UniqueConstraint(fields=['seller', 'period_start'], name='uniq_statement_seller_period'),
        ]
        indexes = [
            models.Index(fields=['seller', '-period_start'], name='stmt_seller_period_idx'),
            models.Index(fields=['status', 'period_start'], name='stmt_status_period_idx'),
        ]

    def __str__(self):
        return f'{self.statement_number} · {self.seller_name} · {self.period_start}–{self.period_end}'

    @property
    def is_locked(self):
        return self.status in (self.Status.FINALIZED, self.Status.PAID)

    def save(self, *args, **kwargs):
        if self.pk:
            previous = SellerStatement.objects.filter(pk=self.pk).values(*self.FINANCIAL_FIELDS, 'status').first()
            if previous and previous['status'] != self.Status.PENDING:
                changed = [f for f in self.FINANCIAL_FIELDS if getattr(self, f) != previous[f]]
                if changed:
                    raise ValidationError(
                        f'A finalized statement cannot be changed ({", ".join(changed)}). '
                        'Record a financial adjustment instead.'
                    )
                if self.status == self.Status.PENDING:
                    raise ValidationError('A finalized statement cannot return to Pending.')
        super().save(*args, **kwargs)

    def delete(self, *args, **kwargs):
        raise ValidationError('Statements are permanent financial records and cannot be deleted.')


class FinancialAdjustment(models.Model):
    """A signed correction carried into the seller's next statement."""

    class Kind(models.TextChoices):
        REFUND = 'REFUND', _('Refund')
        CANCELLATION = 'CANCELLATION', _('Cancelled after statement')
        DISPUTE = 'DISPUTE', _('Dispute settlement')
        CORRECTION = 'CORRECTION', _('Correction')

    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.PROTECT, related_name='financial_adjustments')
    kind = models.CharField(max_length=20, choices=Kind.choices)
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    order_item = models.ForeignKey(
        'orders.OrderItem', on_delete=models.SET_NULL, null=True, blank=True, related_name='financial_adjustments',
    )
    order_number = models.CharField(max_length=50, blank=True, default='')
    source_statement = models.ForeignKey(
        SellerStatement, on_delete=models.PROTECT, null=True, blank=True, related_name='adjustments_raised',
        help_text=_('The finalized statement that counted the original sale.'),
    )
    applied_statement = models.ForeignKey(
        SellerStatement, on_delete=models.PROTECT, null=True, blank=True, related_name='adjustments_applied',
        help_text=_('The statement this adjustment was carried into.'),
    )
    # Signed amounts: a refund lowers gross (negative) and returns any fee charged on it (negative fee).
    gross_amount = models.DecimalField(max_digits=14, decimal_places=2)
    fee_amount = models.DecimalField(max_digits=14, decimal_places=2, default=Decimal('0.00'))
    reason = models.TextField()
    effective_at = models.DateTimeField(db_index=True, help_text=_('When the change happened.'))
    created_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
        help_text=_('Empty when recorded automatically.'),
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-effective_at']
        verbose_name = _('Financial adjustment')
        verbose_name_plural = _('Financial adjustments')
        constraints = [
            models.UniqueConstraint(
                fields=['order_item'], condition=Q(kind='CANCELLATION'), name='uniq_cancellation_per_item',
            ),
        ]
        indexes = [models.Index(fields=['seller', 'applied_statement'], name='adj_seller_applied_idx')]

    def __str__(self):
        return f'{self.get_kind_display()} {self.gross_amount} · {self.seller}'

    @property
    def net_amount(self):
        return self.gross_amount - self.fee_amount

    def save(self, *args, **kwargs):
        if self.pk:
            previous = FinancialAdjustment.objects.filter(pk=self.pk).values('applied_statement_id').first()
            if previous and previous['applied_statement_id']:
                raise ValidationError('An adjustment already carried into a statement cannot be changed.')
        super().save(*args, **kwargs)

    def delete(self, *args, **kwargs):
        if self.applied_statement_id:
            raise ValidationError('An adjustment already carried into a statement cannot be deleted.')
        return super().delete(*args, **kwargs)


class SellerStatementItem(models.Model):
    class ItemType(models.TextChoices):
        SALE = 'SALE', _('Sale')
        ADJUSTMENT = 'ADJUSTMENT', _('Adjustment')

    statement = models.ForeignKey(SellerStatement, on_delete=models.PROTECT, related_name='items')
    item_type = models.CharField(max_length=20, choices=ItemType.choices, default=ItemType.SALE)
    order = models.ForeignKey('orders.Order', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    order_item = models.ForeignKey(
        'orders.OrderItem', on_delete=models.SET_NULL, null=True, blank=True, related_name='statement_lines',
    )
    adjustment = models.ForeignKey(
        FinancialAdjustment, on_delete=models.PROTECT, null=True, blank=True, related_name='statement_lines',
    )

    # Snapshot of the transaction as it was counted.
    order_number = models.CharField(max_length=50, blank=True, default='')
    description = models.CharField(max_length=300)
    variant_label = models.CharField(max_length=200, blank=True, default='')
    quantity = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    unit = models.CharField(max_length=50, blank=True, default='')
    unit_price = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    payment_method = models.CharField(max_length=20, blank=True, default='')
    transaction_method = models.CharField(max_length=20, blank=True, default='')
    order_status = models.CharField(max_length=20, blank=True, default='')
    transaction_at = models.DateTimeField(help_text=_('Completion time for sales; effective time for adjustments.'))
    is_late = models.BooleanField(default=False, help_text=_('Completed in an earlier week but recorded now.'))

    gross_amount = models.DecimalField(max_digits=14, decimal_places=2)
    fee_amount = models.DecimalField(max_digits=14, decimal_places=2, default=Decimal('0.00'))
    net_amount = models.DecimalField(max_digits=14, decimal_places=2)
    # Sales: the rate stored on the order line (null on orders made before
    # fees, which carry no fee) and whether it was a suki order.
    fee_rate_percent = models.DecimalField(max_digits=5, decimal_places=2, null=True, blank=True)
    is_suki = models.BooleanField(default=False)

    class Meta:
        ordering = ['transaction_at', 'id']
        verbose_name = _('Statement transaction')
        verbose_name_plural = _('Statement transactions')
        constraints = [
            # A sale can never be counted twice, whichever statement or run tries.
            models.UniqueConstraint(fields=['order_item'], condition=Q(item_type='SALE'), name='uniq_sale_counted_once'),
            models.UniqueConstraint(
                fields=['adjustment'], condition=Q(adjustment__isnull=False), name='uniq_adjustment_applied_once',
            ),
        ]

    def __str__(self):
        return f'{self.get_item_type_display()} {self.order_number} {self.net_amount}'

    def save(self, *args, **kwargs):
        if self.pk and SellerStatementItem.objects.filter(pk=self.pk).exists():
            raise ValidationError('Statement transactions cannot be changed.')
        super().save(*args, **kwargs)

    def delete(self, *args, **kwargs):
        raise ValidationError('Statement transactions cannot be deleted.')


class FinancialAuditLog(models.Model):
    class Action(models.TextChoices):
        STATEMENT_GENERATED = 'STATEMENT_GENERATED', _('Statement generated')
        GENERATION_FAILED = 'GENERATION_FAILED', _('Statement generation failed')
        GENERATION_REQUESTED = 'GENERATION_REQUESTED', _('Generation requested by admin')
        MARKED_PAID = 'MARKED_PAID', _('Marked as paid')
        PAYMENT_REVERTED = 'PAYMENT_REVERTED', _('Payment reverted to unpaid')
        ADJUSTMENT_CREATED = 'ADJUSTMENT_CREATED', _('Adjustment recorded')
        SETTINGS_CHANGED = 'SETTINGS_CHANGED', _('Financial settings changed')
        EXPORTED = 'EXPORTED', _('Records exported')

    action = models.CharField(max_length=40, choices=Action.choices, db_index=True)
    actor = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )
    actor_email = models.CharField(max_length=254, blank=True, default='', help_text=_('Empty for the system.'))
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    statement = models.ForeignKey(SellerStatement, on_delete=models.SET_NULL, null=True, blank=True, related_name='audit_logs')
    adjustment = models.ForeignKey(FinancialAdjustment, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    details = models.JSONField(default=dict, blank=True)
    ip_address = models.GenericIPAddressField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True, db_index=True)

    class Meta:
        ordering = ['-created_at']
        verbose_name = _('Financial audit log entry')
        verbose_name_plural = _('Financial audit log')

    def __str__(self):
        return f'{self.created_at:%Y-%m-%d %H:%M} {self.get_action_display()} by {self.actor_email or "system"}'

    def save(self, *args, **kwargs):
        if self.pk and FinancialAuditLog.objects.filter(pk=self.pk).exists():
            raise ValidationError('Audit log entries cannot be changed.')
        super().save(*args, **kwargs)

    def delete(self, *args, **kwargs):
        raise ValidationError('Audit log entries cannot be deleted.')


class StatementGenerationRun(models.Model):
    """One attempt at generating a week's statements, kept for monitoring and retries."""

    class Trigger(models.TextChoices):
        AUTO = 'AUTO', _('Automatic (weekly)')
        COMMAND = 'COMMAND', _('Scheduled command')
        MANUAL = 'MANUAL', _('Admin request')

    class Status(models.TextChoices):
        RUNNING = 'RUNNING', _('Running')
        SUCCESS = 'SUCCESS', _('Success')
        PARTIAL = 'PARTIAL', _('Some sellers failed')
        FAILED = 'FAILED', _('Failed')

    period_start = models.DateField(db_index=True)
    trigger = models.CharField(max_length=20, choices=Trigger.choices)
    triggered_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+',
    )
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.RUNNING)
    created_count = models.PositiveIntegerField(default=0)
    skipped_count = models.PositiveIntegerField(default=0)
    failed_count = models.PositiveIntegerField(default=0)
    error = models.TextField(blank=True, default='')
    started_at = models.DateTimeField(auto_now_add=True)
    finished_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ['-started_at']
        verbose_name = _('Statement generation run')
        verbose_name_plural = _('Statement generation runs')

    def __str__(self):
        return f'Week of {self.period_start}: {self.get_status_display()} ({self.created_count} created)'


class SalesRecord(models.Model):
    """
    A farm's "Sales record" for one month or one year: totals of orders
    completed in the app, by product. Kept exactly as issued so the check code
    printed on the PDF can be verified later by a lender or the MAO on the
    public /verify/ page (which shows only the farm name, period and totals).
    """

    class Period(models.TextChoices):
        MONTH = 'MONTH', _('Month')
        YEAR = 'YEAR', _('Year')

    code = models.CharField(max_length=20, unique=True)
    seller = models.ForeignKey('sellers.SellerProfile', on_delete=models.SET_NULL, null=True,
                               related_name='sales_records')
    period_kind = models.CharField(max_length=5, choices=Period.choices)
    period_start = models.DateField()
    period_end = models.DateField()
    as_of = models.DateTimeField(help_text=_('Counted up to this moment (a period still running says "so far").'))
    farm_name = models.CharField(max_length=200)
    owner_name = models.CharField(max_length=200, blank=True, default='')
    place = models.CharField(max_length=200, blank=True, default='')
    orders_count = models.PositiveIntegerField(default=0)
    gross_sales = models.DecimalField(max_digits=14, decimal_places=2, default=Decimal('0.00'))
    refunds = models.DecimalField(max_digits=14, decimal_places=2, default=Decimal('0.00'))
    total_sales = models.DecimalField(max_digits=14, decimal_places=2, default=Decimal('0.00'))
    products = models.JSONField(default=list, blank=True)
    created_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
                                   related_name='+')
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']
        indexes = [models.Index(fields=['seller', 'period_kind', 'period_start'])]

    def __str__(self):
        return f'{self.code} {self.farm_name} {self.period_label}'

    @property
    def period_label(self):
        if self.period_kind == self.Period.YEAR:
            return str(self.period_start.year)
        return self.period_start.strftime('%B %Y')
