from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from ai_services.embeddings import EmbeddingError
from knowledge_base.ingestion import KnowledgeBaseIngestor


class Command(BaseCommand):
    help = (
        'Index the knowledge-base documents folder (AI_KB_DOCUMENTS_DIR): extract text, chunk it, '
        'embed new chunks and store them. Unchanged files are skipped without API calls.'
    )

    def add_arguments(self, parser):
        parser.add_argument('paths', nargs='*', help='Files or folders inside the documents folder (default: all).')
        parser.add_argument('--force', action='store_true',
                            help='Re-process files even if unchanged (vectors of unchanged chunks are still reused).')
        parser.add_argument('--dry-run', action='store_true',
                            help='Extract and chunk only. No embedding calls and no database writes.')
        parser.add_argument('--prune', action='store_true',
                            help='Delete indexed documents whose source file no longer exists.')

    def handle(self, *args, **options):
        ingestor = KnowledgeBaseIngestor(force=options['force'], dry_run=options['dry_run'])
        if not options['dry_run']:
            try:
                identity = ingestor.provider.identity
            except EmbeddingError as exc:
                raise CommandError(str(exc))
            self.stdout.write(f'Embedding provider: {identity}')
        self.stdout.write(f'Documents folder:   {ingestor.root}')

        try:
            summary = ingestor.run([Path(p) for p in options['paths']] or None, prune=options['prune'])
        except FileNotFoundError as exc:
            raise CommandError(str(exc))

        styles = {'indexed': self.style.SUCCESS, 'would_index': self.style.SUCCESS,
                  'unchanged': lambda s: s, 'failed': self.style.ERROR,
                  'rejected': self.style.ERROR, 'no_text': self.style.WARNING, 'skipped': self.style.WARNING}
        for result in summary.results:
            line = f'  {result.action:<11} {result.source_path}'
            if result.action in ('indexed', 'would_index', 'unchanged'):
                line += f'  [{result.chunks} chunks'
                if result.action == 'indexed':
                    line += f', {result.embedded} embedded, {result.reused} reused'
                line += ']'
            if result.detail:
                line += f'  — {result.detail}'
            self.stdout.write(styles.get(result.action, lambda s: s)(line))

        for path in summary.pruned:
            self.stdout.write(self.style.WARNING(f'  pruned      {path}'))
        if summary.orphaned:
            self.stdout.write(self.style.WARNING(
                f'{len(summary.orphaned)} indexed document(s) have no source file any more '
                f'(run with --prune to remove): ' + ', '.join(summary.orphaned)))

        counts = ', '.join(f'{a}={summary.count(a)}' for a in
                           ('indexed', 'would_index', 'unchanged', 'skipped', 'no_text', 'rejected', 'failed')
                           if summary.count(a))
        self.stdout.write(f'Done: {counts or "no files found"}.')
        if summary.has_failures:
            raise CommandError('Some documents failed; see above. Previously indexed versions were kept.')
