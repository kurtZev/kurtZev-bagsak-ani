"""Postgres refuses FOR UPDATE over an outer join (a nullable select_related),
and SQLite (the test database) ignores FOR UPDATE, so tests never see it. It
broke /ops/producers/ in production. Lock the main row only: of=('self',)."""
import pathlib
import re

from django.conf import settings
from django.test import SimpleTestCase

LOCK_THEN_JOIN = re.compile(r"select_for_update\(\s*\)\s*\.\s*select_related\(")
JOIN_THEN_LOCK = re.compile(r"select_related\([^)]*\)\s*\.\s*select_for_update\(\s*\)")


class RowLockShapeTests(SimpleTestCase):
    def test_no_lock_over_a_join_without_of_self(self):
        root = pathlib.Path(settings.BASE_DIR)
        bad = []
        for path in root.rglob('*.py'):
            if '.venv' in path.parts or 'migrations' in path.parts:
                continue
            text = path.read_text(encoding='utf-8', errors='ignore')
            for rx in (LOCK_THEN_JOIN, JOIN_THEN_LOCK):
                for m in rx.finditer(text):
                    bad.append(f"{path.relative_to(root)}:{text.count(chr(10), 0, m.start()) + 1}")
        self.assertEqual(bad, [], "use select_for_update(of=('self',)) with select_related: " + ', '.join(bad))
