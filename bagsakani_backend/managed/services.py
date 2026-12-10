"""
Managed by SmartPath: who may act, the monthly fee, and act_for().

act_for() is the only way staff change a farm's store. It checks, in order:
the service is switched on, the staff member may manage stores, the farm
hired us (consent on, not paused, month paid), the route is on the plan's
list, the save is not stale, the Post for me allowance, and whether the farmer
must say OK first. Then it replays the request through the farmer's own API
view as him, logs it with the staff name and before -> after, and tells him.
"""
import contextvars
import json
from datetime import date, timedelta
from decimal import Decimal

from django.db import IntegrityError, transaction
from django.db.models import F
from django.urls import Resolver404, resolve
from django.utils import timezone
from django.utils.dateparse import parse_datetime

from . import rules
from .models import (ManagedAccess, ManagedAction, ManagedApproval, ManagedStore, ManagedStoreCharge,
                     ManagedSubmission, ManagedSubmissionPhoto, Plan)

CONSENT_VERSION = '2026-12-10'

# Set while a request is replayed for a manager: (staff user, seller).
ACTING = contextvars.ContextVar('managed_acting', default=None)


class ManagedDenied(Exception):
    def __init__(self, message, status=403, code='refused'):
        super().__init__(message)
        self.message = message
        self.status = status
        self.code = code


# ---------------------------------------------------------------------------
# Switches and people
# ---------------------------------------------------------------------------

def enabled():
    from market.models import MarketSettings

    return bool(MarketSettings.get().managed_service_enabled)


def fee(plan):
    from market.models import MarketSettings

    cfg = MarketSettings.get()
    return Decimal(cfg.managed_run_fee if plan == Plan.RUN else cfg.managed_post_fee)


def can_manage(user):
    """SmartPath support (or staff given the permission) and the owners."""
    if not (getattr(user, 'is_authenticated', False) and user.is_active and user.is_staff):
        return False
    return user.is_superuser or user.has_perm('managed.managed_store_manager')


def staff_name(user):
    return (getattr(user, 'name', '') or user.get_full_name() or user.email.split('@')[0])[:120]


def month_start(d=None):
    d = d or timezone.localdate()
    return date(d.year, d.month, 1)


# ---------------------------------------------------------------------------
# The farmer's side: start, pay, pause, stop
# ---------------------------------------------------------------------------

def store_of(seller):
    return ManagedStore.objects.filter(seller=seller).first()


def current_charge(seller, today=None):
    """This month's fee row, made when the store is on (and not stopped before this month)."""
    store = store_of(seller)
    month = month_start(today)
    charge = ManagedStoreCharge.objects.filter(seller=seller, month=month).first()
    if charge is not None or store is None or not store.consent_on:
        return charge
    if store.stop_at_month_end and store.updated_at.date() < month:
        return None  # stopped last month: no new month
    try:
        with transaction.atomic():
            return ManagedStoreCharge.objects.create(seller=seller, month=month, plan=store.plan,
                                                     amount=fee(store.plan))
    except IntegrityError:
        return ManagedStoreCharge.objects.get(seller=seller, month=month)


def start(seller, plan, consent):
    if not enabled():
        raise ManagedDenied('Managed by SmartPath is not offered right now.')
    if plan not in Plan.values:
        raise ManagedDenied('Choose Post for me or Run my store.', status=400)
    if consent is not True:
        raise ManagedDenied('Tick the box to let SmartPath manage your store.', status=400)
    now = timezone.now()
    store, made = ManagedStore.objects.get_or_create(seller=seller, defaults={'plan': plan})
    paid_now = ManagedStoreCharge.objects.filter(
        seller=seller, month=month_start(), status__in=[ManagedStoreCharge.Status.PAID,
                                                        ManagedStoreCharge.Status.WAIVED]).exists()
    if not made and store.plan != plan and paid_now:
        raise ManagedDenied('This month is already paid. You can change the plan next month.', status=400)
    store.plan = plan
    store.consent_on = True
    store.consent_at = now
    store.consent_version = CONSENT_VERSION
    store.paused_at = None
    store.stop_at_month_end = False
    store.save()
    charge = current_charge(seller)
    if charge is not None and charge.status == ManagedStoreCharge.Status.OWED and charge.plan != plan:
        charge.plan = plan
        charge.amount = fee(plan)
        charge.save(update_fields=['plan', 'amount'])
    return store


