"""
Reference prices from the Department of Agriculture and the PSA.

Prices are stored exactly as published, one row per report line. Nothing is
estimated or filled in: a missing day is missing, and the API reports the date
of the data it shows. See prices/README.md.
"""
from django.conf import settings
from django.db import models


class Source(models.TextChoices):
    DA_R6 = 'DA_R6', 'DA Western Visayas Daily Price Index'
    DA_NATIONAL = 'DA_NATIONAL', 'DA Daily Price Index (NCR markets)'
    PSA_FARMGATE = 'PSA_FARMGATE', 'PSA OpenSTAT farmgate prices'
    MARKETPLACE = 'MARKETPLACE', 'BagsakAni completed sales'


class PriceObservation(models.Model):
    commodity = models.ForeignKey(
        'catalog.Commodity', on_delete=models.SET_NULL, null=True, blank=True, related_name='price_observations',
    )
    raw_name = models.CharField(max_length=300, help_text='The line exactly as the report names it')
    date = models.DateField(db_index=True, help_text='Report date (first day of the month/quarter for PSA)')
    source = models.CharField(max_length=14, choices=Source.choices, db_index=True)
    market = models.CharField(max_length=120, blank=True, default='', help_text='Market, province or region covered')
    region = models.CharField(max_length=60, blank=True, default='')
    price_low = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    price_high = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    prevailing = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    unit = models.CharField(max_length=10, default='kg')
    source_url = models.URLField(max_length=500, blank=True, default='')
    fetched_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-date', 'source', 'raw_name']
        constraints = [
            models.UniqueConstraint(fields=['source', 'date', 'market', 'raw_name'], name='prices_one_row_per_report_line'),
        ]
        indexes = [models.Index(fields=['commodity', 'source', '-date'])]

    def __str__(self):
        return f'{self.source} {self.date} {self.raw_name}: {self.prevailing}'


class PriceCeiling(models.Model):
    """A legal maximum entered by staff: SRP / MSRP, or a price freeze in a declared calamity."""

    class Kind(models.TextChoices):
        SRP = 'SRP', 'Suggested retail price'
        MSRP = 'MSRP', 'Maximum suggested retail price'
        PRICE_FREEZE = 'PRICE_FREEZE', 'Price freeze (state of calamity)'

    commodity = models.ForeignKey('catalog.Commodity', on_delete=models.CASCADE, related_name='price_ceilings')
    kind = models.CharField(max_length=12, choices=Kind.choices)
    max_price = models.DecimalField(max_digits=10, decimal_places=2)
    unit = models.CharField(max_length=10, default='kg')
    area = models.CharField(max_length=120, blank=True, default='', help_text='Province or town; blank = everywhere')
    valid_from = models.DateField()
    valid_to = models.DateField(null=True, blank=True, help_text='Blank = until lifted')
    source_note = models.CharField(max_length=300, help_text='e.g. DA Memorandum Order No. / LGU declaration')
    created_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name='+')
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-valid_from']

    def __str__(self):
        return f'{self.get_kind_display()} {self.commodity}: {self.max_price}/{self.unit}'


class FetchRun(models.Model):
    source = models.CharField(max_length=14, choices=Source.choices, db_index=True)
    started_at = models.DateTimeField(auto_now_add=True, db_index=True)
    finished_at = models.DateTimeField(null=True, blank=True)
    ok = models.BooleanField(default=False)
    report_date = models.DateField(null=True, blank=True)
    source_url = models.URLField(max_length=500, blank=True, default='')
    rows = models.PositiveIntegerField(default=0)
    matched = models.PositiveIntegerField(default=0)
    message = models.TextField(blank=True, default='')

    class Meta:
        ordering = ['-started_at']

    def __str__(self):
        return f"{self.source} {self.started_at:%Y-%m-%d %H:%M} {'OK' if self.ok else 'FAILED'}"
