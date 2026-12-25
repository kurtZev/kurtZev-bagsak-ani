from django.db import migrations


def sync_groups_and_categories(apps, schema_editor):
    from catalog.seed_data import COMMODITIES

    Commodity = apps.get_model('catalog', 'Commodity')
    for row in COMMODITIES:
        Commodity.objects.filter(code=row['code']).update(group=row['group'])

    Category = apps.get_model('products', 'Category')
    renames = {
        'Vegetables': 'Vegetables, Spices & Root Crops',
        'Live Animals': 'Live Poultry & Livestock',
    }
    for old_name, new_name in renames.items():
        if not Category.objects.filter(name=new_name).exists():
            Category.objects.filter(name=old_name).update(name=new_name)

    for name, desc in (
        ('Vegetables, Spices & Root Crops', 'Lowland & highland vegetables, leafy greens, herbs, spices & root crops'),
        ('Fruits', 'Fresh tropical and orchard fruits'),
        ('Rice, Grains & Farm Crops', 'Palay, milled/special rice, corn, beans, coffee, cacao & honey'),
        ('Fish & Seafood', 'Fresh fish, shellfish, dried/smoked fish & seaweed'),
        ('Live Poultry & Livestock', 'Live chickens, ducks, pigs, goats, cattle & carabaos'),
        ('Fresh Meat & Dressed Poultry', 'NMIS-accredited dressed chicken, pork, beef & carabeef cuts'),
        ('Eggs & Dairy', 'Chicken, native, duck, quail, salted eggs & dairy'),
    ):
        Category.objects.get_or_create(name=name, defaults={'description': desc, 'is_active': True})


class Migration(migrations.Migration):
    dependencies = [
        ('catalog', '0005_comprehensive_commodities'),
        ('products', '0001_initial'),
    ]
    operations = [migrations.RunPython(sync_groups_and_categories, migrations.RunPython.noop)]
