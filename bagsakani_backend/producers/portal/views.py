"""
Two web portals over the same cases:

- /mao/            : one Municipal Agriculture Office. Sees ONLY its own town;
                     another town's case is a 404, never a 403.
- /ops/producers/  : the BagsakAni super admin backup. Sees every town,
                     escalated cases first; manages MAO staff, lists, settings.
"""
import mimetypes
from functools import wraps

from django.conf import settings
from django.contrib import messages
from django.contrib.auth import get_user_model
from django.contrib.auth import views as auth_views
from django.contrib.auth.tokens import default_token_generator
from django.core.cache import cache
from django.core.mail import send_mail
from django.db.models import Count, Q
from django.http import FileResponse, Http404, HttpResponse
from django.shortcuts import get_object_or_404, redirect, render
from django.urls import reverse
from django.utils.encoding import force_bytes
from django.utils.http import urlsafe_base64_encode
from django.views.decorators.http import require_POST

from .. import registry, services
from ..models import (
    MAOStaff,
    Municipality,
    ProducerSettings,
    ProducerVerification as PV,
    RegistryEntry,
    RegistryImport,
)
from .forms import ActionForm, InviteStaffForm, OpsRegistryUploadForm, RegistryUploadForm, SettingsForm

LOGIN_URL = 'producers_portal:login'


# ---------------------------------------------------------------------------
# Access
# ---------------------------------------------------------------------------

def mao_required(view):
    @wraps(view)
    def wrapper(request, *args, **kwargs):
        if not request.user.is_authenticated:
            return redirect(f"{reverse(LOGIN_URL)}?next={request.path}")
        membership = services.active_mao_membership(request.user)
        if membership is None:
            if services.is_backup_reviewer(request.user):
                return redirect('producers_ops:queue')
            return render(request, 'producers/not_allowed.html', status=403)
        request.mao = membership
        request.portal = 'mao'
        return view(request, *args, **kwargs)
    return wrapper


def ops_required(view):
    @wraps(view)
    def wrapper(request, *args, **kwargs):
        if not request.user.is_authenticated:
            return redirect(f"{reverse(LOGIN_URL)}?next={request.path}")
        if not services.is_backup_reviewer(request.user):
            return render(request, 'producers/not_allowed.html', status=403)
        request.portal = 'ops'
        return view(request, *args, **kwargs)
    return wrapper


def _scoped_cases(request):
    qs = PV.objects.select_related('municipality', 'user', 'registry_entry')
    if request.portal == 'mao':
        qs = qs.filter(municipality=request.mao.municipality)
    return qs


def _ns(request):
    return 'producers_mao' if request.portal == 'mao' else 'producers_ops'


# ---------------------------------------------------------------------------
# Login (rate limited per email + address)
# ---------------------------------------------------------------------------

class PortalLoginView(auth_views.LoginView):
    template_name = 'producers/login.html'
    redirect_authenticated_user = True
    MAX_FAILURES = 8
    WINDOW = 15 * 60

    def _key(self):
        email = (self.request.POST.get('username') or '').strip().lower()
        return f"producers-portal-login:{self.request.META.get('REMOTE_ADDR', '')}:{email}"

    def post(self, request, *args, **kwargs):
        if cache.get(self._key(), 0) >= self.MAX_FAILURES:
            form = self.get_form()
            form.add_error(None, 'Too many tries. Wait 15 minutes, then try again.')
            return self.render_to_response(self.get_context_data(form=form), status=429)
        return super().post(request, *args, **kwargs)

    def form_invalid(self, form):
        key = self._key()
        cache.set(key, cache.get(key, 0) + 1, self.WINDOW)
        return super().form_invalid(form)

    def get_default_redirect_url(self):
        if services.is_backup_reviewer(self.request.user):
            return reverse('producers_ops:queue')
        return reverse('producers_mao:queue')


class PortalSetPasswordView(auth_views.PasswordResetConfirmView):
    template_name = 'producers/set_password.html'

    def get_success_url(self):
        return reverse(LOGIN_URL) + '?password_set=1'


# ---------------------------------------------------------------------------
# Queue, detail, actions (shared by both portals)
# ---------------------------------------------------------------------------

def _queue(request):
    services.escalate_overdue()
    cases = list(_scoped_cases(request).filter(status__in=PV.OPEN_STATUSES).order_by('submitted_at', 'id'))
    if request.portal == 'ops':
        # Escalated (the backup's own work) first, then everything else still waiting.
        cases.sort(key=lambda v: (v.route != PV.Route.ADMIN, v.submitted_at))
    for v in cases:
        v.days_left = services.working_days_left(v)
    base = _scoped_cases(request)
    counts = {
        'waiting': len(cases),
        'escalated': sum(1 for v in cases if v.route == PV.Route.ADMIN),
        'verified': base.filter(status=PV.Status.VERIFIED).count(),
        'provisional': base.filter(status=PV.Status.PROVISIONAL).count(),
        'rejected': base.filter(status=PV.Status.REJECTED).count(),
    }
    return render(request, 'producers/queue.html', {
        'cases': cases, 'counts': counts, 'ns': _ns(request),
        'mao': getattr(request, 'mao', None), 'portal': request.portal,
    })


