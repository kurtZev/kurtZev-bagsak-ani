"""
Every state change of a producer verification goes through this module, so
the history, the seller's selling status and the notification always move
together.
"""
import re
import unicodedata
from datetime import timedelta

from django.db import transaction
from django.utils import timezone
from django.utils.crypto import salted_hmac

from .models import (
    OfficeStaff,
    Municipality,
    ProducerSettings,
    ProducerVerification as PV,
    ProducerVerificationEvent as Event,
    RegistryEntry,
)

_REFERENCE_SALT = 'producers.registry.reference'
MANILA_UTC_OFFSET = timedelta(hours=8)


class NotAllowed(Exception):
    """The actor may not do this to this verification."""


class InvalidAction(Exception):
    """The action does not fit the verification's state or is missing input."""


# ---------------------------------------------------------------------------
# Normalising and matching
# ---------------------------------------------------------------------------

def normalise_reference(value):
    return re.sub(r'[^A-Z0-9]', '', (value or '').upper())


def hash_reference(registry_type, normalised):
    return salted_hmac(_REFERENCE_SALT, f'{registry_type}:{normalised}', algorithm='sha256').hexdigest()


def name_key(name):
    """'Dela Cruz, Juan Jr.' and 'juan dela cruz jr' -> 'cruz dela jr juan'."""
    text = unicodedata.normalize('NFKD', name or '').encode('ascii', 'ignore').decode().lower()
    words = re.findall(r'[a-z0-9]+', text)
    return ' '.join(sorted(words))


# Which official list each ID type is checked against.
_REGISTRY_FOR_ID = {PV.IdType.RSBSA: 'RSBSA', PV.IdType.FISHR: 'FISHR'}


def match_registry(verification):
    """Sets registry_match / registry_entry. Same town first, then anywhere."""
    registry_type = _REGISTRY_FOR_ID.get(verification.id_type)
    key = name_key(verification.full_name)
    entry, match = None, PV.RegistryMatch.NONE

    if registry_type and verification.reference_hash:
        by_number = RegistryEntry.objects.filter(
            registry_type=registry_type, reference_hash=verification.reference_hash,
        )
        # Same municipality first.
        candidates = sorted(by_number, key=lambda e: e.municipality_id != verification.municipality_id)
        if candidates:
            exact = [e for e in candidates if e.name_key == key]
            if exact:
                entry, match = exact[0], PV.RegistryMatch.EXACT
            else:
                entry, match = candidates[0], PV.RegistryMatch.NUMBER_ONLY

    if entry is None and key:
        by_name = RegistryEntry.objects.filter(municipality=verification.municipality, name_key=key).first()
        if by_name is not None:
            entry, match = by_name, PV.RegistryMatch.NAME_ONLY

    verification.registry_entry = entry
    verification.registry_match = match


# ---------------------------------------------------------------------------
# Who may act
# ---------------------------------------------------------------------------

def is_backup_reviewer(user):
    return bool(
        user and user.is_authenticated and user.is_active
        and (user.is_superuser or user.has_perm('producers.review_any_producer'))
    )


def active_office_membership(user):
    """The user's active agriculture-office membership (MAO, PAO or DA region), or None."""
    if not (user and user.is_authenticated and user.is_active):
        return None
    return (
        OfficeStaff.objects.select_related('municipality', 'province', 'region')
        .filter(user=user, is_active=True).first()
    )


# Kept for callers written before PAO / DA levels existed.
active_mao_membership = active_office_membership

_ROLE_FOR_LEVEL = {
    OfficeStaff.Level.MAO: Event.ActorRole.MAO,
    OfficeStaff.Level.PAO: Event.ActorRole.PAO,
    OfficeStaff.Level.DA_REGION: Event.ActorRole.DA,
}


def office_covers(membership, municipality):
    """True when the office's area contains this city / municipality."""
    if membership is None or municipality is None:
        return False
    if membership.level == OfficeStaff.Level.MAO:
        return membership.municipality_id == municipality.pk
    if membership.level == OfficeStaff.Level.PAO:
        return municipality.psgc_province_id is not None and membership.province_id == municipality.psgc_province_id
    if membership.level == OfficeStaff.Level.DA_REGION:
        return municipality.psgc_region_id is not None and membership.region_id == municipality.psgc_region_id
    return False


