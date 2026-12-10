"""
"Choose your own password" for an account the owner gave a temporary one
(User.must_change_password, set by bootstrap_site from the
BAGSAKANI_SUPERADMIN_PASSWORD secret).

While the flag is on, the temporary password only opens the way to changing
it:

* Admin and the office portals (session sign-in): every page except
  "Change password", its done page, log out and the admin's translations
  script redirects to /admin/password_change/ with a message
  (PasswordChangeRequiredMiddleware).
* API (app sign-in, JWT or session): 403 ``password_change_required``
  (config.authentication) except sign-in, token refresh and password
  endpoints under /api/auth/, reading the signed-in account (GET
  /api/users/me/, which carries the flag) and removing the device's push
  token on log out.
* Live chat sockets: treated as signed out (chat.middleware).

The flag is cleared where the person chooses a password: the admin's
Change password and the office portal's set-password link (the forms
below), the API password change and both password-reset flows
(accounts.serializers). Accounts without the flag (every buyer and farmer)
are never affected.
"""
from django.contrib import messages
from django.contrib.auth.forms import PasswordChangeForm, SetPasswordForm
from django.shortcuts import redirect
from django.urls import reverse
from rest_framework import status
from rest_framework.exceptions import APIException

MESSAGE = 'Choose your own password to continue. The temporary one stops working once you change it.'
API_CODE = 'password_change_required'

# Session pages that send a flagged user to the admin's Change password.
_GUARDED_PAGES = ('/admin/', '/mao/', '/ops/')

# The admin pages a flagged user may still open (URL names in the admin).
_ADMIN_ALLOWED = ('admin:password_change', 'admin:password_change_done', 'admin:logout', 'admin:jsi18n')

# Office portal pages a flagged user may still open.
_PORTAL_ALLOWED = ('producers_portal:logout',)

_SAFE_METHODS = ('GET', 'HEAD', 'OPTIONS')


def must_change(user):
    return bool(user is not None and getattr(user, 'is_authenticated', False)
                and getattr(user, 'must_change_password', False))


def api_request_allowed(path, method):
    """What a flagged account may still do through the API."""
    if path.startswith('/api/auth/'):
        # Sign-in, refresh, password change and reset. Not the phone check:
        # it changes the account.
        return not path.startswith('/api/auth/firebase/phone/')
    if path == '/api/users/me/':
        return method in _SAFE_METHODS
    if path == '/api/notifications/device-token/':
        return method == 'DELETE'  # the app's log out
    return False


class PasswordChangeRequired(APIException):
    status_code = status.HTTP_403_FORBIDDEN
    default_code = API_CODE

    def __init__(self):
        super().__init__()
        self.detail = {
            'detail': MESSAGE,
            'code': API_CODE,
            'error_code': API_CODE.upper(),
        }


def check_api_request(request, user):
    """Raises PasswordChangeRequired when ``user`` must first choose a password."""
    if must_change(user) and not api_request_allowed(request.path_info, request.method):
        raise PasswordChangeRequired()


class PasswordChangeRequiredMiddleware:
    """After AuthenticationMiddleware and MessageMiddleware."""

    def __init__(self, get_response):
        self.get_response = get_response
        self._allowed = None

    def _allowed_paths(self):
        if self._allowed is None:
            self._allowed = {reverse(name) for name in _ADMIN_ALLOWED + _PORTAL_ALLOWED}
        return self._allowed

    def __call__(self, request):
        path = request.path_info
        if path.startswith(_GUARDED_PAGES) and path not in self._allowed_paths() \
                and must_change(getattr(request, 'user', None)):
            messages.warning(request, MESSAGE)
            return redirect('admin:password_change')
        return self.get_response(request)


class _ClearsFlag:
    def save(self, commit=True):
        self.user.must_change_password = False
        return super().save(commit)


class OwnPasswordChangeForm(_ClearsFlag, PasswordChangeForm):
    """The admin's Change password (admin.site.password_change_form)."""


class OwnSetPasswordForm(_ClearsFlag, SetPasswordForm):
    """The office portal's set-password link."""
