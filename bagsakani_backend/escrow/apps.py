from django.apps import AppConfig


class EscrowConfig(AppConfig):
    name = 'escrow'
    verbose_name = 'Payments held by BagsakAni'

    def ready(self):
        from . import signals  # noqa: F401
