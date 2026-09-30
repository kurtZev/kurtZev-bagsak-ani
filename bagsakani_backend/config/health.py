"""Liveness endpoint for external uptime pingers (keeps Render's free instance warm)."""

from django.http import JsonResponse
from django.views.decorators.http import require_safe


# Plain Django view, not DRF: skips JWT auth and throttling (whose cache is a
# database table). Touches no database, Firebase, Supabase or Redis, so it
# answers as soon as the process is up.
@require_safe
def healthz(request):
    return JsonResponse({'status': 'ok'})