def municipalities_for(membership):
    """Queryset of towns an office covers."""
    qs = Municipality.objects.all()
    if membership.level == OfficeStaff.Level.MAO:
        return qs.filter(pk=membership.municipality_id)
    if membership.level == OfficeStaff.Level.PAO:
        return qs.filter(psgc_province_id=membership.province_id)
    return qs.filter(psgc_region_id=membership.region_id)


def actor_role_for(user, verification):
    """'ADMIN', 'MAO', 'PAO', 'DA' or raises NotAllowed."""
    if is_backup_reviewer(user):
        return Event.ActorRole.ADMIN
    membership = active_office_membership(user)
    if office_covers(membership, verification.municipality):
        return _ROLE_FOR_LEVEL[membership.level]
    raise NotAllowed('You cannot act on producers outside your area.')


def _log(verification, actor, role, action, from_status, note=''):
    Event.objects.create(
        verification=verification, actor=actor, actor_role=role, action=action,
        from_status=from_status, to_status=verification.status, note=note,
    )


# ---------------------------------------------------------------------------
# Working days (Manila time, Monday to Friday; holidays are not counted out)
# ---------------------------------------------------------------------------

def _manila_date(dt):
    return (dt + MANILA_UTC_OFFSET).date() if timezone.is_aware(dt) else dt.date()


def working_days_between(start, end):
    """Whole Mon-Fri days after `start`'s day, up to and including `end`'s day."""
    day, last = _manila_date(start), _manila_date(end)
    count = 0
    while day < last:
        day += timedelta(days=1)
        if day.weekday() < 5:
            count += 1
    return count


def sla_clock_start(verification):
    return verification.last_office_action_at or verification.escalated_at or verification.submitted_at


def working_days_left(verification, now=None):
    now = now or timezone.now()
    used = working_days_between(sla_clock_start(verification), now)
    return ProducerSettings.get().sla_working_days - used


# ---------------------------------------------------------------------------
# Producer side
# ---------------------------------------------------------------------------

@transaction.atomic
def submit(user, seller, data):
    """
    data: validated fields (see serializers.ProducerVerificationCreateSerializer).
    Returns the new verification. Routes to the town's MAO, or straight to
    the admin backup when the town has no MAO on the platform.
    """
    if PV.objects.select_for_update().filter(user=user, status__in=PV.OPEN_STATUSES).exists():
        raise InvalidAction('You already sent your papers. Please wait for the check.')

    number = normalise_reference(data.get('reference_number', ''))
    verification = PV(
        user=user,
        seller=seller,
        sectors=data['sectors'],
        id_type=data['id_type'],
        reference_number=number,
        reference_last4=number[-4:],
        reference_hash=hash_reference(_REGISTRY_FOR_ID.get(data['id_type'], data['id_type']), number) if number else '',
        full_name=data['full_name'].strip(),
        birth_date=data.get('birth_date'),
        municipality=data['municipality'],
        barangay=data['barangay'].strip(),
        barangay_ref=data.get('barangay_ref'),
        id_photo=data.get('id_photo'),
        place_photo=data.get('place_photo'),
        place_latitude=data.get('place_latitude'),
        place_longitude=data.get('place_longitude'),
        place_photo_taken_at=data.get('place_photo_taken_at'),
        endorsement_type=data.get('endorsement_type', ''),
        endorsement_photo=data.get('endorsement_photo'),
    )
    match_registry(verification)
    if not verification.municipality.has_active_mao:
        _route_up(verification, PV.EscalationReason.NO_MAO, timezone.now())
    verification.save()
    _log(verification, user, Event.ActorRole.PRODUCER, 'SUBMITTED', '',
         '' if verification.route == PV.Route.MAO else f'Sent to {verification.get_route_display()}: the town has no MAO on BagsakAni yet.')
    return verification


def _next_route(verification):
    """Where a case goes from its current level: MAO -> PAO (if the province has one) -> ADMIN."""
    if verification.route == PV.Route.MAO:
        province = verification.municipality.psgc_province
        if province is not None and province.has_active_pao:
            return PV.Route.PAO
    return PV.Route.ADMIN


