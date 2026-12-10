from urllib.parse import parse_qs
from channels.db import database_sync_to_async
from channels.middleware import BaseMiddleware
from django.contrib.auth import get_user_model
from django.contrib.auth.models import AnonymousUser
from rest_framework_simplejwt.tokens import AccessToken
from rest_framework_simplejwt.exceptions import InvalidToken, TokenError

from config.authentication import token_predates_revocation

User = get_user_model()


@database_sync_to_async
def get_user_from_token(token_string):
    """
    Validate the SimpleJWT access token and retrieve the active User object.
    """
    if not token_string:
        return AnonymousUser(), None
    try:
        validated_token = AccessToken(token_string)
        user_id = validated_token.get('user_id')
        if not user_id:
            return AnonymousUser(), None
        user = User.objects.get(id=user_id, is_active=True)
        if token_predates_revocation(user, validated_token):
            return AnonymousUser(), None
        # Still on the owner's temporary password: no chat until they choose their own.
        if user.must_change_password:
            return AnonymousUser(), None
        return user, validated_token.get('exp')
    except (InvalidToken, TokenError, User.DoesNotExist):
        return AnonymousUser(), None
    except Exception:
        return AnonymousUser(), None


class JWTAuthMiddleware(BaseMiddleware):
    """
    Channels middleware that extracts and validates a JWT token from:
    1. The query string: ?token=<jwt_access_token>
    2. Or the Authorization header: Bearer <jwt_access_token>
    and sets scope['user'].
    """
    async def __call__(self, scope, receive, send):
        token = None

        # 1. Check query parameters
        query_string = scope.get('query_string', b'').decode('utf-8')
        if query_string:
            query_params = parse_qs(query_string)
            token_list = query_params.get('token')
            if token_list and len(token_list) > 0:
                token = token_list[0]

        # 2. Check Authorization header if not found in query string
        if not token:
            headers = dict(scope.get('headers', []))
            auth_header = headers.get(b'authorization', b'').decode('utf-8')
            if auth_header.startswith('Bearer '):
                token = auth_header[7:].strip()

        # 3. Authenticate and attach user to scope
        # token_exp (a Unix timestamp) lets the consumer close the socket once
        # the token it was opened with expires; the app then reconnects with
        # a renewed one.
        if token:
            scope['user'], scope['token_exp'] = await get_user_from_token(token)
        else:
            scope['user'], scope['token_exp'] = AnonymousUser(), None

        return await super().__call__(scope, receive, send)


def JWTAuthMiddlewareStack(inner):
    """Helper function to wrap ASGI application with JWTAuthMiddleware."""
    return JWTAuthMiddleware(inner)
