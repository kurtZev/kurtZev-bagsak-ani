"""
Shared admin display helpers: status badges and Accept / Reject buttons.

Every ModelAdmin uses these instead of inline styles, so a status or an
action looks the same on every page (see static/admin_ui/admin.css).
"""
from django.utils.html import format_html, format_html_join

# Status code -> badge tone. Unknown codes fall back to "neutral".
_TONES = {
    'pending': (
        'PENDING', 'PENDING_ADMIN_REVIEW', 'RESUBMISSION_REQUIRED', 'TO_PAY', 'PREORDER', 'RESERVED',
    ),
    'approved': ('APPROVED', 'VERIFIED'),
    'active': ('ACTIVE', 'COMPLETED'),
    'progress': ('IN_PROGRESS', 'TO_SHIP', 'TO_RECEIVE'),
    'rejected': ('REJECTED', 'FAILED', 'SUSPENDED'),
    'neutral': ('CANCELLED', 'EXPIRED', 'INACTIVE', 'NOT_STARTED'),
}
TONE_BY_STATUS = {code: tone for tone, codes in _TONES.items() for code in codes}

# A symbol next to the text, so the badge never relies on colour alone.
_SYMBOLS = {
    'pending': '●', 'approved': '✓', 'active': '✓', 'progress': '➜', 'rejected': '✕', 'neutral': '–',
}


def status_badge(code, label=None):
    """``[ ● Pending ]`` -- ``code`` picks the colour, ``label`` is the text shown."""
    if code in (None, ''):
        return '-'
    tone = TONE_BY_STATUS.get(str(code).upper(), 'neutral')
    return format_html(
        '<span class="status-badge status-{}"><span aria-hidden="true">{}</span> {}</span>',
        tone, _SYMBOLS[tone], label or str(code).replace('_', ' ').capitalize(),
    )


def model_status_badge(obj, field='status'):
    """Badge for a choices field, using the model's own display label."""
    return status_badge(getattr(obj, field), getattr(obj, f'get_{field}_display')())


# ── Action buttons ──────────────────────────────────────────────────────────

ACCEPT, REJECT, SECONDARY = 'accept', 'reject', 'secondary'
_ICONS = {ACCEPT: '✓', REJECT: '✕', SECONDARY: '↻'}


def action_button(url, label, tone=ACCEPT, title=''):
    """One small link-button for a changelist row or a detail page."""
    return format_html(
        '<a class="ba-btn ba-btn-sm btn-{}" href="{}"{}><span aria-hidden="true">{}</span> {}</a>',
        tone, url, format_html(' title="{}"', title) if title else '', _ICONS[tone], label,
    )


def action_buttons(*buttons):
    """
    ``[ ✓ Accept ] [ ✕ Reject ]`` side by side. Each button is
    ``(url, label, tone)`` or ``(url, label, tone, title)``; ``None`` entries
    are skipped. Returns ``-`` when there is nothing to do.
    """
    buttons = [b for b in buttons if b]
    if not buttons:
        return '-'
    return format_html(
        '<div class="ba-actions">{}</div>',
        format_html_join('', '{}', ((action_button(*b),) for b in buttons)),
    )
