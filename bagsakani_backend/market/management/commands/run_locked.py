"""
python manage.py run_locked <command> [args...]

Runs another management command while holding a Postgres advisory lock, so
when several server copies start at once only one runs `migrate` (or the
first-time setup) and the others wait, then find nothing left to do.

The lock is taken on its own short-lived connection in *session* mode
(Supabase's 5432 pooler, or the database's own port). A session lock on the
6543 transaction pooler would be handed back to the pool with the lock still
held, so it is never taken there. If the lock connection cannot be opened the
command still runs, exactly as it did before this lock existed: a failed
migration race then only fails that copy's start, and it retries.
"""

import os
import sys

from django.conf import settings
from django.core.management import call_command
from django.core.management.base import BaseCommand

LOCK_KEY = 7_212_026  # any fixed number, private to this app


def _lock_connection():
    import psycopg

    db = settings.DATABASES['default']
    if not db['ENGINE'].endswith('postgresql'):
        return None
    port = str(db.get('PORT') or '5432')
    lock_port = os.getenv('DB_LOCK_PORT') or ('5432' if port == '6543' else port)
    return psycopg.connect(
        host=db.get('HOST') or None, port=lock_port, dbname=db.get('NAME'),
        user=db.get('USER'), password=db.get('PASSWORD'),
        sslmode=db.get('OPTIONS', {}).get('sslmode', 'prefer'),
        connect_timeout=10, autocommit=True,
    )


class Command(BaseCommand):
    help = 'Run a management command under a cluster-wide advisory lock.'

    def add_arguments(self, parser):
        parser.add_argument('command')
        parser.add_argument('args', nargs='*')

    def run_from_argv(self, argv):
        # Pass the wrapped command's own options (e.g. --noinput) through
        # untouched instead of parsing them here.
        if len(argv) < 3:
            sys.stderr.write('usage: manage.py run_locked <command> [args...]\n')
            sys.exit(2)
        self.execute_wrapped(argv[2], argv[3:])

    def handle(self, *args, **options):  # pragma: no cover - run_from_argv is the entry
        self.execute_wrapped(options['command'], list(options['args']))

    def execute_wrapped(self, name, rest):
        conn = None
        try:
            conn = _lock_connection()
        except Exception as exc:  # noqa: BLE001 -- never block start on the lock
            sys.stderr.write(f'run_locked: no lock connection ({exc.__class__.__name__}); running unlocked\n')
        try:
            if conn is not None:
                conn.execute('SELECT pg_advisory_lock(%s)', [LOCK_KEY])
            call_command(name, *rest)
        finally:
            if conn is not None:
                try:
                    conn.execute('SELECT pg_advisory_unlock(%s)', [LOCK_KEY])
                finally:
                    conn.close()
