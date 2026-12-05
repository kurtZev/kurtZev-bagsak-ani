from django.db import migrations, models


def backfill_completed_at(apps, schema_editor):
    """Existing completed orders: the last update is the best record of completion."""
    Order = apps.get_model('orders', 'Order')
    for order in Order.objects.filter(status='COMPLETED', completed_at__isnull=True).only('pk', 'updated_at'):
        Order.objects.filter(pk=order.pk).update(completed_at=order.updated_at)


class Migration(migrations.Migration):

    dependencies = [
        ('orders', '0005_meetup_location'),
    ]

    operations = [
        migrations.AddField(
            model_name='order',
            name='completed_at',
            field=models.DateTimeField(blank=True, db_index=True, null=True),
        ),
        migrations.RunPython(backfill_completed_at, migrations.RunPython.noop),
    ]