def pause(seller):
    """Pause SmartPath: staff lose access at once. The paid month is kept."""
    store = store_of(seller)
    if store is None:
        raise ManagedDenied('You have not started Managed by SmartPath.', status=400)
    store.consent_on = False
    store.paused_at = timezone.now()
    store.save(update_fields=['consent_on', 'paused_at', 'updated_at'])
    return store


def resume(seller):
    store = store_of(seller)
    if store is None:
        raise ManagedDenied('You have not started Managed by SmartPath.', status=400)
    return start(seller, store.plan, True)


def stop(seller):
    """Cancel anytime: the paid month runs to its end, no new month after."""
    store = store_of(seller)
    if store is None:
        raise ManagedDenied('You have not started Managed by SmartPath.', status=400)
    store.stop_at_month_end = True
    store.save(update_fields=['stop_at_month_end', 'updated_at'])
    return store


def status_json(seller):
    from escrow import services as escrow_services
    from escrow.models import Payment
    from market.models import MarketSettings

    store = store_of(seller)
    charge = current_charge(seller) if store else None
    pending = escrow_services._pending_payment(seller=seller, purpose=Payment.Purpose.MANAGED) if store else None
    return {
        'enabled': enabled(),
        'plans': [{'code': Plan.POST, 'name': 'Post for me', 'fee': str(fee(Plan.POST)),
                   'monthly_changes': MarketSettings.get().managed_post_monthly_changes},
                  {'code': Plan.RUN, 'name': 'Run my store', 'fee': str(fee(Plan.RUN)), 'monthly_changes': None}],
        'consent_version': CONSENT_VERSION,
        'store': None if store is None else {
            'plan': store.plan, 'plan_name': store.get_plan_display(), 'consent_on': store.consent_on,
            'paused': store.paused_at is not None and not store.consent_on,
            'stop_at_month_end': store.stop_at_month_end,
            'manager': staff_name(store.manager) if store.manager else '',
            'active': active_store(seller) is not None,
        },
        'charge': None if charge is None else {
            'month': str(charge.month), 'plan': charge.plan, 'amount': str(charge.amount), 'status': charge.status},
        'payment_id': pending.pk if pending else None,
        'pending_approvals': ManagedApproval.objects.filter(
            seller=seller, status=ManagedApproval.Status.PENDING).count(),
    }


# ---------------------------------------------------------------------------
# Access: only farms that hired us, while paid and consent is on
# ---------------------------------------------------------------------------

def active_store(seller, today=None):
    """The store when SmartPath may work on it now, else None."""
    if not enabled():
        return None
    store = store_of(seller)
    if store is None or not store.consent_on:
        return None
    charge = current_charge(seller, today)
    if charge is None or charge.status not in (ManagedStoreCharge.Status.PAID, ManagedStoreCharge.Status.WAIVED):
        return None
    return store


def check_access(user, seller):
    if not enabled():
        raise ManagedDenied('Managed by SmartPath is switched off in BagsakAni.', code='off')
    if not can_manage(user):
        raise ManagedDenied('Only SmartPath managers can work on managed stores.', code='not_manager')
    store = store_of(seller)
    if store is None:
        raise ManagedDenied('This farm has not hired Managed by SmartPath.', code='not_hired')
    if not store.consent_on:
        raise ManagedDenied('The farmer paused Managed by SmartPath. Ask him to turn it back on.', code='paused')
    if active_store(seller) is None:
        raise ManagedDenied("This month's fee is not paid yet.", code='unpaid')
    return store


def log_access(user, seller, what=''):
    now = timezone.now()
    day = timezone.localdate()
    updated = ManagedAccess.objects.filter(seller=seller, actor=user, day=day).update(
        last_at=now, count=F('count') + 1, what=what[:255])
    if not updated:
        try:
            with transaction.atomic():
                ManagedAccess.objects.create(seller=seller, actor=user, actor_name=staff_name(user), day=day,
                                             first_at=now, last_at=now, what=what[:255])
        except IntegrityError:
            ManagedAccess.objects.filter(seller=seller, actor=user, day=day).update(
                last_at=now, count=F('count') + 1, what=what[:255])


# ---------------------------------------------------------------------------
# Acting for the farmer
# ---------------------------------------------------------------------------

class Result:
    def __init__(self, status, data, approval=None):
        self.status = status
        self.data = data
        self.approval = approval

    def json(self):
        out = {'status': self.status, 'data': self.data}
        if self.approval is not None:
            out['approval'] = approval_json(self.approval)
        return out


