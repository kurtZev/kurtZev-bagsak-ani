"""
Copies chat photos uploaded before chat.0004 from the public media bucket
into the private chat storage (config.storage_backends.get_chat_storage).

    python manage.py move_chat_images_private                 # dry run: counts only
    python manage.py move_chat_images_private --apply         # copy
    python manage.py move_chat_images_private --apply --delete-public

Run it right after deploying chat.0004: until a photo is copied, its message
points at the private bucket where the object does not exist yet, so it shows
as a broken image. Safe to re-run: photos already in private storage are
skipped. Public copies are only deleted with --delete-public, and only after
the private copy was written. Never prints URLs or file contents.
"""
from django.conf import settings
from django.core.files.base import ContentFile
from django.core.files.storage import default_storage
from django.core.management.base import BaseCommand, CommandError

from chat.models import Message
from config.storage_backends import get_chat_storage


class Command(BaseCommand):
    help = 'Move chat photos from the public media bucket to private chat storage.'

    def add_arguments(self, parser):
        parser.add_argument('--apply', action='store_true', help='Copy the files (default: dry run).')
        parser.add_argument('--delete-public', action='store_true',
                            help='After a successful copy, delete the public object.')

    def handle(self, *args, apply=False, delete_public=False, **options):
        if not (getattr(settings, 'USE_SUPABASE_STORAGE', False) or getattr(settings, 'USE_R2_STORAGE', False)):
            raise CommandError('Supabase Storage is not configured; local uploads need no move.')
        if delete_public and not apply:
            raise CommandError('--delete-public needs --apply.')

        public, private = default_storage, get_chat_storage()
        counts = {'already_private': 0, 'copied': 0, 'missing': 0, 'deleted_public': 0, 'failed': 0}

        messages = Message.objects.exclude(image='').exclude(image__isnull=True).only('id', 'image')
        for message in messages.iterator():
            name = message.image.name
            try:
                if private.exists(name):
                    counts['already_private'] += 1
                    in_private = True
                elif not public.exists(name):
                    counts['missing'] += 1
                    continue
                else:
                    in_private = False
                    if apply:
                        with public.open(name, 'rb') as source:
                            saved = private.save(name, ContentFile(source.read()))
                        if saved != name:
                            Message.objects.filter(pk=message.pk).update(image=saved)
                        counts['copied'] += 1
                        in_private = True
                    else:
                        counts['copied'] += 1  # would copy
                if apply and delete_public and in_private and public.exists(name):
                    public.delete(name)
                    counts['deleted_public'] += 1
            except Exception as exc:  # noqa: BLE001 -- report and continue with the rest
                counts['failed'] += 1
                self.stderr.write(f'Message {message.pk}: {type(exc).__name__}')

        mode = 'Applied' if apply else 'Dry run (nothing written)'
        self.stdout.write(f'{mode}: ' + ', '.join(f'{k}={v}' for k, v in counts.items()))
