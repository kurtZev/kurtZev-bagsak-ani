"""
The standard catalogue: one fixed list of commodities for crops, fisheries and
livestock. Listings, buyer needs, DA prices and matching all point at a
Commodity, never at free text, so "kamatis", "Tomato" and "tomatoes" are the
same thing everywhere.
"""
from django.db import models

from .units import UNIT_CHOICES


class Commodity(models.Model):

    class Sector(models.TextChoices):
        CROPS = 'CROPS', 'Crops'
        FISHERIES = 'FISHERIES', 'Fish and seafood'
        LIVESTOCK = 'LIVESTOCK', 'Livestock and poultry'

    class FreshnessFact(models.TextChoices):
        # What the listing must state so a buyer can judge freshness.
        HARVEST_DATE = 'HARVEST_DATE', 'Harvest date'
        CATCH_TIME = 'CATCH_TIME', 'Catch time'
        LIVE_ANIMAL = 'LIVE_ANIMAL', 'Live animal (weight and age)'
        PRODUCED_DATE = 'PRODUCED_DATE', 'Date produced (eggs, dried, processed)'

    class SaleRule(models.TextChoices):
        OPEN = 'OPEN', 'Any verified producer'
        LIVE_ONLY = 'LIVE_ONLY', 'Live animals only (needs vet/shipping papers to move between towns)'
        ACCREDITED_ONLY = 'ACCREDITED_ONLY', 'Meat: only from an NMIS-accredited slaughterhouse'

    code = models.SlugField(max_length=64, unique=True)
    sector = models.CharField(max_length=10, choices=Sector.choices, db_index=True)
    group = models.CharField(max_length=40, db_index=True, help_text='e.g. vegetables, fruits, fish, poultry')
    name_en = models.CharField(max_length=120)
    name_fil = models.CharField(max_length=120, blank=True, default='')
    # Hiligaynon / Kinaray-a names stay blank until a native speaker confirms them.
    name_hil = models.CharField(max_length=120, blank=True, default='')
    name_krj = models.CharField(max_length=120, blank=True, default='')
    default_unit = models.CharField(max_length=10, choices=UNIT_CHOICES, default='kg')
    allowed_units = models.JSONField(default=list, blank=True)
    # {"sako": 50} = one sako is 50 kg. Only listed units convert.
    unit_kg = models.JSONField(default=dict, blank=True)
    # How long a listing stays up after harvest/catch before it expires.
    shelf_life_hours = models.PositiveIntegerField(default=72)
    freshness_fact = models.CharField(max_length=16, choices=FreshnessFact.choices, default=FreshnessFact.HARVEST_DATE)
    sale_rule = models.CharField(max_length=16, choices=SaleRule.choices, default=SaleRule.OPEN)
    # Needs a cold box on delivery (fish, seafood).
    needs_cold_chain = models.BooleanField(default=False)
    # A buyer may allow these instead (e.g. any leafy green).
    substitutes = models.ManyToManyField('self', symmetrical=False, blank=True)
    # Names used for this commodity in DA / PSA price reports, for price matching.
    price_aliases = models.JSONField(default=list, blank=True)
    # Asset key for the picture shown to people who cannot read (no emoji).
    picture = models.CharField(max_length=120, blank=True, default='')
    is_active = models.BooleanField(default=True, db_index=True)
    sort_order = models.PositiveIntegerField(default=0)

    class Meta:
        ordering = ['sector', 'group', 'sort_order', 'name_en']
        verbose_name_plural = 'Commodities'

    def __str__(self):
        return self.name_en

    def units(self):
        return self.allowed_units or [self.default_unit]

    def to_kg(self, quantity, unit):
        """kg for `quantity` of `unit`, or None when the unit has no known weight."""
        if unit == 'kg':
            return quantity
        per = self.unit_kg.get(unit)
        return None if per is None else quantity * type(quantity)(str(per))