def _route(path):
    clean = (path or '').split('?', 1)[0]
    if not clean.startswith('/api/'):
        raise ManagedDenied('That is not part of the farmer\'s store.', status=400)
    try:
        return clean, resolve(clean)
    except Resolver404:
        raise ManagedDenied('That page does not exist.', status=404)


def _replay(user, method, path, data=None, files=None, host='testserver'):
    """Calls the farmer's own API view as him (same permissions, serializers, rules)."""
    from rest_framework.test import APIRequestFactory, force_authenticate

    clean, match = _route(path)
    factory = APIRequestFactory(SERVER_NAME=host.split(':')[0], HTTP_HOST=host)
    if method in rules.READ:
        request = factory.get(clean, data or {})
    elif files:
        request = getattr(factory, method.lower())(clean, {**(data or {}), **files}, format='multipart')
    else:
        request = getattr(factory, method.lower())(clean, json.dumps(data or {}), content_type='application/json')
    force_authenticate(request, user=user)
    request.resolver_match = match
    response = match.func(request, *match.args, **match.kwargs)
    if hasattr(response, 'render'):
        response.render()
    body = getattr(response, 'data', None)
    return response.status_code, body


def _snapshot(url_name, kwargs, seller, data=None):
    """The fields the farmer cares about, to show before -> after."""
    from products.models import Product

    if url_name in ('product_detail', 'activate_bagsak_presyo'):
        p = Product.objects.filter(pk=kwargs.get('id'), seller=seller).first()
        if p:
            return {'name': p.name, 'price': str(p.price), 'quantity': f'{p.quantity:g}', 'unit': p.unit,
                    'is_available': p.is_available, 'updated_at': p.updated_at.isoformat()}
    if url_name == 'farm-stock':
        p = Product.objects.filter(pk=kwargs.get('product_id'), seller=seller).first()
        if p:
            return {'name': p.name, 'quantity': f'{rules._stock_of(p, (data or {}).get("variant_id")):g}',
                    'unit': p.unit, 'updated_at': p.updated_at.isoformat()}
    if url_name in ('seller_order_status_update', 'seller_order_item_weigh'):
        o = rules._order(seller, kwargs.get('id'))
        if o:
            return {'order': o.order_number, 'status': o.status}
    return {}


def _summary(url_name, method, data, before, after, body):
    name = before.get('name') or after.get('name') or (body.get('name') if isinstance(body, dict) else '') or ''
    if url_name == 'products_mine':
        b = body if isinstance(body, dict) else {}
        return f"Added {b.get('name') or data.get('name')} at P{b.get('price') or data.get('price')}"
    if url_name == 'product_detail':
        changes = [f'{k} {before.get(k)} -> {after.get(k)}' for k in ('price', 'quantity', 'is_available', 'name')
                   if k in before and before.get(k) != after.get(k)]
        return f"Changed {name}: {', '.join(changes) or 'details'}"
    if url_name == 'farm-stock':
        return f"Stock of {name}: {before.get('quantity')} -> {after.get('quantity')} {before.get('unit', '')}"
    if url_name == 'activate_bagsak_presyo':
        return f'Started a Bagsak Presyo promo on {name}'
    if url_name == 'seller_order_status_update':
        return f"Order {before.get('order')}: {before.get('status')} -> {after.get('status')}"
    if url_name == 'seller_order_item_weigh':
        return f"Weighed an item of order {before.get('order')}"
    if url_name == 'message_list_create':
        return 'Answered a buyer message'
    if url_name == 'delivery_my_link':
        return 'Opened the Delivery website for the farm'
    return f'{method} {url_name}'


def _monthly_count(seller):
    start_dt = timezone.make_aware(timezone.datetime.combine(month_start(), timezone.datetime.min.time()))
    return ManagedAction.objects.filter(seller=seller, created_at__gte=start_dt, kind__in=rules.COUNTED,
                                        status_code__lt=300).count()


