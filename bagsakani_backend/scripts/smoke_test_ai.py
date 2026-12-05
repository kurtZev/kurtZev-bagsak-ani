#!/usr/bin/env python3
"""
Post-deploy smoke test for BagsakAni AI (and the existing APIs it must not break).

Run it from your own computer after a Render deploy. It only talks to the
public HTTP API, using a TEST account's email and password:

    SMOKE_EMAIL=you+smoke@example.com SMOKE_PASSWORD=... \\
        python bagsakani_backend/scripts/smoke_test_ai.py --base-url https://bagsakani-backend.onrender.com

    # No AI provider calls (costs nothing, checks wiring and security only):
    python bagsakani_backend/scripts/smoke_test_ai.py --base-url ... --skip-ai

If SMOKE_PASSWORD is not set the password is asked for (not echoed). Tokens
and passwords are never printed. Writes: one AI conversation in the test
account, which the script deletes again at the end. Exit code 0 = all passed.

Needs only `requests` (already in requirements.txt).
"""
import argparse
import getpass
import os
import sys
import time
import uuid
from dataclasses import dataclass, field
from typing import Callable, List, Optional

import requests


@dataclass
class Check:
    name: str
    ok: bool
    detail: str = ''
    seconds: float = 0.0


@dataclass
class SmokeTest:
    base_url: str
    email: str
    password: str
    skip_ai: bool = False
    timeout: float = 120.0
    session: requests.Session = field(default_factory=requests.Session)
    results: List[Check] = field(default_factory=list)
    _token: Optional[str] = None

    def url(self, path):
        return self.base_url.rstrip('/') + path

    def auth(self):
        return {'Authorization': f'Bearer {self._token}'} if self._token else {}

    def check(self, name, fn: Callable[[], str]):
        started = time.monotonic()
        try:
            detail = fn() or ''
            self.results.append(Check(name, True, detail, time.monotonic() - started))
        except AssertionError as exc:
            self.results.append(Check(name, False, str(exc), time.monotonic() - started))
        except requests.RequestException as exc:
            self.results.append(Check(name, False, f'{type(exc).__name__}', time.monotonic() - started))

    def call(self, method, path, **kwargs):
        kwargs.setdefault('timeout', self.timeout)
        return self.session.request(method, self.url(path), **kwargs)

    @staticmethod
    def expect(response, status, what=''):
        if response.status_code != status:
            code = ''
            try:
                body = response.json()
                code = body.get('code') or body.get('detail') or ''
            except ValueError:
                pass
            raise AssertionError(f'{what} HTTP {response.status_code} (expected {status}) {code}'.strip())
        return response

    # ── Checks ────────────────────────────────────────────────────────

    def run(self) -> bool:
        # Existing BagsakAni APIs (must be unaffected by the AI deploy).
        self.check('health: GET /healthz', lambda: self.expect(self.call('GET', '/healthz'), 200).json()['status'])
        self.check('existing: GET /api/categories/',
                   lambda: f"{len(self.expect(self.call('GET', '/api/categories/'), 200).json())} categories")
        self.check('existing: GET /api/products/ (public)',
                   lambda: f"{self.expect(self.call('GET', '/api/products/', params={'page_size': 1}), 200).json().get('count', '?')} listings")
        self.check('existing: POST /api/auth/login/', self._login)
        if not self._token:
            return self.summary()
        self.check('existing: GET /api/orders/ (JWT)',
                   lambda: self.expect(self.call('GET', '/api/orders/', headers=self.auth()), 200) and 'ok')

        # AI security and validation (no AI provider calls).
        self.check('ai: chat without token -> 401',
                   lambda: self.expect(self.call('POST', '/api/ai/chat/', json={'message': 'hi'}), 401) and 'refused')
        self.check('ai: empty message -> 400 EMPTY_MESSAGE', self._empty_message)
        self.check('ai: someone else\'s / unknown conversation -> 404',
                   lambda: self.expect(self.call('GET', f'/api/ai/conversations/{uuid.uuid4()}/',
                                                 headers=self.auth()), 404) and 'not found')
        self.check('ai: list own conversations',
                   lambda: f"{self.expect(self.call('GET', '/api/ai/conversations/', headers=self.auth()), 200).json()['count']} conversations")

        if not self.skip_ai:
            self._ai_round_trip()
        return self.summary()

    def _login(self):
        response = self.expect(self.call('POST', '/api/auth/login/',
                                         json={'email': self.email.strip().lower(), 'password': self.password}),
                               200, 'login')
        self._token = response.json().get('access')
        assert self._token, 'login returned no access token'
        return 'token received'

    def _empty_message(self):
        response = self.expect(self.call('POST', '/api/ai/chat/', json={'message': '   '}, headers=self.auth()), 400)
        assert response.json().get('code') == 'EMPTY_MESSAGE', response.json().get('code')
        return 'EMPTY_MESSAGE'

    def _ai_round_trip(self):
        state = {}

        def ask():
            response = self.expect(self.call('POST', '/api/ai/chat/', headers=self.auth(),
                                             json={'message': 'How do I pay for my order?'}), 200, 'chat')
            body = response.json()
            for key in ('conversation_id', 'reply', 'status', 'intent', 'sources', 'verified'):
                assert key in body, f'missing {key}'
            state['id'] = body['conversation_id']
            return f"{body['status']} / {body['intent']} / sources={len(body['sources'])}"

        def follow_up():
            assert state.get('id'), 'no conversation from the first question'
            response = self.expect(self.call('POST', '/api/ai/chat/', headers=self.auth(), json={
                'message': 'And how do I get my order?', 'conversation_id': state['id']}), 200, 'follow-up')
            assert response.json()['conversation_id'] == state['id'], 'follow-up opened a new conversation'
            return 'same conversation'

        def history():
            assert state.get('id'), 'no conversation'
            page = self.expect(self.call('GET', f"/api/ai/conversations/{state['id']}/messages/",
                                         headers=self.auth()), 200).json()
            assert len(page['results']) == 4, f"{len(page['results'])} messages stored (expected 4)"
            return '4 messages stored'

        def rag():
            response = self.call('POST', '/api/knowledge-base/ask/', headers=self.auth(),
                                 json={'question': 'How do I pay?'})
            body = self.expect(response, 200, 'knowledge base').json()
            assert body['status'] != 'not_found', 'not_found: run `manage.py ingest_knowledge_base` on the server'
            return f"{body['status']} ({len(body['sources'])} sources)"

        def cleanup():
            if not state.get('id'):
                return 'nothing to delete'
            self.expect(self.call('DELETE', f"/api/ai/conversations/{state['id']}/", headers=self.auth()), 204)
            return 'smoke-test conversation deleted'

        self.check('ai: ask a documentation question (LLM)', ask)
        self.check('ai: follow-up keeps the conversation (LLM)', follow_up)
        self.check('ai: conversation history saved', history)
        self.check('ai: knowledge base answers (RAG)', rag)
        self.check('ai: delete the smoke-test conversation', cleanup)

    def summary(self) -> bool:
        width = max(len(r.name) for r in self.results) if self.results else 10
        for r in self.results:
            mark = 'PASS' if r.ok else 'FAIL'
            print(f'{mark}  {r.name:<{width}}  {r.seconds:5.1f}s  {r.detail}')
        failed = [r for r in self.results if not r.ok]
        print(f'\n{len(self.results) - len(failed)}/{len(self.results)} passed')
        return not failed


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--base-url', default=os.environ.get('SMOKE_BASE_URL', 'https://bagsakani-backend.onrender.com'))
    parser.add_argument('--email', default=os.environ.get('SMOKE_EMAIL'))
    parser.add_argument('--skip-ai', action='store_true', help='No AI provider calls (no cost, no quota).')
    parser.add_argument('--timeout', type=float, default=120.0, help='Per-request timeout (cold starts take ~1 min).')
    args = parser.parse_args(argv)
    if not args.email:
        parser.error('set --email or SMOKE_EMAIL (use a test account)')
    password = os.environ.get('SMOKE_PASSWORD') or getpass.getpass('Test account password: ')
    print(f'Smoke test: {args.base_url}  (AI calls: {"off" if args.skip_ai else "on"})\n')
    ok = SmokeTest(args.base_url, args.email, password, skip_ai=args.skip_ai, timeout=args.timeout).run()
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