def _route_up(verification, reason, now):
    """Moves an open case one level up (in memory; the caller saves)."""
    target = _next_route(verification)
    if verification.route == PV.Route.MAO and target == PV.Route.ADMIN and reason == PV.EscalationReason.NO_MAO:
        province = verification.municipality.psgc_province
        if province is not None:
            reason = PV.EscalationReason.NO_PAO  # skipped the PAO too: say why it reached the admin
    verification.route = target
    verification.escalation_reason = reason
    verification.escalated_at = now
    verification.last_office_action_at = None


# ---------------------------------------------------------------------------
# Reviewer side
# ---------------------------------------------------------------------------

def _lock(verification):
    return PV.objects.select_for_update(of=('self',)).select_related('seller', 'user', 'municipality').get(pk=verification.pk)


def _touch_mao(verification, role, now):
    """An action by the office the case is routed to restarts its SLA clock."""
    if (role, verification.route) in (('MAO', 'MAO'), ('PAO', 'PAO')):
        verification.last_office_action_at = now


@transaction.atomic
def start_review(verification, actor):
    v = _lock(verification)
    role = actor_role_for(actor, v)
    if v.status != PV.Status.SUBMITTED:
        return v
    before = v.status
    v.status = PV.Status.IN_REVIEW
    _touch_mao(v, role, timezone.now())
    v.save()
    _log(v, actor, role, 'REVIEW_STARTED', before)
    return v


@transaction.atomic
def schedule_field_visit(verification, actor, visit_date, note=''):
    v = _lock(verification)
    role = actor_role_for(actor, v)
    if not v.is_open:
        raise InvalidAction('This case is already decided.')
    if visit_date is None:
        raise InvalidAction('Choose the visit date.')
    before = v.status
    v.status = PV.Status.FIELD_VISIT
    v.field_visit_date = visit_date
    _touch_mao(v, role, timezone.now())
    v.save()
    _log(v, actor, role, 'FIELD_VISIT_SCHEDULED', before, f'{visit_date.isoformat()} {note}'.strip())
    _notify(v, 'Farm visit',
            f'The agriculture office will visit you on {visit_date.strftime("%B %d")}. '
            'Please be at your farm or boat that day.')
    return v


@transaction.atomic
def record_field_visit(verification, actor, note=''):
    v = _lock(verification)
    role = actor_role_for(actor, v)
    if not v.is_open:
        raise InvalidAction('This case is already decided.')
    before = v.status
    v.field_visit_done = True
    v.status = PV.Status.IN_REVIEW
    _touch_mao(v, role, timezone.now())
    v.save()
    _log(v, actor, role, 'FIELD_VISIT_DONE', before, note)
    return v


@transaction.atomic
def confirm_phone(verification, actor, note=''):
    """
    The office called or met the producer and confirms the account's mobile
    number is theirs. This is BagsakAni's phone check: no paid SMS is sent.
    """
    v = _lock(verification)
    role = actor_role_for(actor, v)
    user = type(v.user).objects.select_for_update().get(pk=v.user_id)
    if not user.phone:
        raise InvalidAction('This account has no mobile number yet. Ask the producer to add it in the app.')
    if user.phone_verified:
        raise InvalidAction('This mobile number is already confirmed.')
    user.phone_verified = True
    user.phone_verified_at = timezone.now()
    user.save(update_fields=['phone_verified', 'phone_verified_at', 'updated_at'])
    _log(v, actor, role, 'PHONE_CONFIRMED', v.status, f'{user.phone[-4:].rjust(len(user.phone), "*")} {note}'.strip())
    return v


@transaction.atomic
def send_up(verification, actor, note=''):
    """The office the case sits with passes it to the next level (PAO, then the admin)."""
    v = _lock(verification)
    role = actor_role_for(actor, v)
    if not v.is_open:
        raise InvalidAction('This case is already decided.')
    if v.route == PV.Route.ADMIN:
        raise InvalidAction('This case is already with the BagsakAni admin.')
    if role not in (Event.ActorRole.MAO, Event.ActorRole.PAO) or role != v.route:
        raise InvalidAction('Only the office the case is with can send it up.')
    before = v.status
    reason = PV.EscalationReason.MAO_REQUEST if role == Event.ActorRole.MAO else PV.EscalationReason.PAO_REQUEST
    _route_up(v, reason, timezone.now())
    v.escalation_reason = reason
    v.save()
    _log(v, actor, role, 'SENT_UP', before, f'To {v.get_route_display()}. {note}'.strip())
    return v


