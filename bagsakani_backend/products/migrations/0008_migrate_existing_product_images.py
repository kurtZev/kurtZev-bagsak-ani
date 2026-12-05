from django.db import migrations


def create_primary_images(apps, schema_editor):
    Product = apps.get_model('products', 'Product')
    ProductImage = apps.get_model('products', 'ProductImage')

    ProductImage.objects.bulk_create([
        ProductImage(product=product, image=product.image.name, is_primary=True, display_order=0)
        for product in Product.objects.exclude(image='').exclude(image__isnull=True)
    ])


def remove_migrated_images(apps, schema_editor):
    ProductImage = apps.get_model('products', 'ProductImage')
    ProductImage.objects.filter(is_primary=True, display_order=0).delete()


class Migration(migrations.Migration):

    dependencies = [
        ('products', '0007_productimage'),
    ]

    operations = [
        migrations.RunPython(create_primary_images, remove_migrated_images),
    ]
