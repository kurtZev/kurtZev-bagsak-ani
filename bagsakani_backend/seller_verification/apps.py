from django.apps import AppConfig


class SellerVerificationConfig(AppConfig):
    default_auto_field = 'django.db.models.BigAutoField'
    name = 'seller_verification'
    verbose_name = 'Seller Identity Verification'

    def ready(self):
        from . import checks  # noqa: F401  (registers the system checks)
