"""
Units of sale. Listings and buyer needs both pick from this list, so a need
for "5 sako" can be compared with a listing sold by the sako. Converting
between units is only done where the commodity says how many kg one unit is
(Commodity.unit_kg); otherwise only the same unit matches.
"""

UNITS = {
    'kg': {'en': 'kilo', 'fil': 'kilo'},
    'sako': {'en': 'sack', 'fil': 'sako'},
    'kaing': {'en': 'basket (kaing)', 'fil': 'kaing'},
    'tali': {'en': 'bundle (tali)', 'fil': 'tali'},
    'piece': {'en': 'piece', 'fil': 'piraso'},
    'tray': {'en': 'tray (30 eggs)', 'fil': 'tray'},
    'dozen': {'en': 'dozen', 'fil': 'dosena'},
    'head': {'en': 'head (live animal)', 'fil': 'ulo'},
    'banyera': {'en': 'tub (banyera)', 'fil': 'banyera'},
    'crate': {'en': 'crate', 'fil': 'kahon'},
    'liter': {'en': 'liter', 'fil': 'litro'},
}

UNIT_CHOICES = [(code, labels['en']) for code, labels in UNITS.items()]
