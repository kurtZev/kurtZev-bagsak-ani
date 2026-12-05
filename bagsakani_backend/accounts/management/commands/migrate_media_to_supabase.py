"""
One-time (re-runnable) upload of the local media/ folder to Supabase Storage.

Walks MEDIA_ROOT and copies every file to Supabase under the exact same
relative path (e.g. media/products/egg.jpg -> "products/egg.jpg" in the
'media' bucket), so it lines up with the paths already stored in the
database. seller_verifications/ goes to the private bucket instead of the
public one; everything else goes to the public 'media' bucket.

Never touches the database and never deletes anything locally - this is
purely "copy what's already on disk up to Supabase" so existing uploads keep
working once the app switches over to Supabase-backed storage.
"""
from django.conf import settings
from django.core.files.base import File
from django.core.management.base import BaseCommand, CommandError

from config.storage_backends import SupabasePublicStorage, SupabaseVerificationStorage


class Command(BaseCommand):
    help = (
        'Uploads every file currently under MEDIA_ROOT to Supabase Storage, '
        'preserving folder structure. Local files and the database are never '
        'modified.'
    )

    def add_arguments(self, parser):
        parser.add_argument(
            '--dry-run',
            action='store_true',
            help='List what would be uploaded without actually uploading anything.',
        )
        parser.add_argument(
            '--overwrite',
            action='store_true',
            help='Re-upload and replace files that already exist in Supabase Storage.',
        )

    def handle(self, *args, **options):
        if not settings.SUPABASE_STORAGE_CONFIGURED:
            raise CommandError(
                'Supabase Storage is not configured. Set SUPABASE_URL, '
                'SUPABASE_S3_ENDPOINT, SUPABASE_STORAGE_ACCESS_KEY and '
                'SUPABASE_STORAGE_SECRET_KEY in bagsakani_backend/.env first.'
            )

        media_root = settings.MEDIA_ROOT
        if not media_root.exists():
            self.stdout.write(self.style.WARNING(f'{media_root} does not exist - nothing to migrate.'))
            return

        dry_run = options['dry_run']
        overwrite = options['overwrite']

        public_storage = SupabasePublicStorage()
        verification_storage = SupabaseVerificationStorage()

        uploaded = skipped = failed = 0

        for local_path in sorted(media_root.rglob('*')):
            if not local_path.is_file():
                continue

            relative_path = local_path.relative_to(media_root).as_posix()
            storage = (
                verification_storage
                if relative_path.startswith('seller_verifications/')
                else public_storage
            )
            bucket_label = (
                settings.SUPABASE_VERIFICATION_BUCKET
                if storage is verification_storage
                else settings.SUPABASE_STORAGE_BUCKET
            )

            try:
                exists = storage.exists(relative_path)
            except Exception as exc:
                failed += 1
                self.stderr.write(self.style.ERROR(
                    f'  FAILED to check {bucket_label}/{relative_path}: {exc}'
                ))
                continue

            if exists and not overwrite:
                skipped += 1
                self.stdout.write(f'  SKIP   {bucket_label}/{relative_path} (already present)')
                continue

            if dry_run:
                action = 'REPLACE' if exists else 'UPLOAD'
                self.stdout.write(f'  {action} {bucket_label}/{relative_path} (dry run)')
                continue

            try:
                if exists and overwrite:
                    storage.delete(relative_path)
                with open(local_path, 'rb') as fh:
                    saved_name = storage.save(relative_path, File(fh))
                if saved_name != relative_path:
                    # Should not happen once exists()/delete() above are
                    # honoured, but surfaced loudly rather than silently
                    # storing a path that would not match the database.
                    self.stderr.write(self.style.ERROR(
                        f'  MISMATCH {bucket_label}/{relative_path} saved as {saved_name} - '
                        'remove the object in Supabase and re-run.'
                    ))
                    failed += 1
                    continue
                uploaded += 1
                self.stdout.write(self.style.SUCCESS(f'  OK     {bucket_label}/{relative_path}'))
            except Exception as exc:
                failed += 1
                self.stderr.write(self.style.ERROR(
                    f'  FAILED {bucket_label}/{relative_path}: {exc}'
                ))

        self.stdout.write('')
        summary = f'Uploaded: {uploaded}  Skipped (already present): {skipped}  Failed: {failed}'
        if dry_run:
            self.stdout.write(self.style.WARNING(f'DRY RUN - {summary}'))
        elif failed:
            self.stdout.write(self.style.ERROR(summary))
        else:
            self.stdout.write(self.style.SUCCESS(summary))