send_to_admin = send_up


def provisional_evidence(v):
    """What backs a provisional decision, or '' when nothing does."""
    if v.field_visit_done:
        return 'farm visit'
    if v.endorsement_type == PV.Endorsement.BARANGAY_CERT or v.id_type == PV.IdType.BARANGAY_CERT:
        return 'barangay certification'
    if v.endorsement_type == PV.Endorsement.COOP_ENDORSEMENT or v.id_type == PV.IdType.COOP_MEMBER:
        return 'co-op endorsement'
    return ''


DECISIONS = ('VERIFY', 'PROVISIONAL', 'NEEDS_MORE', 'REJECT')


@transaction.atomic
def decide(verification, actor, decision, reason='', notes=''):
    v = _lock(verification)
    role = actor_role_for(actor, v)
    if not v.is_open:
        raise InvalidAction('This case is already decided.')
    if decision not in DECISIONS:
        raise InvalidAction('Unknown decision.')
    reason = (reason or '').strip()
    now = timezone.now()
    before = v.status

    if decision == 'VERIFY':
        if v.id_type not in PV.REGISTRY_ID_TYPES:
            raise InvalidAction(
                'Full verification needs an RSBSA or FishR number, or an MAO certification. '
                'Use "Provisional" for a producer who is not on the list yet.'
            )
        v.status = PV.Status.VERIFIED
        v.provisional_until = None
    elif decision == 'PROVISIONAL':
        if not provisional_evidence(v):
            raise InvalidAction(
                'Provisional needs a barangay certification, a co-op endorsement, or a farm visit first.'
            )
        v.status = PV.Status.PROVISIONAL
        v.provisional_until = now + timedelta(days=ProducerSettings.get().provisional_days)
    else:
        if not reason:
            raise InvalidAction('Write the reason the producer will see.')
        v.status = PV.Status.NEEDS_MORE if decision == 'NEEDS_MORE' else PV.Status.REJECTED

    v.decision_reason = reason
    if notes:
        v.internal_notes = (v.internal_notes + '\n' + notes).strip()
    v.decided_by = actor
    v.decided_by_role = role
    v.decided_at = now
    _touch_mao(v, role, now)
    v.save()
    _log(v, actor, role, decision, before, notes)
    _apply_to_seller(v)
    _notify_decision(v)
    return v


# ---------------------------------------------------------------------------
# Effect on selling
# ---------------------------------------------------------------------------

def current_clearance(user, now=None):
    """
    The producer's selling clearance: (status, verification) where status is
    'VERIFIED', 'PROVISIONAL' or None. The newest cleared decision wins.
    """
    now = now or timezone.now()
    latest = (
        PV.objects.filter(user=user, status__in=PV.CLEARED_STATUSES)
        .order_by('-decided_at', '-id').first()
    )
    if latest is None:
        return None, None
    if latest.status == PV.Status.PROVISIONAL and latest.provisional_until and latest.provisional_until <= now:
        return None, latest
    return latest.status, latest


def _apply_to_seller(v):
    seller = v.seller
    if v.status in PV.CLEARED_STATUSES:
        if not seller.is_approved and seller.status != seller.Status.CLOSED:
            seller.approve()
    elif v.status == PV.Status.REJECTED:
        level, _ = current_clearance(v.user)
        if level is None and seller.status != seller.Status.CLOSED:
            seller.reject(reason=v.decision_reason)


