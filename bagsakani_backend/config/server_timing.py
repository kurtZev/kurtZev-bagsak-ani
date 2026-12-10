"""
Server-Timing header on every response: total time spent in Django and the
time and number of database queries, e.g.

    Server-Timing: app;dur=412, db;dur=371;desc="3 queries"

Browsers show it in the Network panel (Timing tab), so a slow screen can be
diagnosed without logs: a large ``db`` share means the database is far away
or too many queries are made; a large ``app`` share without ``db`` means
Python work. No user data is included, only timings and a count.
"""
import time

from django.db import connections


class ServerTimingMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        stats = {'count': 0, 'seconds': 0.0}

        def timed(execute, sql, params, many, context):
            started = time.perf_counter()
            try:
                return execute(sql, params, many, context)
            finally:
                stats['count'] += 1
                stats['seconds'] += time.perf_counter() - started

        started = time.perf_counter()
        with connections['default'].execute_wrapper(timed):
            response = self.get_response(request)
        total_ms = (time.perf_counter() - started) * 1000
        db_ms = stats['seconds'] * 1000
        response['Server-Timing'] = (
            f'app;dur={total_ms:.0f}, db;dur={db_ms:.0f};desc="{stats["count"]} queries"'
        )
        return response
