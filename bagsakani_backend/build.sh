#!/usr/bin/env bash
# Render build command. Exit on the first failing step so a broken migration
# or a missing dependency fails the deploy instead of booting a half-set-up app.
set -o errexit

pip install -r requirements.txt
python manage.py collectstatic --no-input
python manage.py migrate
# Rate-limit counter table, used when REDIS_URL is not set. Idempotent.
python manage.py createcachetable
python manage.py seed_categories
