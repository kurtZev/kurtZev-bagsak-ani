"""
Seeds the cities and municipalities of Western Visayas (Region VI):
Aklan, Antique, Capiz, Guimaras, Iloilo. Negros Occidental moved to the
Negros Island Region in 2024, so it is not here.

Idempotent. New towns start closed (is_active=False) except the Iloilo 4th
District pilot towns (config.district4_boundaries), which open on first seed.
The super admin opens more towns in /ops/producers/towns/.
PSGC codes are left blank on purpose (not filled from memory).
"""
from django.core.management.base import BaseCommand

from config.district4_boundaries import ILOILO_4TH_DISTRICT_NAMES
from producers.models import Municipality

M, CC, HUC = Municipality.Kind.MUNICIPALITY, Municipality.Kind.COMPONENT_CITY, Municipality.Kind.HUC

WESTERN_VISAYAS = {
    'Aklan': [
        'Altavas', 'Balete', 'Banga', 'Batan', 'Buruanga', 'Ibajay', 'Kalibo', 'Lezo', 'Libacao',
        'Madalag', 'Makato', 'Malay', 'Malinao', 'Nabas', 'New Washington', 'Numancia', 'Tangalan',
    ],
    'Antique': [
        'Anini-y', 'Barbaza', 'Belison', 'Bugasong', 'Caluya', 'Culasi', 'Hamtic', 'Laua-an',
        'Libertad', 'Pandan', 'Patnongon', 'San Jose de Buenavista', 'San Remigio', 'Sebaste',
        'Sibalom', 'Tibiao', 'Tobias Fornier', 'Valderrama',
    ],
    'Capiz': [
        ('Roxas City', CC),
        'Cuartero', 'Dao', 'Dumalag', 'Dumarao', 'Ivisan', 'Jamindan', 'Ma-ayon', 'Mambusao', 'Panay',
        'Panitan', 'Pilar', 'Pontevedra', 'President Roxas', 'Sapian', 'Sigma', 'Tapaz',
    ],
    'Guimaras': ['Buenavista', 'Jordan', 'Nueva Valencia', 'San Lorenzo', 'Sibunag'],
    'Iloilo': [
        # Iloilo City is a highly urbanized city, listed under Iloilo for the app.
        ('Iloilo City', HUC), ('Passi City', CC),
        'Ajuy', 'Alimodian', 'Anilao', 'Badiangan', 'Balasan', 'Banate', 'Barotac Nuevo', 'Barotac Viejo',
        'Batad', 'Bingawan', 'Cabatuan', 'Calinog', 'Carles', 'Concepcion', 'Dingle', 'Dueñas', 'Dumangas',
        'Estancia', 'Guimbal', 'Igbaras', 'Janiuay', 'Lambunao', 'Leganes', 'Lemery', 'Leon', 'Maasin',
        'Miagao', 'Mina', 'New Lucena', 'Oton', 'Pavia', 'Pototan', 'San Dionisio', 'San Enrique',
        'San Joaquin', 'San Miguel', 'San Rafael', 'Santa Barbara', 'Sara', 'Tigbauan', 'Tubungan', 'Zarraga',
    ],
}


class Command(BaseCommand):
    help = 'Seed Western Visayas cities and municipalities (idempotent).'

    def handle(self, *args, **options):
        pilot = set(ILOILO_4TH_DISTRICT_NAMES)
        created = 0
        for province, towns in WESTERN_VISAYAS.items():
            for item in towns:
                name, kind = (item if isinstance(item, tuple) else (item, M))
                _, was_created = Municipality.objects.get_or_create(
                    name=name, province=province,
                    defaults={'kind': kind, 'region': 'Western Visayas',
                              'is_active': province == 'Iloilo' and name in pilot},
                )
                created += was_created
        total = sum(len(t) for t in WESTERN_VISAYAS.values())
        self.stdout.write(self.style.SUCCESS(f'{total} towns checked, {created} added.'))
