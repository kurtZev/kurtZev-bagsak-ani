from django.apps import AppConfig
from django.core.checks import Warning, register


class ChatConfig(AppConfig):
    default_auto_field = 'django.db.models.BigAutoField'
    name = 'chat'
    verbose_name = 'Chat & Messaging'

    def ready(self):
        register(check_shared_backends, 'chat', deploy=True)


def check_shared_backends(app_configs, **kwargs):
    """
    Real-time chat needs a channel layer and a cache that every worker shares.

    The in-memory fallbacks are per-process: with more than one worker, a message
    never reaches the recipient's socket (it is still persisted, so it appears on
    refresh) and presence checks misfire, producing pushes for users who are
    already reading the conversation. Surfaced as a deploy check so this cannot
    reach production unnoticed.
    """
    from django.conf import settings

    errors = []
    channel_backend = settings.CHANNEL_LAYERS.get('default', {}).get('BACKEND', '')
    cache_backend = settings.CACHES.get('default', {}).get('BACKEND', '')

    if 'InMemoryChannelLayer' in channel_backend:
        errors.append(Warning(
            'CHANNEL_LAYERS uses InMemoryChannelLayer, which is not shared between workers.',
            hint='Set REDIS_URL so the channel layer uses channels_redis. Real-time chat '
                 'delivery breaks under any multi-process deployment without it.',
            id='chat.W001',
        ))

    if 'locmem' in cache_backend:
        errors.append(Warning(
            'CACHES uses LocMemCache, so chat presence is not shared between workers.',
            hint='Set REDIS_URL so the cache uses RedisCache. Without it, push notifications '
                 'are sent to users who are already viewing the conversation.',
            id='chat.W002',
        ))

    return errors
