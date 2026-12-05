from django.core.management.base import BaseCommand, CommandError

from ai_services.embeddings import EmbeddingError
from knowledge_base.models import Audience
from knowledge_base.retrieval import RetrievalError, search

_AUDIENCES = {
    'public': {Audience.PUBLIC},
    'seller': {Audience.PUBLIC, Audience.SELLER},
    'admin': {Audience.PUBLIC, Audience.SELLER, Audience.ADMIN},
}


class Command(BaseCommand):
    help = 'Search the knowledge base the way the assistant will, as a given audience.'

    def add_arguments(self, parser):
        parser.add_argument('query', help='The question, in quotes.')
        parser.add_argument('--as', dest='audience', choices=sorted(_AUDIENCES), default='public',
                            help='Whose access to simulate (default: public).')
        parser.add_argument('--top-k', type=int, default=None)
        parser.add_argument('--min-score', type=float, default=None)
        parser.add_argument('--category', default=None)
        parser.add_argument('--full', action='store_true', help='Print whole chunks instead of a preview.')

    def handle(self, *args, **options):
        try:
            results = search(options['query'], _AUDIENCES[options['audience']], top_k=options['top_k'],
                             category=options['category'], min_score=options['min_score'])
        except (RetrievalError, EmbeddingError) as exc:
            raise CommandError(str(exc))

        if not results:
            self.stdout.write('No relevant documents found.')
            return
        for rank, r in enumerate(results, start=1):
            self.stdout.write(self.style.SUCCESS(f'{rank}. [{r.score:.3f}] {r.citation()}'))
            self.stdout.write(f'   {r.audience} · {r.category} · {r.source_path} · chunk {r.chunk_index}')
            text = r.content if options['full'] else r.content[:300] + ('…' if len(r.content) > 300 else '')
            self.stdout.write('   ' + text.replace('\n', '\n   '))
