from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db import connection
from django.db.models import Count

from ai_services.embeddings import EmbeddingError, get_embedding_provider
from knowledge_base.ingestion import documents_root
from knowledge_base.models import KnowledgeChunk, KnowledgeDocument


class Command(BaseCommand):
    help = 'Report pgvector support, embedding configuration and index status. Read-only.'

    def add_arguments(self, parser):
        parser.add_argument('--live', action='store_true',
                            help='Also embed one short test sentence (makes one API call).')

    def handle(self, *args, **options):
        ok = True
        self.stdout.write(f'Database: {connection.vendor}')
        if connection.vendor == 'postgresql':
            with connection.cursor() as cursor:
                cursor.execute("SELECT default_version, installed_version FROM pg_available_extensions WHERE name = 'vector'")
                row = cursor.fetchone()
            if row is None:
                ok = False
                self.stdout.write(self.style.ERROR('  pgvector: NOT available on this server.'))
            elif row[1] is None:
                ok = False
                self.stdout.write(self.style.WARNING(
                    f'  pgvector {row[0]} is available but not installed. Run: python manage.py migrate knowledge_base'))
            else:
                self.stdout.write(self.style.SUCCESS(f'  pgvector {row[1]} installed.'))
        else:
            self.stdout.write('  Not PostgreSQL: similarity search runs in Python (fine for tests only).')

        root = documents_root()
        self.stdout.write(f'Documents folder: {root} ({"found" if root.is_dir() else "MISSING"})')
        ok = ok and root.is_dir()

        key_set = bool(getattr(settings, 'AI_EMBEDDING_API_KEY', ''))
        self.stdout.write(f'Embedding provider: {settings.AI_EMBEDDING_PROVIDER or "(not set)"}; '
                          f'model: {settings.AI_EMBEDDING_MODEL or "(not set)"}; '
                          f'dimensions: {settings.AI_EMBEDDING_DIMENSIONS}; API key: {"set" if key_set else "not set"}')
        try:
            provider = get_embedding_provider()
            self.stdout.write(self.style.SUCCESS(f'  Provider ready: {provider.identity}'))
        except EmbeddingError as exc:
            ok = False
            provider = None
            self.stdout.write(self.style.ERROR(f'  {exc}'))

        if options['live'] and provider is not None:
            try:
                vector = provider.embed_query('How do I pay for my order?')
                self.stdout.write(self.style.SUCCESS(f'  Live test: received {len(vector)} dimensions.'))
            except EmbeddingError as exc:
                ok = False
                self.stdout.write(self.style.ERROR(f'  Live test failed: {exc}'))

        try:
            by_status = dict(KnowledgeDocument.objects.values_list('status').annotate(n=Count('id')))
            by_model = dict(KnowledgeChunk.objects.values_list('embedding_model').annotate(n=Count('id')))
        except Exception as exc:  # table missing before migrate
            raise CommandError(f'Knowledge-base tables are not available ({type(exc).__name__}). Run migrate first.')
        self.stdout.write(f'Documents by status: {by_status or "none"}')
        self.stdout.write(f'Chunks by embedding model: {by_model or "none"}')
        if provider is not None and by_model and provider.identity not in by_model:
            self.stdout.write(self.style.WARNING(
                '  No chunks match the configured provider; run ingest_knowledge_base to re-embed.'))

        if not ok:
            raise CommandError('Knowledge base is not ready; see above.')
        self.stdout.write(self.style.SUCCESS('Knowledge base ready.'))
