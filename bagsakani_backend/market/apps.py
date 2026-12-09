from django.apps import AppConfig


class MarketConfig(AppConfig):
    name = 'market'
    verbose_name = 'Market rules (commission, buyer types, ledger)'

    def ready(self):
        from . import signals  # noqa: F401
