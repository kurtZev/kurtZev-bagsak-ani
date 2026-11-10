import json

from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand, CommandError

from knowledge_base.answering import RAGError, answer_question
from knowledge_base.models import Audience
from knowledge_base.retrieval import audiences_for_user

_AUDIENCES = {
    'public': {Audience.PUBLIC},
    'seller': {Audience.PUBLIC, Audience.SELLER},
    'admin': {Audience.PUBLIC, Audience.SELLER, Audience.ADMIN},
}


class Command(BaseCommand):
    help = 'Ask the RAG assistant a question from the command line (real embedding + LLM calls).'

    def add_arguments(self, parser):
        parser.add_argument('question')
        who = parser.add_mutually_exclusive_group()
        who.add_argument('--as', dest='audience', choices=sorted(_AUDIENCES), default='public',
                         help='Simulated access level (default: public).')
        who.add_argument('--user', help="Use this account's real permissions (email).")
        parser.add_argument('--top-k', type=int)
        parser.add_argument('--min-score', type=float)
        parser.add_argument('--category')
        parser.add_argument('--json', action='store_true', help='Print the raw API-shaped result.')

    def handle(self, *args, **options):
        if options['user']:
            user = get_user_model().objects.filter(email__iexact=options['user']).first()
            if user is None:
                raise CommandError('No user with that email.')
            audiences = audiences_for_user(user)
        else:
            audiences = _AUDIENCES[options['audience']]

        try:
            result = answer_question(options['question'], audiences, top_k=options['top_k'],
                                     min_score=options['min_score'], category=options['category'])
        except RAGError as exc:
            raise CommandError(f'{exc.code}: {exc.user_message}')

        if options['json']:
            self.stdout.write(json.dumps(result.to_dict(), indent=2, ensure_ascii=False))
            return

        self.stdout.write(self.style.SUCCESS(f'[{result.status}]') + f' {result.answer}')
        if result.general_information:
            self.stdout.write(f'\nGeneral information (not from BagsakAni documentation): {result.general_information}')
        if result.documents_conflict:
            self.stdout.write(self.style.WARNING('Note: the documentation sources disagree.'))
        for ref in result.sources:
            label = ref.section if ref.section.startswith(ref.title) else ' > '.join(filter(None, [ref.title, ref.section]))
            self.stdout.write(f'  Source {ref.id}: {label} (score {ref.score:.3f})')
        self.stdout.write(f'\naudiences={sorted(str(a) for a in audiences)} retrieved={result.retrieved_count} '
                          f'context={result.context_count} llm_called={result.llm_called} '
                          f'model={result.model or "-"} {result.elapsed_ms}ms')
