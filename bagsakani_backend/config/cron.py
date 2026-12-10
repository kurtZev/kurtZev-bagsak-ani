"""
Timed jobs, called by the Cloudflare Worker's cron triggers (deploy_cf/).
The container has no cron of its own and sleeps when idle, so the Worker
wakes it and POSTs /internal/cron/<job>/ with the shared CRON_SECRET.
Only the jobs listed here can run; a job whose command isn't installed
answers 404 instead of failing the others.
"""
import hmac
import io
import logging

from django.conf import settings
from django.core.management import call_command
from django.core.management.base import CommandError
from django.http import JsonResponse
from django.views.decorators.csrf import csrf_exempt
from django.views.decorators.http import require_POST

logger = logging.getLogger(__name__)

JOBS = {
    # DA daily feeds only; PSA farmgate (slow, monthly data) runs weekly.
    'fetch-prices': [('fetch_prices', ['--feed', f]) for f in ('da_ncr', 'da_car', 'da_r2', 'da_r3', 'da_r4b', 'da_r6')],
    # Monday 11:00 Manila: also the Managed by SmartPath weekly note (does nothing while it is off).
    'fetch-prices-psa': [('fetch_prices', ['--feed', 'psa']), ('managed_weekly_summary', [])],
    'escalate-verifications': [('escalate_producer_verifications', [])],
    'run-matching': [('run_matching', [])],
    # Same Worker trigger: holds, unpaid online orders, held money due to farmers.
    'release-holds': [('release_expired_holds', []), ('expire_unpaid_orders', []), ('delivery_sweep', []), ('release_escrow', []),
                      ('women_sync', [])],
    # One-off after the first deploy; every command in it is idempotent.
    'bootstrap': [('bootstrap_site', [])],
}


@csrf_exempt
@require_POST
def run_cron(request, job):
    secret = getattr(settings, 'CRON_SECRET', '')
    given = request.headers.get('X-Cron-Secret', '')
    if not secret or not hmac.compare_digest(secret, given):
        return JsonResponse({'error': 'forbidden'}, status=403)
    steps = JOBS.get(job)
    if steps is None:
        return JsonResponse({'error': 'unknown job'}, status=404)
    results = {}
    status = 200
    for command, args in steps:
        out = io.StringIO()
        try:
            call_command(command, *args, stdout=out)
            results[command] = 'ok'
        except CommandError as exc:
            # "Unknown command": that part of the app isn't deployed yet.
            results[command] = f'skipped: {exc}'
        except Exception:  # noqa: BLE001 - one job's failure is reported, not raised
            logger.exception('cron job %s/%s failed', job, command)
            results[command] = 'failed'
            status = 500
    return JsonResponse({'job': job, 'results': results}, status=status)
