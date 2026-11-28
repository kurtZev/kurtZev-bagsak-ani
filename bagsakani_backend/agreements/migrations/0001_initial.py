import django.db.models.deletion
import django.utils.timezone
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):

    initial = True

    dependencies = [
        ('sellers', '0013_encrypt_id_or_permit_number'),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name='SellerAgreement',
            fields=[
                ('id', models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name='ID')),
                ('version', models.CharField(help_text='e.g. 1.0, 1.1, 2.0', max_length=20, unique=True)),
                ('title', models.CharField(default='BagsakAni Seller Agreement', max_length=200)),
                ('effective_date', models.DateField(help_text='The date this version takes effect (Philippine time).')),
                ('content', models.TextField(help_text='Plain text. Lines starting with "## " are section headings.')),
                ('summary_of_changes', models.TextField(blank=True, default='')),
                ('requires_reacceptance', models.BooleanField(default=True, help_text='Material change: every seller must read and accept this version before selling again. Untick only for wording fixes that do not change any seller obligation.')),
                ('is_published', models.BooleanField(db_index=True, default=False)),
                ('published_at', models.DateTimeField(blank=True, null=True)),
                ('created_at', models.DateTimeField(auto_now_add=True)),
                ('updated_at', models.DateTimeField(auto_now=True)),
                ('created_by', models.ForeignKey(blank=True, null=True, on_delete=django.db.models.deletion.SET_NULL, related_name='+', to=settings.AUTH_USER_MODEL)),
            ],
            options={
                'verbose_name': 'Seller Agreement version',
                'verbose_name_plural': 'Seller Agreement versions',
                'ordering': ['-effective_date', '-id'],
            },
        ),
        migrations.CreateModel(
            name='SellerAgreementAcceptance',
            fields=[
                ('id', models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name='ID')),
                ('agreement_version', models.CharField(max_length=20)),
                ('agreement_title', models.CharField(max_length=200)),
                ('agreement_effective_date', models.DateField()),
                ('agreement_text', models.TextField()),
                ('agreement_text_sha256', models.CharField(max_length=64)),
                ('status', models.CharField(choices=[('ACCEPTED', 'Accepted')], default='ACCEPTED', max_length=20)),
                ('accepted_at', models.DateTimeField(db_index=True, default=django.utils.timezone.now)),
                ('accepted_at_manila', models.CharField(max_length=40)),
                ('ip_address', models.GenericIPAddressField(blank=True, null=True)),
                ('user_agent', models.CharField(blank=True, default='', max_length=300)),
                ('agreement', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, related_name='acceptances', to='agreements.selleragreement')),
                ('seller', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, related_name='agreement_acceptances', to='sellers.sellerprofile')),
                ('user', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, related_name='seller_agreement_acceptances', to=settings.AUTH_USER_MODEL)),
            ],
            options={
                'verbose_name': 'Seller Agreement acceptance',
                'verbose_name_plural': 'Seller Agreement acceptances',
                'ordering': ['-accepted_at'],
                'indexes': [models.Index(fields=['seller', '-accepted_at'], name='agree_acc_seller_idx')],
                'constraints': [models.UniqueConstraint(fields=('seller', 'agreement'), name='uniq_seller_agreement_acceptance')],
            },
        ),
    ]