def _detail(request, pk):
    v = get_object_or_404(_scoped_cases(request), pk=pk)
    if v.status == PV.Status.SUBMITTED:
        try:
            v = services.start_review(v, request.user)
        except services.NotAllowed:
            raise Http404
    history = (
        PV.objects.filter(user=v.user).exclude(pk=v.pk).select_related('municipality').order_by('-submitted_at')
    )
    if request.portal == 'mao':
        history = history.filter(municipality=request.mao.municipality)
    return render(request, 'producers/detail.html', {
        'v': v, 'events': v.events.select_related('actor'), 'history': history,
        'days_left': services.working_days_left(v) if v.is_open else None,
        'evidence': services.provisional_evidence(v), 'ns': _ns(request), 'portal': request.portal,
        'can_verify': v.id_type in PV.REGISTRY_ID_TYPES,
        'mao': getattr(request, 'mao', None),
    })


def _act(request, pk):
    v = get_object_or_404(_scoped_cases(request), pk=pk)
    form = ActionForm(request.POST)
    if not form.is_valid():
        messages.error(request, 'Choose an action.')
        return redirect(f'{_ns(request)}:detail', pk=pk)
    data = form.cleaned_data
    action = data['action']
    try:
        if action == 'START_REVIEW':
            services.start_review(v, request.user)
        elif action == 'FIELD_VISIT':
            services.schedule_field_visit(v, request.user, data.get('visit_date'), data.get('notes', ''))
        elif action == 'FIELD_VISIT_DONE':
            services.record_field_visit(v, request.user, data.get('notes', ''))
        elif action == 'SEND_TO_ADMIN':
            services.send_to_admin(v, request.user, data.get('notes', ''))
        else:
            services.decide(v, request.user, action, data.get('reason', ''), data.get('notes', ''))
    except services.NotAllowed:
        raise Http404
    except services.InvalidAction as exc:
        messages.error(request, str(exc))
        return redirect(f'{_ns(request)}:detail', pk=pk)
    messages.success(request, 'Saved.')
    if action in ('START_REVIEW', 'FIELD_VISIT', 'FIELD_VISIT_DONE'):
        return redirect(f'{_ns(request)}:detail', pk=pk)
    return redirect(f'{_ns(request)}:queue')


_FILE_FIELDS = {'id': 'id_photo', 'place': 'place_photo', 'endorsement': 'endorsement_photo'}


def _file(request, pk, kind):
    v = get_object_or_404(_scoped_cases(request), pk=pk)
    field = _FILE_FIELDS.get(kind)
    f = getattr(v, field) if field else None
    if not f:
        raise Http404
    content_type = mimetypes.guess_type(f.name)[0] or 'application/octet-stream'
    if content_type not in ('image/jpeg', 'image/png', 'image/webp', 'application/pdf'):
        raise Http404
    response = FileResponse(f.open('rb'), content_type=content_type)
    response['Cache-Control'] = 'private, no-store'
    response['X-Content-Type-Options'] = 'nosniff'
    return response


def _registry(request, municipality=None):
    """Search + upload. MAO: own town only. Ops: any town."""
    ops = request.portal == 'ops'
    FormClass = OpsRegistryUploadForm if ops else RegistryUploadForm
    form = FormClass(request.POST or None, request.FILES or None)
    result = None
    if request.method == 'POST' and form.is_valid():
        town = form.cleaned_data['municipality'] if ops else request.mao.municipality
        source = form.cleaned_data['source'] if ops else RegistryImport.Source.MAO_UPLOAD
        try:
            result = registry.import_csv(form.cleaned_data['file'], town, form.cleaned_data['registry_type'], source, request.user)
            messages.success(
                request,
                f'{result.rows_total} rows read: {result.rows_created} new, {result.rows_updated} changed, '
                f'{result.rows_unchanged} unchanged, {len(result.errors)} with problems.',
            )
        except registry.ImportRefused as exc:
            messages.error(request, str(exc))

    entries = RegistryEntry.objects.select_related('municipality')
    if not ops:
        entries = entries.filter(municipality=request.mao.municipality)
    q = (request.GET.get('q') or '').strip()
    if q:
        number = services.normalise_reference(q)
        entries = entries.filter(
            Q(name_key__contains=services.name_key(q)) | (Q(reference_number__contains=number) if number else Q(pk__in=[]))
        )
    imports = RegistryImport.objects.select_related('municipality', 'uploaded_by')
    if not ops:
        imports = imports.filter(municipality=request.mao.municipality)
    return render(request, 'producers/registry.html', {
        'form': form, 'entries': entries[:100], 'total': entries.count(), 'q': q, 'result': result,
        'imports': imports[:10], 'ns': _ns(request), 'portal': request.portal, 'mao': getattr(request, 'mao', None),
    })


