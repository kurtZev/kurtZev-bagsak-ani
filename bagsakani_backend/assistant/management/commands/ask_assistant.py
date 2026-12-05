import json

from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand, CommandError

from assistant.router import AssistantError, handle_message


class Command(BaseCommand):
    help = "Send one message to the AI assistant as a given user (real LLM calls; that user's permissions)."

    def add_arguments(self, parser):
        parser.add_argument('message')
        parser.add_argument('--user', required=True, help='Email of the account to act as.')
        parser.add_argument('--json', action='store_true', help='Print the full API-shaped reply.')

    def handle(self, *args, **options):
        user = get_user_model().objects.filter(email__iexact=options['user']).first()
        if user is None:
            raise CommandError('No user with that email.')
        try:
            reply = handle_message(user, options['message'])
        except AssistantError as exc:
            raise CommandError(f'{exc.code}: {exc.user_message}')
        if options['json']:
            self.stdout.write(json.dumps(reply.to_dict(), indent=2, ensure_ascii=False, default=str))
            return
        self.stdout.write(self.style.SUCCESS(f'[{reply.status} / {reply.intent}]') + f' {reply.reply}')
        if reply.general_information:
            self.stdout.write(f'General information (not BagsakAni data): {reply.general_information}')
        if reply.clarification and reply.clarification['options']:
            self.stdout.write('Options: ' + ' | '.join(reply.clarification['options']))
        for step in reply.route:
            self.stdout.write(f"  tool {step['tool']} ({step['category']}): "
                              f"{'ok ' + str(step['data_status']) if step['ok'] else 'error ' + str(step['error'])}")
        self.stdout.write(f'  verified={reply.verified} {reply.elapsed_ms}ms')