def act_for(user, seller, method, path, data=None, expected_updated_at=None, photo_ids=None,
            host='testserver'):
    """A manager does one thing in the farmer's store. Returns a Result."""
    from market.models import MarketSettings

    method = (method or 'GET').upper()
    data = data if isinstance(data, dict) else {}
    store = check_access(user, seller)
    clean, match = _route(path)
    url_name = match.url_name or ''
    log_access(user, seller, f'{method} {clean}')
    if not rules.allowed(url_name, method, store.plan):
        if rules.allowed(url_name, method, Plan.RUN):
            raise ManagedDenied('That is part of Run my store. This farm has Post for me.')
        raise ManagedDenied("SmartPath managers can't open this part of the farmer's account.")
    if method in rules.READ:
        token = ACTING.set((user, seller))
        try:
            status, body = _replay(seller.user, method, clean, data, host=host)
        finally:
            ACTING.reset(token)
        return Result(status, body)

    kind = rules.WRITE_KINDS.get(url_name, url_name)
    before = _snapshot(url_name, match.kwargs, seller, data)
    stale_check = url_name == 'product_detail' or (url_name == 'farm-stock' and data.get('action') == 'correct')
    if stale_check and before:
        seen = parse_datetime(expected_updated_at or '') if expected_updated_at else None
        if seen is None:
            raise ManagedDenied('Open the product again first (it needs the time you last saw it).', status=428,
                                code='need_updated_at')
        if seen != parse_datetime(before['updated_at']):
            raise ManagedDenied('The farmer changed this product since you opened it. Open it again; nothing was '
                                'saved.', status=409, code='stale')
    if store.plan == Plan.POST and kind in rules.COUNTED:
        limit = MarketSettings.get().managed_post_monthly_changes
        if _monthly_count(seller) >= limit:
            raise ManagedDenied(f'Post for me covers {limit} changes a month, and this month is used up. The '
                                'farmer can move to Run my store.', code='allowance')
    asks = rules.needs_approval(url_name, method, data, match.kwargs, seller)
    if asks is not None:
        approval = ManagedApproval.objects.create(
            seller=seller, actor=user, actor_name=staff_name(user), kind=asks[0], method=method, path=clean,
            data={**data, '_expected_updated_at': before.get('updated_at', '')}, photo_ids=list(photo_ids or []),
            summary=asks[1][:255])
        _tell(seller, 'SmartPath asks your OK', f'{asks[1]}. Open Managed by SmartPath to approve or decline.',
              f'managed-approval-{approval.pk}')
        return Result(202, {'detail': 'Sent to the farmer for his OK.'}, approval=approval)
    return _do(user, seller, method, clean, match, url_name, kind, data, before, photo_ids, host,
               approved=False)


def _files(seller, photo_ids):
    from django.core.files.uploadedfile import SimpleUploadedFile

    files = {}
    photos = ManagedSubmissionPhoto.objects.filter(pk__in=photo_ids or [], submission__seller=seller)
    for i, ph in enumerate(photos):
        with ph.image.open('rb') as f:
            content = f.read()
        upload = SimpleUploadedFile(ph.image.name.rsplit('/', 1)[-1], content, content_type='image/jpeg')
        files['image' if i == 0 else f'new_images_{i}'] = upload
    if 'image' in files:
        extra = [v for k, v in files.items() if k != 'image']
        files = {'image': files['image'], **({'new_images': extra} if extra else {})}
    return files


def _do(user, seller, method, clean, match, url_name, kind, data, before, photo_ids, host, approved):
    payload = {k: v for k, v in data.items() if not k.startswith('_')}
    token = ACTING.set((user, seller))
    try:
        status, body = _replay(seller.user, method, clean, payload, files=_files(seller, photo_ids), host=host)
    finally:
        ACTING.reset(token)
    kwargs = dict(match.kwargs)
    if url_name == 'products_mine' and isinstance(body, dict) and body.get('id'):
        kwargs = {'id': body['id']}
        after = _snapshot('product_detail', kwargs, seller)
    else:
        after = _snapshot(url_name, kwargs, seller, data)
    if status < 300:
        action = ManagedAction.objects.create(
            seller=seller, actor=user, actor_name=staff_name(user), kind=kind, method=method,
            route=url_name, path=clean, object_id=str(kwargs.get('id') or kwargs.get('product_id') or ''),
            summary=_summary(url_name, method, data, before, after, body)[:255],
            before={k: v for k, v in before.items() if k != 'updated_at'},
            after={k: v for k, v in after.items() if k != 'updated_at'},
            status_code=status, approved_by_seller=approved)
        if kind in ('product_changed', 'stock', 'order_status') and not approved:
            _tell(seller, 'SmartPath changed your store', f'{action.summary} (by {action.actor_name}).',
                  f'managed-action-{action.pk}')
    return Result(status, body)


def _tell(seller, title, message, event_id):
    try:
        from notifications.models import Notification
        from notifications.services import NotificationService

        NotificationService.send_notification(
            recipient=seller.user, title=title, message=message[:500],
            notification_type=Notification.NotificationType.SYSTEM, data={'screen': 'managed'}, event_id=event_id)
    except Exception:  # pragma: no cover - a failed push never undoes the change
        pass