@transaction.atomic
def record_admin_seller_approval(seller, admin):
    """
    The old "approve seller application" screen is a BagsakAni admin decision.
    For a farmer it is recorded as the admin acting as the backup reviewer, so
    there is no way to start selling without a decision on file. An open case
    is decided; with no case, one is opened and decided in the same step.
    """
    if seller.seller_type != seller.SellerType.FARMER:
        return None
    level, _ = current_clearance(seller.user)
    if level is not None:
        return None
    note = 'Approved from the seller applications screen.'
    open_case = PV.objects.select_for_update().filter(user=seller.user, status__in=PV.OPEN_STATUSES).first()
    now = timezone.now()
    if open_case is None:
        open_case = PV.objects.create(
            user=seller.user, seller=seller, sectors=[], id_type=PV.IdType.MAO_CERT,
            full_name=seller.owner_name or seller.user.name or seller.shop_name,
            municipality=_municipality_for_seller(seller), barangay=seller.barangay or '',
            route=PV.Route.ADMIN, escalation_reason=PV.EscalationReason.MAO_REQUEST, escalated_at=now,
        )
        note += ' No producer papers were on file; the admin vouched directly.'
    before = open_case.status
    open_case.status = PV.Status.VERIFIED
    open_case.route = PV.Route.ADMIN
    open_case.decided_by = admin
    open_case.decided_by_role = Event.ActorRole.ADMIN
    open_case.decided_at = now
    open_case.save()
    _log(open_case, admin, Event.ActorRole.ADMIN, 'ADMIN_SELLER_APPROVAL', before, note)
    return open_case


@transaction.atomic
def record_admin_seller_rejection(seller, admin, reason):
    open_case = PV.objects.select_for_update().filter(user=seller.user, status__in=PV.OPEN_STATUSES).first()
    if open_case is None:
        return None
    before = open_case.status
    open_case.status = PV.Status.REJECTED
    open_case.decision_reason = reason or ''
    open_case.decided_by = admin
    open_case.decided_by_role = Event.ActorRole.ADMIN
    open_case.decided_at = timezone.now()
    open_case.save()
    _log(open_case, admin, Event.ActorRole.ADMIN, 'ADMIN_SELLER_REJECTION', before, reason or '')
    return open_case


def _municipality_for_seller(seller):
    """Best guess for a legacy record; creates nothing the super admin can't see."""
    address = (seller.address or '').lower()
    if address:
        # Longest names first so "Barotac Nuevo" wins over a shorter name inside it.
        for town in sorted(Municipality.objects.all(), key=lambda m: -len(m.name)):
            if town.name.lower() in address:
                return town
    found, _ = Municipality.objects.get_or_create(
        name='Unknown (set by admin)', province='Unknown', defaults={'is_active': False},
    )
    return found


# ---------------------------------------------------------------------------
# Scheduled jobs
# ---------------------------------------------------------------------------

@transaction.atomic
def escalate_overdue(now=None):
    """
    MAO -> PAO -> admin. A case moves up when its office is missing (the town
    lost its MAO, the province its PAO) or has not acted within the SLA. One
    level per run, so a PAO that just received a case gets its own SLA.
    """
    now = now or timezone.now()
    moved = 0
    sla = ProducerSettings.get().sla_working_days
    for v in PV.objects.select_for_update(of=('self',)).select_related('municipality__psgc_province').filter(
        route__in=(PV.Route.MAO, PV.Route.PAO), status__in=PV.OPEN_STATUSES,
    ):
        reason = None
        if v.route == PV.Route.MAO and not v.municipality.has_active_mao:
            reason = PV.EscalationReason.NO_MAO
        elif v.route == PV.Route.PAO and not (
            v.municipality.psgc_province and v.municipality.psgc_province.has_active_pao
        ):
            reason = PV.EscalationReason.NO_PAO
        elif working_days_between(sla_clock_start(v), now) >= sla:
            reason = PV.EscalationReason.SLA
        if reason is None:
            continue
        before_route = v.route
        _route_up(v, reason, now)
        v.save(update_fields=['route', 'escalation_reason', 'escalated_at', 'last_office_action_at', 'updated_at'])
        _log(v, None, Event.ActorRole.SYSTEM, 'ESCALATED', v.status, f'{before_route} -> {v.route}: {v.escalation_reason}')
        moved += 1
    return moved


