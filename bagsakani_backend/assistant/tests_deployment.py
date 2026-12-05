"""
Deployment-readiness tests: the request-wide AI time budget (Render free
instances + mobile client timeouts) and the smoke-test script.
"""
import io
import time
from contextlib import redirect_stdout
from types import SimpleNamespace
from unittest import mock

from django.core.cache import cache
from django.test import LiveServerTestCase, SimpleTestCase, override_settings
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import AccessToken

from ai_services import budget
from ai_services.embeddings import EmbeddingUnavailableError, GeminiEmbeddingProvider
from ai_services.llm import GeminiLLMProvider, LLMTimeoutError
from analytics.tests_marketplace import MarketplaceData

from . import router
from .tests import ScriptedLLM, answer, plan


def fake_gemini(delay=0.0, text='{"ok": true}'):
    provider = GeminiLLMProvider(model='primary', api_key='k', fallback_models=[], max_retries=0,
                                 total_timeout_seconds=60)
    calls = []

    def generate_content(model, contents, config):
        calls.append(config.http_options.timeout)
        time.sleep(delay)
        return SimpleNamespace(text=text, prompt_feedback=None, candidates=[])

    provider._client = SimpleNamespace(models=SimpleNamespace(generate_content=generate_content))
    return provider, calls


class BudgetTests(SimpleTestCase):
    def setUp(self):
        cache.clear()

    def test_no_budget_outside_a_request(self):
        self.assertIsNone(budget.remaining())

    def test_nested_budgets_only_shorten(self):
        with budget.time_budget(30):
            outer = budget.remaining()
            with budget.time_budget(100):
                self.assertLessEqual(budget.remaining(), outer)
            with budget.time_budget(5):
                self.assertLessEqual(budget.remaining(), 5)
        self.assertIsNone(budget.remaining())

    def test_llm_call_is_clipped_to_the_budget(self):
        provider, calls = fake_gemini()
        with budget.time_budget(10):
            provider.generate_json('sys', 'p', {})
        self.assertLessEqual(calls[0], 10_000)

    def test_llm_call_is_skipped_when_time_is_up(self):
        provider, calls = fake_gemini()
        with budget.time_budget(1):
            with self.assertRaises(LLMTimeoutError):
                provider.generate_json('sys', 'p', {})
        self.assertEqual(calls, [])

    def test_embedding_respects_the_budget(self):
        provider = GeminiEmbeddingProvider(model='m', dimensions=4, api_key='k', timeout_seconds=30)
        configs = []

        def embed_content(model, contents, config):
            configs.append(config)
            return SimpleNamespace(embeddings=[SimpleNamespace(values=[1.0, 0, 0, 0])])

        provider._client = SimpleNamespace(models=SimpleNamespace(embed_content=embed_content))
        provider.embed_query('no budget')
        self.assertIsNone(configs[0].http_options)
        with budget.time_budget(8):
            provider.embed_query('with budget')
        self.assertLessEqual(configs[1].http_options.timeout, 8_000)
        self.assertEqual(configs[1].http_options.retry_options.attempts, 1)
        with budget.time_budget(1):
            with self.assertRaises(EmbeddingUnavailableError):
                provider.embed_query('too late')


