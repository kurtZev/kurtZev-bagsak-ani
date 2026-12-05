from django.apps import AppConfig


class AdminUiConfig(AppConfig):
    """
    BagsakAni look for the Django admin: theme, dashboard, status badges,
    Accept / Reject buttons and the confirmation dialog. Presentation only --
    no models, and every approve / reject still goes through each app's own
    admin views and services.
    """
    name = 'admin_ui'
    verbose_name = 'Admin UI'
