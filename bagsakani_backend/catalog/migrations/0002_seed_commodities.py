from django.db import migrations


def seed(apps, schema_editor):
    # Uses the live seed list through the historical model, field by field,
    # so a fresh database starts with the catalogue. Re-run
    # `manage.py seed_commodities` after editing seed_data.py.
    from catalog.seed_data import COMMODITIES

    # Frozen: the fields this model had at 0001. Later fields come from later migrations.
    SEEDED_FIELDS = (
        'sector', 'group', 'name_en', 'name_fil', 'default_unit', 'allowed_units', 'unit_kg',
        'shelf_life_hours', 'freshness_fact', 'sale_rule', 'needs_cold_chain', 'price_aliases',
        'picture', 'sort_order',
    )

    Commodity = apps.get_model('catalog', 'Commodity')
    by_code = {}
    for row in COMMODITIES:
        obj, _ = Commodity.objects.update_or_create(
            code=row['code'], defaults={f: row[f] for f in SEEDED_FIELDS},
        )
        by_code[obj.code] = obj
    for row in COMMODITIES:
        by_code[row['code']].substitutes.set([by_code[s] for s in row['substitutes'] if s in by_code])


class Migration(migrations.Migration):
    dependencies = [('catalog', '0001_initial')]
    operations = [migrations.RunPython(seed, migrations.RunPython.noop)]
