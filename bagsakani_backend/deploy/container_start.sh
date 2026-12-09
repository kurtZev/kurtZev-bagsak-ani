#!/bin/sh
# Container start: bring the schema up to date, then serve HTTP + WebSocket
# (chat) with daphne. Seeds run through the "bootstrap" cron job, not here,
# so a restart never re-imports anything.
set -e
python manage.py migrate --noinput
python manage.py createcachetable
exec daphne -b 0.0.0.0 -p "${PORT:-8080}" --proxy-headers config.asgi:application
