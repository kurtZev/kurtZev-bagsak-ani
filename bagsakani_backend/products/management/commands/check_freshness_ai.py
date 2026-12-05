"""
Diagnoses the AI freshness scanner in the environment it runs in (e.g. the
Render shell):

    python manage.py check_freshness_ai            # configuration + model availability
    python manage.py check_freshness_ai --live     # plus one real Gemini request

Prints whether GEMINI_API_KEY is set (never its value), the SDK version, and
whether each configured model is reachable. ``--live`` sends one generated
test picture (no product in it) through the real scanner, which should come
back "Product undetected"; it uses the API quota but no seller's scan.
Nothing is written to the database.
"""
import io

from django.conf import settings
from django.core.management.base import BaseCommand

from ai_services import freshness_service as fs


class Command(BaseCommand):
    help = 'Checks the Gemini configuration used by the AI freshness scanner.'

    def add_arguments(self, parser):
        parser.add_argument('--live', action='store_true', help='Also send one real scan request.')

    def handle(self, *args, **options):
        ok = True
        key = getattr(settings, 'GEMINI_API_KEY', '')
        self.stdout.write(f'GEMINI_API_KEY set: {"yes" if key else "NO"}')
        if not key:
            self.stdout.write(self.style.ERROR(
                'Set GEMINI_API_KEY in the server environment (Render -> Environment).'))
            return

        try:
            from google import genai
            from google.genai import errors as genai_errors
            self.stdout.write(f'google-genai version: {genai.__version__}')
        except ImportError:
            self.stdout.write(self.style.ERROR('google-genai is not installed (see requirements.txt).'))
            return

        models = fs.candidate_models()
        self.stdout.write(f'Models (in order): {", ".join(models)}')
        self.stdout.write(f'Timeouts: {settings.GEMINI_REQUEST_TIMEOUT_SECONDS}s per request, '
                          f'{settings.GEMINI_TOTAL_TIMEOUT_SECONDS}s per scan')

        client = fs._build_client()
        for name in models:
            try:
                model = client.models.get(model=name)
                # Existence only: an overloaded model still answers this call.
                self.stdout.write(self.style.SUCCESS(f'  {name}: found ({model.display_name})'))
            except genai_errors.APIError as exc:
                ok = False
                self.stdout.write(self.style.ERROR(
                    f'  {name}: HTTP {exc.code} {exc.status} - {fs._redact(exc.message, limit=160)}'))
            except Exception as exc:  # network problems
                ok = False
                self.stdout.write(self.style.ERROR(f'  {name}: {type(exc).__name__}'))

        if options['live']:
            from PIL import Image, ImageDraw

            img = Image.new('RGB', (480, 320), (240, 240, 240))
            draw = ImageDraw.Draw(img)
            for y in range(20, 300, 30):
                draw.text((20, y), 'BagsakAni scanner self-test - no product here', fill=(20, 20, 20))
            buf = io.BytesIO()
            img.save(buf, 'JPEG')
            try:
                result = fs.assess_freshness(buf.getvalue(), client=client)
                ok = False
                self.stdout.write(self.style.WARNING(
                    f'Live scan: a product was reported in a text-only picture ({result.detected_product}).'))
            except fs.FreshnessProductUndetectedError as exc:
                self.stdout.write(self.style.SUCCESS(
                    f'Live scan: OK - Gemini answered and correctly reported no product ({exc.model_version}).'))
            except fs.FreshnessServiceError as exc:
                ok = False
                self.stdout.write(self.style.ERROR(f'Live scan failed: {exc.code} - {exc.details or exc.user_message}'))

        if ok:
            self.stdout.write(self.style.SUCCESS('Freshness scanner configuration looks good.'))
        else:
            self.stdout.write(self.style.WARNING('Some checks failed; see above and the server log.'))
