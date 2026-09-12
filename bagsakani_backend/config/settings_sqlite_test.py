"""
QA-only settings override: run against local db.sqlite3 instead of Postgres/Supabase.
Not used by the app in normal operation - only for manual functional testing.
"""
from .settings import *  # noqa

DATABASES = {
    'default': {
        'ENGINE': 'django.db.backends.sqlite3',
        'NAME': BASE_DIR / 'db.sqlite3',
    }
}
