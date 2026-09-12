from rest_framework_simplejwt.authentication import JWTAuthentication
from rest_framework_simplejwt.exceptions import InvalidToken, TokenError


class OptionalJWTAuthentication(JWTAuthentication):
    """
    Same as JWTAuthentication, except a present-but-stale (expired/invalid)
    access token never turns into a hard failure on its own.

    DRF runs authentication before permission checks, so plain
    JWTAuthentication raising on a stale token blocks the request before a
    view's own permission_classes get a say -- even on endpoints that
    explicitly document GET as public (e.g. the product and category list
    views use "Safe methods (GET) are public" permission classes). Access
    tokens only live a day, so any buyer opening the app after that sees a
    401 and an empty product list instead of the public listing, even though
    they were never required to be logged in to browse.

    Returning None here makes DRF treat the request as anonymous, exactly as
    if no token had been sent -- the view's permission_classes then decide
    normally. Endpoints that actually require authentication still reject
    the (now-anonymous) request with 401, so the Flutter client's existing
    refresh-and-retry flow is unaffected.
    """

    def authenticate(self, request):
        try:
            return super().authenticate(request)
        except (InvalidToken, TokenError):
            return None
