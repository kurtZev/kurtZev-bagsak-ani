"""
Who may touch BagsakAni's money (owner 2026-12-10).

BagsakAni and SmartPath Tech are different owners. SmartPath staff help run
BagsakAni through the "SmartPath support" group: they can look at
everything in Admin and help with farmers, buyers, products and orders, but
they never move or settle money and never change who has which rights.

The one exception (owner 2026-12-10): SmartPath support confirms or rejects
the farmers' SmartPath Delivery subscription payments, which go to
SmartPath's own account (can_confirm_payment); BagsakAni staff only look at
those.

Money here means: confirming or rejecting a payment, refunds and disputes,
releasing escrow, statements and payouts, deposits, subscriptions and seats,
fees and the account buyers pay into, and the Seller Agreement.

A super admin (Django superuser) is never "support", whatever groups the
account is in, so the owners can never lock themselves out.
"""
from rest_framework.permissions import SAFE_METHODS

SUPPORT_GROUP = 'SmartPath support'


def is_support(user):
    if not getattr(user, 'is_authenticated', False) or user.is_superuser:
        return False
    return user.groups.filter(name=SUPPORT_GROUP).exists()


def can_handle_money(user):
    """BagsakAni's own admins: staff or ADMIN role, and not SmartPath support."""
    if not getattr(user, 'is_authenticated', False):
        return False
    if user.is_superuser:
        return True
    return bool(getattr(user, 'is_admin_user', False)) and not is_support(user)


def is_smartpath_seat_payment(payment):
    """A SmartPath Delivery subscription payment sent to SmartPath's own account."""
    return (getattr(payment, 'purpose', '') == 'SEAT'
            and (getattr(payment, 'details', None) or {}).get('paid_to') == 'smartpath')


def can_confirm_payment(user, payment):
    """
    Who may confirm a pay-to-account payment or send its receipt back
    (owner 2026-12-10). SmartPath support has exactly one money right: the
    farmers' SmartPath Delivery subscription payments made to SmartPath's own
    account. BagsakAni's payment staff confirm everything else and only look
    at those. A super admin may do either.
    """
    if not getattr(user, 'is_authenticated', False):
        return False
    if user.is_superuser:
        return True
    if is_smartpath_seat_payment(payment):
        return is_support(user)
    return can_handle_money(user)


def refuse_money_write(request):
    """For staff APIs: True when this request writes money and the user may not."""
    return request.method not in SAFE_METHODS and not can_handle_money(request.user)


SUPPORT_SAYS = 'SmartPath support can look but not move money. Ask a BagsakAni admin.'


class MoneyAdminMixin:
    """
    Put first in the bases of every ModelAdmin that holds money. SmartPath
    support may open the pages (with view permission) but cannot add, change
    or delete rows, and sees no actions except exports.
    """

    def _support(self, request):
        return is_support(request.user)

    def has_add_permission(self, request, *args, **kwargs):
        return False if self._support(request) else super().has_add_permission(request, *args, **kwargs)

    def has_change_permission(self, request, obj=None):
        return False if self._support(request) else super().has_change_permission(request, obj)

    def has_delete_permission(self, request, obj=None):
        return False if self._support(request) else super().has_delete_permission(request, obj)

    def get_actions(self, request):
        actions = super().get_actions(request)
        if self._support(request):
            actions = {name: a for name, a in actions.items() if name.startswith('export')}
        return actions


class LedgerAdminMixin:
    """Money records are never deleted or typed over, by anyone (the owner
    included): money moves only through the admin actions and services, which
    log who did it; a mistake is corrected by a new entry, so the trail always
    adds up. Only the fields in `ledger_editable` (a staff note) stay editable;
    `ledger_editable = None` keeps the admin's own readonly_fields."""

    ledger_editable = ('note', 'staff_note')

    def has_delete_permission(self, request, obj=None):
        return False

    def has_add_permission(self, request, *args):
        return False

    def get_readonly_fields(self, request, obj=None):
        if self.ledger_editable is None:
            return super().get_readonly_fields(request, obj)
        names = [f.name for f in self.model._meta.fields if f.name not in self.ledger_editable]
        extra = [f for f in super().get_readonly_fields(request, obj) if f not in names]
        return names + extra

    def get_actions(self, request):
        actions = super().get_actions(request)
        actions.pop('delete_selected', None)
        return actions
