"""
Cross-process presence tracking for chat rooms.

Whether a user is "in" a conversation decides if a new message also fires a push
notification. That answer has to be the same for every worker: the WebSocket the
recipient is holding open may live in a different process than the one handling
the sender's request. Keys are therefore kept in the Django cache (Redis when
REDIS_URL is set) rather than in process memory.

Each key carries a TTL so a worker that dies without running disconnect() cannot
leave a user marked present forever. Connected consumers re-arm their key every
PRESENCE_REFRESH_SECONDS.
"""

from django.core.cache import cache

# How long a presence key survives without being refreshed.
PRESENCE_TTL_SECONDS = 60

# How often a connected consumer re-arms its key. Must be comfortably below the
# TTL so a slow heartbeat never makes an active user look absent.
PRESENCE_REFRESH_SECONDS = 20


def _key(conversation_id, user_id):
    return f'chat:presence:{conversation_id}:{user_id}'


def mark_present(conversation_id, user_id):
    """Mark a user as actively viewing a conversation (refreshes the TTL)."""
    cache.set(_key(conversation_id, user_id), True, PRESENCE_TTL_SECONDS)


def clear_presence(conversation_id, user_id):
    """Drop a user's presence key when they leave the conversation."""
    cache.delete(_key(conversation_id, user_id))


def is_present(conversation_id, user_id):
    """Return True if the user currently has a live socket on this conversation."""
    if user_id is None:
        return False
    return bool(cache.get(_key(conversation_id, user_id)))
