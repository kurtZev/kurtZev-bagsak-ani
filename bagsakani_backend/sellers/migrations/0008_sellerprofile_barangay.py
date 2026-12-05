from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ('sellers', '0007_alter_sellerprofile_verification_document'),
    ]

    operations = [
        migrations.AddField(
            model_name='sellerprofile',
            name='barangay',
            field=models.CharField(blank=True, default='', max_length=255),
        ),
    ]