@transaction.atomic
def expire_provisionals(now=None):
    """Ends lapsed provisional clearances; the seller stops selling until verified."""
    now = now or timezone.now()
    ended = 0
    for v in PV.objects.select_for_update(of=('self',)).select_related('seller', 'user').filter(
        status=PV.Status.PROVISIONAL, provisional_until__lte=now,
    ):
        before = v.status
        v.status = PV.Status.EXPIRED
        v.save(update_fields=['status', 'updated_at'])
        _log(v, None, Event.ActorRole.SYSTEM, 'PROVISIONAL_EXPIRED', before)
        level, _ = current_clearance(v.user, now)
        seller = v.seller
        if level is None and seller.is_approved:
            seller.status = seller.Status.PENDING
            seller.rejection_reason = (
                'Your provisional period ended. Show your RSBSA or FishR number to keep selling.'
            )
            seller.save(update_fields=['status', 'rejection_reason', 'updated_at'])
        _notify(v, 'Show your RSBSA or FishR number',
                'Your provisional period has ended, so your listings are paused. '
                'Register for RSBSA or FishR at your Municipal Agriculture Office (it is free), '
                'then send your number in the app.')
        ended += 1
    return ended


def remind_provisionals(now=None, days_before=14):
    """One reminder when a provisional producer has `days_before` days left."""
    now = now or timezone.now()
    window_start = now + timedelta(days=days_before - 1)
    window_end = now + timedelta(days=days_before)
    sent = 0
    for v in PV.objects.filter(
        status=PV.Status.PROVISIONAL, provisional_until__gt=window_start, provisional_until__lte=window_end,
    ):
        if v.events.filter(action='PROVISIONAL_REMINDER').exists():
            continue
        _notify(v, f'{days_before} days left',
                f'You have {days_before} days left to show your RSBSA or FishR number. '
                'Go to your Municipal Agriculture Office to register; it is free.')
        _log(v, None, Event.ActorRole.SYSTEM, 'PROVISIONAL_REMINDER', v.status)
        sent += 1
    return sent


# ---------------------------------------------------------------------------
# Notifications (plain words)
# ---------------------------------------------------------------------------

def _notify(v, title, message):
    try:
        from notifications.services import NotificationService
        NotificationService.send_notification(
            recipient=v.user, title=title, message=message,
            data={'kind': 'producer_verification', 'verification_id': v.pk, 'status': v.status},
            event_id=f'producer-verification-{v.pk}-{v.status}-{title}'[:120],
        )
    except Exception:  # A failed notification never undoes a decision.
        import logging
        logging.getLogger(__name__).exception('Producer verification notification failed')


def _notify_decision(v):
    if v.status == PV.Status.VERIFIED:
        _notify(v, 'You are verified', 'You can now sell on BagsakAni.')
    elif v.status == PV.Status.PROVISIONAL:
        _notify(v, 'You can start selling',
                f'You can sell with some limits until {v.provisional_until:%B %d, %Y}. '
                'Before then, register for RSBSA or FishR at your Municipal Agriculture Office '
                '(it is free) and send your number in the app.')
    elif v.status == PV.Status.NEEDS_MORE:
        _notify(v, 'Please send more information', v.decision_reason)
    elif v.status == PV.Status.REJECTED:
        _notify(v, 'Not approved', v.decision_reason)


# ---------------------------------------------------------------------------
# Account deletion
# ---------------------------------------------------------------------------

def erase_for_deleted_user(user):
    """
    Called inside accounts.deletion.delete_account's transaction. Removes the
    producer's photos and identifying details; the decision rows stay (who
    decided what, when) as the audit record. Open cases are closed. MAO
    access ends.
    """
    OfficeStaff.objects.filter(user=user, is_active=True).update(is_active=False)
    for v in PV.objects.select_for_update().filter(user=user):
        for field in (v.id_photo, v.place_photo, v.endorsement_photo):
            if field:
                try:
                    field.delete(save=False)
                except Exception:
                    import logging
                    logging.getLogger(__name__).exception('Could not delete a producer photo')
        before = v.status
        if v.is_open:
            v.status = PV.Status.REJECTED
            v.decision_reason = 'The account was deleted.'
            v.decided_at = timezone.now()
            v.decided_by_role = Event.ActorRole.SYSTEM
        v.id_photo = v.place_photo = v.endorsement_photo = None
        v.reference_number = ''
        v.full_name = 'Deleted account'
        v.birth_date = None
        v.barangay = ''
        v.place_latitude = v.place_longitude = None
        v.save()
        if before != v.status:
            _log(v, None, Event.ActorRole.SYSTEM, 'ACCOUNT_DELETED', before)
