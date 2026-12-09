#!/bin/sh
# Container start: bring the schema up to date, run first-time setup in the
# background (it only does what is missing), then serve HTTP + WebSocket
# (chat) with daphne.
set -e
python manage.py migrate --noinput
python manage.py createcachetable
(python manage.py bootstrap_site || echo "bootstrap_site failed") &
exec daphne -b 0.0.0.0 -p "${PORT:-8080}" --proxy-headers config.asgi:application
