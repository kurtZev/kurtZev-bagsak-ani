from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ('notifications', '0007_notification_type_new_follower'),
    ]

    operations = [
        migrations.AddField(
            model_name='notificationpreference',
            name='language',
            field=models.CharField(
                choices=[('en', 'English'), ('fil', 'Filipino'), ('hil', 'Hiligaynon')],
                default='en',
                help_text='Language used for notification text',
                max_length=8,
            ),
        ),
    ]
