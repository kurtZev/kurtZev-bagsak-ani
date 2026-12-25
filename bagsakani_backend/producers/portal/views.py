"""
Two web portals over the same cases:

- /mao/            : agriculture offices. An MAO sees only its town, a PAO its
                     province, a DA regional office its region; anything
                     outside the area is a 404, never a 403.
- /ops/producers/  : the BagsakAni super admin backup. Sees every town,
                     cases with the admin first; manages office staff,
                     towns (rollout), lists, settings.
"""
import mimetypes
from functools import wraps

from django.conf import settings
from django.contrib import messages
from django.contrib.auth import get_user_model
from django.contrib.auth import views as auth_views
from django.contrib.auth.tokens import default_token_generator
from django.core.cache import caches
from django.core.mail import send_mail
from django.db.models import Count, Q
from django.http import FileResponse, Http404, HttpResponse
from django.shortcuts import get_object_or_404, redirect, render
from django.urls import reverse
from django.utils.encoding import force_bytes
from django.utils.http import urlsafe_base64_encode
from django.views.decorators.http import require_POST

from accounts.password_change import OwnSetPasswordForm

from .. import registry, services
from .. import local_prices
from ..models import (
    LocalPriceReport,
    Municipality,
    OfficeStaff,
    ProducerSettings,
    ProducerVerification as PV,
    Province,
    Region,
    RegistryEntry,
    RegistryImport,
)
from .forms import (
    ActionForm, InviteStaffForm, LocalPriceForm, LocalPriceUploadForm, RegistryUploadForm, SettingsForm,
)

LOGIN_URL = 'producers_portal:login'


# ---------------------------------------------------------------------------
# Access
# ---------------------------------------------------------------------------

def mao_required(view):
    @wraps(view)
    def wrapper(request, *args, **kwargs):
        if not request.user.is_authenticated:
            return redirect(f"{reverse(LOGIN_URL)}?next={request.path}")
        membership = services.active_office_membership(request.user)
        if membership is None:
            if services.is_backup_reviewer(request.user):
                return redirect('producers_ops:queue')
            return render(request, 'producers/not_allowed.html', status=403)
        request.mao = membership  # the office membership (MAO, PAO or DA region)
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


def _scoped_towns(request):
    if request.portal == 'mao':
        return services.municipalities_for(request.mao)
    return Municipality.objects.all()


def _scoped_cases(request):
    qs = PV.objects.select_related('municipality', 'user', 'registry_entry__municipality')
    if request.portal == 'mao':
        qs = qs.filter(municipality__in=_scoped_towns(request))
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
        if caches['shared'].get(self._key(), 0) >= self.MAX_FAILURES:
            form = self.get_form()
            form.add_error(None, 'Too many tries. Wait 15 minutes, then try again.')
            return self.render_to_response(self.get_context_data(form=form), status=429)
        return super().post(request, *args, **kwargs)

    def form_invalid(self, form):
        key = self._key()
        shared = caches['shared']
        shared.set(key, shared.get(key, 0) + 1, self.WINDOW)
        return super().form_invalid(form)

    def get_default_redirect_url(self):
        if services.is_backup_reviewer(self.request.user):
            return reverse('producers_ops:queue')
        return reverse('producers_mao:queue')


class PortalSetPasswordView(auth_views.PasswordResetConfirmView):
    template_name = 'producers/set_password.html'
    # Choosing a password here also ends "choose your own password".
    form_class = OwnSetPasswordForm

    def get_success_url(self):
        return reverse(LOGIN_URL) + '?password_set=1'


# ---------------------------------------------------------------------------
# Queue, detail, actions (shared by both portals)
# ---------------------------------------------------------------------------