def load_smoke_script():
    import importlib.util
    from pathlib import Path

    path = Path(__file__).resolve().parent.parent / 'scripts' / 'smoke_test_ai.py'
    spec = importlib.util.spec_from_file_location('smoke_test_ai', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class SmokeScriptTests(LiveServerTestCase):
    """Runs scripts/smoke_test_ai.py against a real live server (scripted AI provider)."""

    def setUp(self):
        from accounts.models import User

        self.user = User.objects.create_user(email='smoke@example.com', name='Smoke', password='Smoke-pass-123')
        User.objects.filter(pk=self.user.pk).update(is_verified=True)
        self.smoke = load_smoke_script()

    def fake_ai(self):
        from knowledge_base.answering import RAGAnswer, SourceReference

        class AlwaysDocs(ScriptedLLM):
            def generate_json(self, system_instruction, prompt, schema, options=None):
                if system_instruction == router.PLANNER_INSTRUCTION:
                    data = plan('help_docs', ('help_docs', {'question': 'How do I pay?'}))
                else:
                    data = answer('Pay in cash.')
                from ai_services.llm import LLMResult
                return LLMResult(data=data, model='fake', elapsed_seconds=0)

        rag = RAGAnswer(status='answered', answer='Pay in cash when you receive your order.', llm_called=True,
                        sources=[SourceReference('S1', 1, 'Help Center FAQ', 'How do I pay?', 'help', None, None, 0.8)])
        return [mock.patch.object(router, '_get_llm', return_value=AlwaysDocs(plan('clarify'))),
                mock.patch('knowledge_base.answering.answer_for_user', return_value=rag),
                mock.patch('knowledge_base.views.answer_for_user', return_value=rag)]

    def test_full_smoke_run_passes(self):
        patches = self.fake_ai()
        for p in patches:
            p.start()
        self.addCleanup(mock.patch.stopall)
        out = io.StringIO()
        with redirect_stdout(out):
            ok = self.smoke.SmokeTest(self.live_server_url, 'smoke@example.com', 'Smoke-pass-123').run()
        report = out.getvalue()
        self.assertTrue(ok, report)
        self.assertIn('14/14 passed', report)
        self.assertNotIn('Smoke-pass-123', report)
        from assistant.models import AIConversation
        self.assertFalse(AIConversation.objects.filter(user=self.user).exists())  # cleaned up

    def test_skip_ai_makes_no_provider_calls(self):
        out = io.StringIO()
        with mock.patch.object(router, '_get_llm', side_effect=AssertionError('no AI calls expected')), \
                redirect_stdout(out):
            ok = self.smoke.SmokeTest(self.live_server_url, 'smoke@example.com', 'Smoke-pass-123',
                                      skip_ai=True).run()
        self.assertTrue(ok, out.getvalue())
        self.assertIn('9/9 passed', out.getvalue())

    def test_wrong_password_fails_without_leaking_it(self):
        out = io.StringIO()
        with redirect_stdout(out), mock.patch.dict('os.environ', {'SMOKE_PASSWORD': 'wrong-Password-9'}):
            exit_code = self.smoke.main(['--base-url', self.live_server_url, '--email', 'smoke@example.com',
                                         '--skip-ai'])
        self.assertEqual(exit_code, 1)
        self.assertIn('FAIL  existing: POST /api/auth/login/', out.getvalue())
        self.assertNotIn('wrong-Password-9', out.getvalue())


class ChatBudgetTests(MarketplaceData):
    def chat(self, llm, **settings):
        client = APIClient()
        client.credentials(HTTP_AUTHORIZATION=f'Bearer {AccessToken.for_user(self.buyer1)}')
        with mock.patch.object(router, '_get_llm', return_value=llm), override_settings(**settings):
            return client.post('/api/ai/chat/', {'message': 'How many orders?'}, format='json')

    def test_every_call_in_a_message_shares_one_budget(self):
        seen = []

        class Recording(ScriptedLLM):
            def generate_json(self, system_instruction, prompt, schema, options=None):
                seen.append(budget.remaining())
                return super().generate_json(system_instruction, prompt, schema, options)

        llm = Recording(plan('marketplace_analytics', ('marketplace_order_counts', {})),
                        [answer('There are 12 completed orders.')])
        self.assertEqual(self.chat(llm, AI_CHAT_TIME_BUDGET_SECONDS=40).status_code, 200)
        self.assertEqual(len(seen), 2)
        self.assertTrue(all(left is not None and 0 < left <= 40 for left in seen))
        self.assertLessEqual(seen[1], seen[0])

    def test_slow_provider_ends_in_a_clean_timeout_before_the_app_gives_up(self):
        import json

        cache.clear()
        # A slow planner (0.7 s) leaves 1.8 s of a 2.5 s budget: the composer is never started.
        provider, calls = fake_gemini(delay=0.7, text=json.dumps(
            plan('marketplace_analytics', ('marketplace_order_counts', {}))))
        response = self.chat(provider, AI_CHAT_TIME_BUDGET_SECONDS=2.5)
        self.assertEqual((response.status_code, response.json()['code']), (503, 'AI_TIMEOUT'))
        self.assertEqual(len(calls), 1)  # only the planner reached the provider

    def test_retry_out_of_time_falls_back_instead_of_failing(self):
        class TimesOutOnRetry(ScriptedLLM):
            def generate_json(self, system_instruction, prompt, schema, options=None):
                if 'previous reply contained numbers' in prompt:
                    raise LLMTimeoutError('budget')
                return super().generate_json(system_instruction, prompt, schema, options)

        llm = TimesOutOnRetry(plan('marketplace_analytics', ('marketplace_order_counts', {})),
                              [answer('There are 500 completed orders.')])
        response = self.chat(llm)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()['reply'], router.UNVERIFIED_REPLY)
        self.assertFalse(response.json()['verified'])
