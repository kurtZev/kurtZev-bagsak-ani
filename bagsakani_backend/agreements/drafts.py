"""
Keeps the Seller Agreement text in step with Market settings.

A published version is frozen, so a change of a fee in Market settings can't
edit it. Instead the change makes (or refreshes) an unpublished 2.x draft
with the new numbers; staff read it and publish it, and every seller accepts
it again before selling.
"""
import datetime
import re

from django.utils import timezone

from . import agreement_v2 as v2
from .models import SellerAgreement


def _minor(version):
    try:
        major, minor = version.split('.', 1)
        return int(minor) if major == '2' else None
    except ValueError:
        return None


def current():
    return SellerAgreement.objects.filter(is_published=True).order_by('-published_at', '-id').first()


def sync_from_settings(cfg, user=None):
    """Returns the draft to publish, or None when the published text already matches."""
    live = current()
    if live is None or _minor(live.version) is None:
        return None
    numbers = v2.numbers_from(cfg)
    if live.content == v2.content(numbers, replaces=None if live.version == v2.VERSION else _prev(live)):
        return None
    text = v2.content(numbers, replaces=live.version)
    draft = SellerAgreement.objects.filter(is_published=False, version__startswith='2.').order_by('-id').first()
    if draft is None:
        minors = [m for m in (_minor(v) for v in SellerAgreement.objects.values_list('version', flat=True))
                  if m is not None]
        draft = SellerAgreement(version=f'2.{max(minors) + 1}', created_by=user)
    draft.title = v2.TITLE
    draft.content = text
    draft.summary_of_changes = v2.summary(numbers)
    draft.requires_reacceptance = True
    draft.effective_date = max(timezone.localdate(), datetime.date.fromisoformat(v2.EFFECTIVE_DATE))
    draft.save()
    return draft


def _prev(agreement):
    """The version a 2.x text says it replaces (to rebuild the same text for comparing)."""
    m = re.search(r'This version replaces version (\d+\.\d+)\.', agreement.content)
    return m.group(1) if m else None
