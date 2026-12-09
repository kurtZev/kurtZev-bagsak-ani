from django.apps import AppConfig


class MatchingConfig(AppConfig):
    name = 'matching'
    verbose_name = 'Matching (buyer needs and farmer offers)'

    def ready(self):
        from . import signals  # noqa: F401