def _queue(request):
    services.escalate_overdue()
    cases = list(_scoped_cases(request).filter(status__in=PV.OPEN_STATUSES).order_by('submitted_at', 'id'))
    # Cases sitting with this level first (the admin's, or this office's), then the rest.
    mine = PV.Route.ADMIN if request.portal == 'ops' else {
        OfficeStaff.Level.MAO: PV.Route.MAO, OfficeStaff.Level.PAO: PV.Route.PAO,
    }.get(request.mao.level)
    cases.sort(key=lambda v: (v.route != mine, v.submitted_at))
    for v in cases:
        v.days_left = services.working_days_left(v)
    base = _scoped_cases(request)
    counts = {
        'waiting': len(cases),
        'escalated': sum(1 for v in cases if v.route == PV.Route.ADMIN),
        'with_pao': sum(1 for v in cases if v.route == PV.Route.PAO),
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
        history = history.filter(municipality__in=_scoped_towns(request))
    entry = v.registry_entry
    entry_in_scope = entry is not None and (
        request.portal == 'ops' or services.office_covers(request.mao, entry.municipality)
    )
    role = 'ADMIN' if request.portal == 'ops' else {
        OfficeStaff.Level.MAO: 'MAO', OfficeStaff.Level.PAO: 'PAO',
    }.get(request.mao.level, 'DA')
    return render(request, 'producers/detail.html', {
        'v': v, 'events': v.events.select_related('actor'), 'history': history,
        'days_left': services.working_days_left(v) if v.is_open else None,
        'evidence': services.provisional_evidence(v), 'ns': _ns(request), 'portal': request.portal,
        'can_verify': v.id_type in PV.REGISTRY_ID_TYPES,
        'mao': getattr(request, 'mao', None),
        'entry_in_scope': entry_in_scope,
        'can_send_up': v.is_open and role == v.route and role in ('MAO', 'PAO'),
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
        elif action == 'PHONE_CONFIRMED':
            services.confirm_phone(v, request.user, data.get('notes', ''))
        elif action in ('SEND_UP', 'SEND_TO_ADMIN'):
            services.send_up(v, request.user, data.get('notes', ''))
        else:
            services.decide(v, request.user, action, data.get('reason', ''), data.get('notes', ''))
    except services.NotAllowed:
        raise Http404
    except services.InvalidAction as exc:
        messages.error(request, str(exc))
        return redirect(f'{_ns(request)}:detail', pk=pk)
    messages.success(request, 'Saved.')
    if action in ('START_REVIEW', 'FIELD_VISIT', 'FIELD_VISIT_DONE', 'PHONE_CONFIRMED'):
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
    """Search + upload. Offices: towns in their area. Ops: any town."""
    ops = request.portal == 'ops'
    towns = _scoped_towns(request)
    form = RegistryUploadForm(request.POST or None, request.FILES or None, towns=towns, ops=ops)
    result = None
    if request.method == 'POST' and form.is_valid():
        town = form.cleaned_data['municipality']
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
        entries = entries.filter(municipality__in=towns)
    q = (request.GET.get('q') or '').strip()
    if q:
        number = services.normalise_reference(q)
        entries = entries.filter(
            Q(name_key__contains=services.name_key(q)) | (Q(reference_number__contains=number) if number else Q(pk__in=[]))
        )
    imports = RegistryImport.objects.select_related('municipality', 'uploaded_by')
    if not ops:
        imports = imports.filter(municipality__in=towns)
    return render(request, 'producers/registry.html', {
        'form': form, 'entries': entries[:100], 'total': entries.count(), 'q': q, 'result': result,
        'imports': imports[:10], 'ns': _ns(request), 'portal': request.portal, 'mao': getattr(request, 'mao', None),
    })


def _producers(request):
    qs = _scoped_cases(request).filter(status__in=PV.CLEARED_STATUSES).order_by('municipality__name', 'full_name')
    return render(request, 'producers/producers.html', {
        'cases': qs[:500], 'ns': _ns(request), 'portal': request.portal, 'mao': getattr(request, 'mao', None),
    })


def _prices(request):
    """Local market prices seen by the office: add one, upload a CSV, see recent ones."""
    towns = _scoped_towns(request)
    form = LocalPriceForm(request.POST if request.POST.get('do') == 'add' else None, towns=towns)
    upload = LocalPriceUploadForm(
        request.POST if request.POST.get('do') == 'upload' else None,
        request.FILES if request.POST.get('do') == 'upload' else None, towns=towns,
    )
    level = 'ADMIN' if request.portal == 'ops' else request.mao.level
    if request.method == 'POST' and request.POST.get('do') == 'add' and form.is_valid():
        local_prices.save_report(form.cleaned_data, request.user, level, LocalPriceReport.Source.PORTAL)
        messages.success(request, 'Price saved.')
        return redirect(f'{_ns(request)}:prices')
    if request.method == 'POST' and request.POST.get('do') == 'upload' and upload.is_valid():
        try:
            result = local_prices.import_csv(
                upload.cleaned_data['file'], upload.cleaned_data['municipality'], request.user, level,
            )
            messages.success(request, f"{result['saved']} prices saved, {len(result['errors'])} rows with problems.")
            for e in result['errors'][:10]:
                messages.warning(request, f"Line {e['line']}: {e['error']}")
        except local_prices.ImportRefused as exc:
            messages.error(request, str(exc))
        return redirect(f'{_ns(request)}:prices')
    from catalog.models import Commodity
    from prices.models import FetchRun, PriceObservation, PriceType

    reports = (
        LocalPriceReport.objects.filter(municipality__in=towns)
        .select_related('commodity', 'municipality', 'reported_by')[:200]
    )
    covered_ids = set(reports.values_list('commodity_id', flat=True))
    commodities = list(Commodity.objects.filter(is_active=True).order_by('sector', 'group', 'name_en'))

    # Attach latest DA retail & PSA farmgate prices from PriceObservation so
    # MAO/Ops staff see live reference prices alongside local town entries.
    latest_retail = {}
    latest_gate = {}
    for obs in PriceObservation.objects.filter(commodity__isnull=False).order_by('-date', '-id').only(
        'commodity_id', 'price_type', 'price_low', 'price_high', 'prevailing', 'unit', 'feed', 'date', 'market'
    )[:5000]:
        target = latest_retail if obs.price_type == PriceType.RETAIL else latest_gate
        if obs.commodity_id not in target:
            val = obs.prevailing or obs.price_high or obs.price_low
            rng = (
                f'₱{obs.price_low}–{obs.price_high}/{obs.unit}'
                if obs.price_low and obs.price_high and obs.price_low != obs.price_high
                else f'₱{val}/{obs.unit}' if val is not None else ''
            )
            target[obs.commodity_id] = f'{rng} ({obs.feed}, {obs.date:%b %d})'

    commodity_rows = [
        {
            'obj': c,
            'retail': latest_retail.get(c.id, ''),
            'farmgate': latest_gate.get(c.id, ''),
            'has_local': c.id in covered_ids,
        }
        for c in commodities
    ]
    last_fetch = FetchRun.objects.filter(ok=True).order_by('-finished_at').first()

    return render(request, 'producers/prices.html', {
        'form': form, 'upload': upload, 'reports': reports, 'commodities': commodity_rows,
        'last_fetch': last_fetch, 'ns': _ns(request), 'portal': request.portal,
        'mao': getattr(request, 'mao', None),
    })


def prices_template(request):
    if not request.user.is_authenticated or not (
        services.active_office_membership(request.user) or services.is_backup_reviewer(request.user)
    ):
        raise Http404
    response = HttpResponse(local_prices.template_csv(), content_type='text/csv')
    response['Content-Disposition'] = 'attachment; filename="local_prices_template.csv"'
    return response


def registry_template(request):
    if not request.user.is_authenticated or not (
        services.active_office_membership(request.user) or services.is_backup_reviewer(request.user)
    ):
        raise Http404
    response = HttpResponse(registry.template_csv(), content_type='text/csv')
    response['Content-Disposition'] = 'attachment; filename="official_list_template.csv"'
    return response


# Monthly summary, town ranking, assisted onboarding ----------------------

def _scope_label(request):
    if request.portal == 'mao':
        return request.mao.scope_name, request.mao.get_level_display()
    return 'All towns', 'BagsakAni'


def _dashboard(request):
    """Numbers for the office's area for one month; ?format=csv or pdf to download."""
    from admin_ui.reports import csv_response

    from .. import town_summary

    start = town_summary.month_start(request.GET.get('month'))
    towns = _scoped_towns(request)
    if request.portal == 'ops' and request.GET.get('town', '').isdigit():
        towns = towns.filter(pk=int(request.GET['town']))
    scope, office = _scope_label(request)
    if request.portal == 'ops' and towns.count() == 1:
        scope, office = str(towns.first()), 'Municipality'
    s = town_summary.summary(towns, start)
    fmt = request.GET.get('format')
    slug = f"bagsakani-summary-{s['month_value']}"
    if fmt == 'csv':
        return csv_response(f'{slug}.csv', town_summary.csv_sections(scope, s))
    if fmt == 'pdf':
        response = HttpResponse(town_summary.summary_pdf(scope, office, s), content_type='application/pdf')
        response['Content-Disposition'] = f'attachment; filename="{slug}.pdf"'
        return response
    return render(request, 'producers/dashboard.html', {
        's': s, 'scope': scope, 'ns': _ns(request), 'portal': request.portal, 'mao': getattr(request, 'mao', None),
        'towns': _scoped_towns(request).order_by('name')[:500] if request.portal == 'ops' else None,
        'town_id': request.GET.get('town', ''),
    })


def _ranking(request):
    from admin_ui.reports import csv_response

    from .. import town_summary

    start = town_summary.month_start(request.GET.get('month'))
    towns = town_summary.ranking_towns(getattr(request, 'mao', None), request.GET.get('province', ''))
    rows = town_summary.ranking(towns.order_by('name')[:300], start)
    if request.GET.get('format') == 'csv':
        return csv_response(f"bagsakani-town-ranking-{start:%Y-%m}.csv", [{
            'title': f'Towns by farmers on BagsakAni, {start:%B %Y}',
            'columns': ['Rank', 'Town', 'Province', 'Farmers verified', 'Farmers onboarded', 'Active stores'],
            'rows': [[r['rank'], r['town'], r['province'], r['farmers_verified'], r['farmers_onboarded'],
                      r['active_stores']] for r in rows]}])
    return render(request, 'producers/ranking.html', {
        'rows': rows, 'month': start.strftime('%B %Y'), 'month_value': start.strftime('%Y-%m'),
        'ns': _ns(request), 'portal': request.portal, 'mao': getattr(request, 'mao', None),
        'provinces': Province.objects.order_by('name') if request.portal == 'ops' else None,
        'province': request.GET.get('province', ''),
    })


def _assisted(request):
    """Start a store for a farmer; the farmer confirms it on their own account."""
    from .. import assisted
    from ..models import AssistedStore

    towns = _scoped_towns(request)
    if request.method == 'POST':
        town = towns.filter(pk=request.POST.get('municipality') or 0).first()
        if request.POST.get('do') == 'cancel':
            store = AssistedStore.objects.filter(pk=request.POST.get('id') or 0, municipality__in=towns,
                                                 status=AssistedStore.Status.STARTED).first()
            if store:
                store.status = AssistedStore.Status.CANCELLED
                store.save(update_fields=['status'])
                messages.success(request, 'Cancelled.')
            return redirect(f'{_ns(request)}:assisted')
        rows = [{'name': request.POST.get(f'name{i}', ''), 'unit': request.POST.get(f'unit{i}', 'kg'),
                 'price': request.POST.get(f'price{i}', ''), 'quantity': request.POST.get(f'qty{i}', '0'),
                 'commodity_id': request.POST.get(f'commodity{i}', '')} for i in range(1, assisted.MAX_PRODUCTS + 1)]
        if town is None:
            messages.error(request, 'Choose the town.')
        else:
            try:
                store = assisted.start(town, request.user, farmer_name=request.POST.get('farmer_name', ''),
                                       shop_name=request.POST.get('shop_name', ''),
                                       farmer_phone=request.POST.get('farmer_phone', ''),
                                       barangay=request.POST.get('barangay', ''), products=rows)
                messages.success(request, f'Store started. Give the farmer this code: {store.code}')
                return redirect(f'{_ns(request)}:assisted')
            except assisted.AssistedError as exc:
                messages.error(request, str(exc))
    from catalog.models import Commodity

    stores = AssistedStore.objects.filter(municipality__in=towns).select_related('municipality')[:200]
    return render(request, 'producers/assisted.html', {
        'stores': [(st, assisted.sms_link(st) if st.farmer_phone else '') for st in stores],
        'towns': towns.order_by('name')[:500], 'commodities': Commodity.objects.order_by('name_en')[:1000],
        'slots': range(1, 6), 'ns': _ns(request), 'portal': request.portal, 'mao': getattr(request, 'mao', None),
    })


# MAO portal --------------------------------------------------------------

mao_queue = mao_required(_queue)
mao_detail = mao_required(_detail)
mao_act = require_POST(mao_required(_act))
mao_file = mao_required(_file)
mao_registry = mao_required(_registry)
mao_producers = mao_required(_producers)
mao_prices = mao_required(_prices)
mao_dashboard = mao_required(_dashboard)
mao_ranking = mao_required(_ranking)
mao_assisted = mao_required(_assisted)

# Super admin backup -------------------------------------------------------

ops_queue = ops_required(_queue)
ops_detail = ops_required(_detail)
ops_act = require_POST(ops_required(_act))
ops_file = ops_required(_file)
ops_registry = ops_required(_registry)
ops_producers = ops_required(_producers)
ops_prices = ops_required(_prices)
ops_dashboard = ops_required(_dashboard)
ops_ranking = ops_required(_ranking)
ops_assisted = ops_required(_assisted)


@ops_required
def ops_municipalities(request):
    """Rollout switch per city / municipality, plus bulk open / close by province or region."""
    if request.method == 'POST':
        is_active = request.POST.get('is_active') == '1'
        word = 'open' if is_active else 'closed'
        if request.POST.get('do') == 'bulk':
            qs = Municipality.objects.all()
            if request.POST.get('province'):
                area = get_object_or_404(Province, pk=request.POST['province'])
                qs = qs.filter(psgc_province=area)
            elif request.POST.get('region'):
                area = get_object_or_404(Region, pk=request.POST['region'])
                qs = qs.filter(psgc_region=area)
            else:
                messages.error(request, 'Choose a province or a region.')
                return redirect('producers_ops:municipalities')
            count = qs.exclude(is_active=is_active).update(is_active=is_active)
            messages.success(request, f'{area}: {count} towns now {word} for producers.')
        else:
            town = get_object_or_404(Municipality, pk=request.POST.get('municipality'))
            town.is_active = is_active
            town.save(update_fields=['is_active', 'updated_at'])
            messages.success(request, f'{town.name}: {word} for producers.')
        return redirect(request.POST.get('next') or reverse('producers_ops:municipalities'))

    regions = Region.objects.annotate(
        towns=Count('municipalities', distinct=True),
        open_towns=Count('municipalities', filter=Q(municipalities__is_active=True), distinct=True),
    )
    region = Region.objects.filter(pk=request.GET.get('region')).first()
    province = Province.objects.filter(pk=request.GET.get('province')).first()
    q = (request.GET.get('q') or '').strip()
    towns = Municipality.objects.none()
    provinces = Province.objects.none()
    if region is not None:
        provinces = region.provinces.annotate(
            towns=Count('municipalities', distinct=True),
            open_towns=Count('municipalities', filter=Q(municipalities__is_active=True), distinct=True),
        )
    if province is not None or region is not None or q:
        towns = Municipality.objects.all()
        if province is not None:
            towns = towns.filter(psgc_province=province)
        elif region is not None:
            towns = towns.filter(psgc_region=region)
        if q:
            towns = towns.filter(name__icontains=q)
        towns = towns.annotate(
            staff=Count('office_staff', filter=Q(office_staff__is_active=True, office_staff__user__is_active=True), distinct=True),
            waiting=Count('producer_verifications', filter=Q(producer_verifications__status__in=PV.OPEN_STATUSES), distinct=True),
            listed=Count('registry_entries', distinct=True),
        ).order_by('province', 'name')[:400]
    return render(request, 'producers/ops_municipalities.html', {
        'regions': regions, 'region': region, 'provinces': provinces, 'province': province, 'q': q,
        'towns': towns, 'unplaced': Municipality.objects.filter(psgc_code='').count(),
        'ns': 'producers_ops', 'portal': 'ops',
    })


@ops_required
def ops_staff(request):
    form = InviteStaffForm(request.POST if request.POST.get('do') == 'invite' else None)
    invite_link = None
    if request.method == 'POST' and request.POST.get('do') == 'deactivate':
        member = get_object_or_404(OfficeStaff, pk=request.POST.get('member'))
        member.is_active = False
        member.save(update_fields=['is_active', 'updated_at'])
        messages.success(request, f'{member.user.email} can no longer use the office portal.')
        return redirect('producers_ops:staff')
    if request.method == 'POST' and request.POST.get('do') == 'invite' and form.is_valid():
        data = form.cleaned_data
        User = get_user_model()
        user = User.objects.filter(email__iexact=data['email']).first()
        if user is None:
            user = User.objects.create_user(email=data['email'], name=data['name'], password=None)
        OfficeStaff.objects.create(
            user=user, level=data['level'], role=data['role'], invited_by=request.user,
            municipality=data.get('municipality') if data['level'] == OfficeStaff.Level.MAO else None,
            province=data.get('province') if data['level'] == OfficeStaff.Level.PAO else None,
            region=data.get('region') if data['level'] == OfficeStaff.Level.DA_REGION else None,
        )
        area = data.get('municipality') or data.get('province') or data.get('region')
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
                f'Hello {data["name"]},\n\nYou were added as {OfficeStaff.Level(data["level"]).label} staff for {area} on BagsakAni.\n'
                f'Set your password here (the link works once):\n{invite_link}\n\n'
                f'Then sign in at {request.build_absolute_uri(reverse(LOGIN_URL))}\n',
                getattr(settings, 'DEFAULT_FROM_EMAIL', None), [user.email], fail_silently=False,
            )
            messages.success(request, f'Invitation emailed to {user.email}.')
        except Exception:
            messages.warning(request, 'The email could not be sent. Give the link below to the person directly.')
        form = InviteStaffForm()
    members = OfficeStaff.objects.select_related('user', 'municipality', 'province', 'region', 'invited_by').order_by(
        '-is_active', 'level', 'region__code', 'province__name', 'municipality__name',
    )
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