# ---------------------------------------------------------------------------
# The farmer approves or declines
# ---------------------------------------------------------------------------

def approval_json(a):
    return {'id': a.pk, 'kind': a.kind, 'summary': a.summary, 'by': a.actor_name, 'status': a.status,
            'result': a.result, 'created_at': a.created_at.isoformat(),
            'decided_at': a.decided_at.isoformat() if a.decided_at else None}


def decide(seller, approval_id, approve, host='testserver'):
    with transaction.atomic():
        a = ManagedApproval.objects.select_for_update().filter(pk=approval_id, seller=seller).first()
        if a is None:
            raise ManagedDenied('Not found.', status=404)
        if a.status != ManagedApproval.Status.PENDING:
            raise ManagedDenied('You already answered this one.', status=400)
        a.decided_at = timezone.now()
        if not approve:
            a.status = ManagedApproval.Status.DECLINED
            a.save(update_fields=['status', 'decided_at'])
            return a
        clean, match = _route(a.path)
        url_name = match.url_name or ''
        before = _snapshot(url_name, match.kwargs, seller, a.data)
        expected = a.data.get('_expected_updated_at')
        if expected and before.get('updated_at') and parse_datetime(expected) != parse_datetime(before['updated_at']):
            a.status = ManagedApproval.Status.EXPIRED
            a.result = 'The product changed since SmartPath asked. Nothing was done; ask them again.'
            a.save(update_fields=['status', 'result', 'decided_at'])
            return a
        result = _do(a.actor, seller, a.method, clean, match, url_name, rules.WRITE_KINDS.get(url_name, url_name),
                     a.data, before, a.photo_ids, host, approved=True)
        ok = result.status < 300
        a.status = ManagedApproval.Status.APPROVED if ok else ManagedApproval.Status.FAILED
        a.result = 'Done.' if ok else _error_text(result.data)
        a.save(update_fields=['status', 'result', 'decided_at'])
        return a


def _error_text(body):
    if isinstance(body, dict):
        for v in body.values():
            if isinstance(v, (list, tuple)) and v:
                return str(v[0])[:255]
            if isinstance(v, str):
                return v[:255]
    return 'It could not be done.'


# ---------------------------------------------------------------------------
# Lists
# ---------------------------------------------------------------------------

def action_json(a):
    return {'id': a.pk, 'kind': a.kind, 'summary': a.summary, 'by': a.actor_name, 'before': a.before,
            'after': a.after, 'approved_by_you': a.approved_by_seller, 'at': a.created_at.isoformat()}


def access_json(a):
    return {'by': a.actor_name, 'day': str(a.day), 'first_at': a.first_at.isoformat(),
            'last_at': a.last_at.isoformat(), 'times': a.count, 'last_opened': a.what}


def submit(seller, note, images):
    if not images and not (note or '').strip():
        raise ManagedDenied('Add a photo or write what to post.', status=400)
    if len(images) > 6:
        raise ManagedDenied('Send up to 6 photos at a time.', status=400)
    sub = ManagedSubmission.objects.create(seller=seller, note=(note or '').strip()[:500])
    for img in images:
        ManagedSubmissionPhoto.objects.create(submission=sub, image=img)
    return sub


def submission_json(s, request=None, staff=False):
    out = {'id': s.pk, 'note': s.note, 'status': s.status, 'created_at': s.created_at.isoformat(),
           'photos': [p.pk for p in s.photos.all()]}
    if staff:
        out['photo_urls'] = [p.image.url for p in s.photos.all()]
    return out


def weekly_summary(now=None):
    """One message a week to each managed farm: what SmartPath did."""
    now = now or timezone.now()
    since = now - timedelta(days=7)
    sent = 0
    for store in ManagedStore.objects.filter(consent_on=True).select_related('seller__user'):
        n = ManagedAction.objects.filter(seller=store.seller, created_at__gte=since).count()
        waiting = ManagedApproval.objects.filter(seller=store.seller, status=ManagedApproval.Status.PENDING).count()
        text = f'This week SmartPath did {n} thing(s) in your store.'
        if waiting:
            text += f' {waiting} wait for your OK.'
        _tell(store.seller, 'Your week with SmartPath', text, f'managed-week-{store.pk}-{now:%G%V}')
        sent += 1
    return sent