def _producers(request):
    qs = _scoped_cases(request).filter(status__in=PV.CLEARED_STATUSES).order_by('municipality__name', 'full_name')
    return render(request, 'producers/producers.html', {
        'cases': qs[:500], 'ns': _ns(request), 'portal': request.portal, 'mao': getattr(request, 'mao', None),
    })


def registry_template(request):
    if not request.user.is_authenticated or not (
        services.active_mao_membership(request.user) or services.is_backup_reviewer(request.user)
    ):
        raise Http404
    response = HttpResponse(registry.template_csv(), content_type='text/csv')
    response['Content-Disposition'] = 'attachment; filename="official_list_template.csv"'
    return response


# MAO portal --------------------------------------------------------------

mao_queue = mao_required(_queue)
mao_detail = mao_required(_detail)
mao_act = require_POST(mao_required(_act))
mao_file = mao_required(_file)
mao_registry = mao_required(_registry)
mao_producers = mao_required(_producers)

# Super admin backup -------------------------------------------------------

ops_queue = ops_required(_queue)
ops_detail = ops_required(_detail)
ops_act = require_POST(ops_required(_act))
ops_file = ops_required(_file)
ops_registry = ops_required(_registry)
ops_producers = ops_required(_producers)


@ops_required
def ops_municipalities(request):
    if request.method == 'POST':
        town = get_object_or_404(Municipality, pk=request.POST.get('municipality'))
        town.is_active = request.POST.get('is_active') == '1'
        town.save(update_fields=['is_active', 'updated_at'])
        messages.success(request, f'{town.name}: {"open" if town.is_active else "closed"} for producers.')
        return redirect('producers_ops:municipalities')
    towns = Municipality.objects.annotate(
        staff=Count('mao_staff', filter=Q(mao_staff__is_active=True, mao_staff__user__is_active=True), distinct=True),
        waiting=Count('producer_verifications', filter=Q(producer_verifications__status__in=PV.OPEN_STATUSES), distinct=True),
        listed=Count('registry_entries', distinct=True),
    )
    return render(request, 'producers/ops_municipalities.html', {'towns': towns, 'ns': 'producers_ops', 'portal': 'ops'})


@ops_required
def ops_staff(request):
    form = InviteStaffForm(request.POST if request.POST.get('do') == 'invite' else None)
    invite_link = None
    if request.method == 'POST' and request.POST.get('do') == 'deactivate':
        member = get_object_or_404(MAOStaff, pk=request.POST.get('member'))
        member.is_active = False
        member.save(update_fields=['is_active', 'updated_at'])
        messages.success(request, f'{member.user.email} can no longer use the MAO portal.')
        return redirect('producers_ops:staff')
    if request.method == 'POST' and request.POST.get('do') == 'invite' and form.is_valid():
        data = form.cleaned_data
        User = get_user_model()
        user = User.objects.filter(email__iexact=data['email']).first()
        if user is None:
            user = User.objects.create_user(email=data['email'], name=data['name'], password=None)
        MAOStaff.objects.create(user=user, municipality=data['municipality'], role=data['role'], invited_by=request.user)
        if user.has_usable_password():
            # Never hand an admin a reset link for someone's existing password.
            messages.success(request, f'{user.email} already has a password: they sign in at the MAO portal with it.')
            return redirect('producers_ops:staff')
        invite_link = request.build_absolute_uri(reverse('producers_portal:set_password', kwargs={
            'uidb64': urlsafe_base64_encode(force_bytes(user.pk)),
            'token': default_token_generator.make_token(user),
        }))
        try:
            send_mail(
                'BagsakAni: your Municipal Agriculture Office portal',
                f'Hello {data["name"]},\n\nYou were added as MAO staff for {data["municipality"]} on BagsakAni.\n'
                f'Set your password here (the link works once):\n{invite_link}\n\n'
                f'Then sign in at {request.build_absolute_uri(reverse(LOGIN_URL))}\n',
                getattr(settings, 'DEFAULT_FROM_EMAIL', None), [user.email], fail_silently=False,
            )
            messages.success(request, f'Invitation emailed to {user.email}.')
        except Exception:
            messages.warning(request, 'The email could not be sent. Give the link below to the person directly.')
        form = InviteStaffForm()
    members = MAOStaff.objects.select_related('user', 'municipality', 'invited_by').order_by('-is_active', 'municipality__name')
    return render(request, 'producers/ops_staff.html', {
        'form': form, 'members': members, 'invite_link': invite_link, 'ns': 'producers_ops', 'portal': 'ops',
    })


@ops_required
def ops_settings(request):
    obj = ProducerSettings.get()
    form = SettingsForm(request.POST or None, instance=obj)
    if request.method == 'POST' and form.is_valid():
        saved = form.save(commit=False)
        saved.updated_by = request.user
        saved.save()
        messages.success(request, 'Settings saved.')
        return redirect('producers_ops:settings')
    return render(request, 'producers/ops_settings.html', {'form': form, 'ns': 'producers_ops', 'portal': 'ops'})
