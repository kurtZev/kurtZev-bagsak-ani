"""
LLM provider layer tests: per-purpose options, safe retries, cooldowns,
response caching, credential hygiene, provider switching, native tool calling,
and the rule that marketplace statistics require database results.
No network: the Gemini HTTP client is replaced by a fake.
"""
import json
from types import SimpleNamespace
from unittest import mock

import httpx
from django.core.cache import cache
from django.test import SimpleTestCase, override_settings

from ai_services import llm as llm_module
from ai_services.llm import (
    CachingLLMProvider, GeminiLLMProvider, LLMAuthError, LLMError, LLMNotConfiguredError, LLMProvider,
    LLMRateLimitedError, LLMResponseError, LLMResult, LLMTimeoutError, LLMUnavailableError, ToolCall,
    ToolCallResult, ToolSpec, generation_options, get_llm_provider,
)
from analytics import ai_tools as analytics_tools
from analytics.tests_marketplace import MarketplaceData
from knowledge_base.retrieval import cached_query_embedding

from . import data_tools, router
from .router import handle_message, plan_from_tool_calls
from .tests import ScriptedLLM, answer, plan

LOCMEM = override_settings(CACHES={
    'default': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache', 'LOCATION': 'llm-tests'},
    'throttle': {'BACKEND': 'django.core.cache.backends.locmem.LocMemCache', 'LOCATION': 'llm-throttle'},
})
SECRET = 'AIzaSyTEST-secret-key-do-not-log-0123456789'


def api_error(code, message='error'):
    from google.genai import errors
    return errors.APIError(code, {'error': {'code': code, 'message': message, 'status': 'X'}})


def ok_response(text='{"ok": true}'):
    return SimpleNamespace(text=text, prompt_feedback=None, candidates=[])


def gemini(outcomes, max_retries=1, fallbacks=('backup',), cooldown=60, api_key='test-key', total=60):
    provider = GeminiLLMProvider(model='primary', api_key=api_key, fallback_models=list(fallbacks),
                                 max_retries=max_retries, cooldown_seconds=cooldown, total_timeout_seconds=total)
    calls = []

    def generate_content(model, contents, config):
        calls.append({'model': model, 'config': config})
        outcome = outcomes.pop(0)
        if isinstance(outcome, Exception):
            raise outcome
        return outcome

    provider._client = SimpleNamespace(models=SimpleNamespace(generate_content=generate_content))
    return provider, calls


@LOCMEM
class GenerationOptionsTests(SimpleTestCase):
    def test_per_purpose_overrides(self):
        self.assertEqual(generation_options('planner').temperature, 0.0)
        with override_settings(AI_LLM_TEMPERATURE=0.4, AI_LLM_COMPOSER_TEMPERATURE=0.7,
                               AI_LLM_RAG_MAX_OUTPUT_TOKENS=300, AI_LLM_TOP_P=0.9):
            self.assertEqual(generation_options('composer').temperature, 0.7)
            self.assertEqual(generation_options('rag').temperature, 0.4)          # falls back
            self.assertEqual(generation_options('rag').max_output_tokens, 300)
            self.assertEqual(generation_options('composer').top_p, 0.9)

    def test_options_reach_the_request(self):
        provider, calls = gemini([ok_response()])
        provider.generate_json('sys', 'p', {}, llm_module.GenerationOptions(temperature=0.6, max_output_tokens=77,
                                                                            top_p=0.8))
        config = calls[0]['config']
        self.assertEqual((config.temperature, config.max_output_tokens, config.top_p), (0.6, 77, 0.8))
        self.assertEqual(config.response_mime_type, 'application/json')


@LOCMEM
@mock.patch('ai_services.llm.time.sleep')
class RetryTests(SimpleTestCase):
    def setUp(self):
        cache.clear()

    def test_transient_error_is_retried_with_backoff(self, sleep):
        provider, calls = gemini([api_error(500), ok_response()])
        result = provider.generate_json('sys', 'p', {})
        self.assertEqual((result.model, [c['model'] for c in calls]), ('primary', ['primary', 'primary']))
        self.assertEqual(sleep.call_count, 1)

    def test_rate_limit_moves_to_fallback_and_cools_the_model_down(self, sleep):
        provider, calls = gemini([api_error(429), ok_response(), ok_response()])
        self.assertEqual(provider.generate_json('sys', 'p', {}).model, 'backup')
        self.assertEqual(sleep.call_count, 0)  # no pointless retry against a rate-limited model
        provider.generate_json('sys', 'p2', {})
        self.assertEqual([c['model'] for c in calls], ['primary', 'backup', 'backup'])  # primary skipped

    def test_permanent_errors_are_not_retried(self, sleep):
        for error, expected in ((api_error(403, 'API key not valid'), LLMAuthError),
                                (api_error(400, 'bad'), LLMResponseError)):
            provider, calls = gemini([error, ok_response(), ok_response()])
            with self.assertRaises(expected):
                provider.generate_json('sys', 'p', {})
            self.assertEqual(len(calls), 1)
        self.assertEqual(sleep.call_count, 0)

    def test_missing_model_falls_back(self, sleep):
        provider, calls = gemini([api_error(404), ok_response()])
        self.assertEqual(provider.generate_json('sys', 'p', {}).model, 'backup')

    def test_attempts_are_bounded(self, sleep):
        provider, calls = gemini([httpx.ReadTimeout('slow')] * 10, max_retries=1)
        with self.assertRaises(LLMTimeoutError):
            provider.generate_json('sys', 'p', {})
        self.assertEqual(len(calls), 4)  # (1 + 1 retry) x 2 models

    def test_total_budget_stops_retries(self, sleep):
        provider, calls = gemini([api_error(503)] * 10, max_retries=3, total=5)
        clock = iter([0, 0, 1, 1, 4.9, 4.9, 9, 9, 9, 9, 9, 9])
        with mock.patch('ai_services.llm.time.monotonic', side_effect=lambda: next(clock)):
            with self.assertRaises(LLMError):
                provider.generate_json('sys', 'p', {})
        self.assertLess(len(calls), 8)


@LOCMEM
class CredentialTests(SimpleTestCase):
    def setUp(self):
        cache.clear()

    def test_key_never_in_repr_errors_or_logs(self):
        provider, _ = gemini([api_error(403, f'API key not valid. key={SECRET}')], api_key=SECRET)
        self.assertNotIn(SECRET, repr(provider))
        with self.assertLogs('ai_services', level='WARNING') as logs:
            with self.assertRaises(LLMAuthError) as ctx:
                provider.generate_json('sys', 'p', {})
        self.assertNotIn(SECRET, str(ctx.exception) + ctx.exception.user_message + ctx.exception.detail)
        self.assertFalse(any(SECRET in line for line in logs.output))
        self.assertNotIn(SECRET, llm_module.redact(f'Bearer {SECRET} and key={SECRET}'))

    @override_settings(AI_LLM_PROVIDER='gemini', AI_LLM_API_KEY='', AI_LLM_MODEL='m')
    def test_missing_key_is_a_configuration_error(self):
        with self.assertRaises(LLMNotConfiguredError):
            get_llm_provider()


class CountingProvider(LLMProvider):
    name, model = 'counting', 'count-1'

    def __init__(self, fail_first=False):
        self.json_calls = 0
        self.tool_calls = 0
        self.fail_first = fail_first

    def generate_json(self, system_instruction, prompt, schema, options=None):
        self.json_calls += 1
        if self.fail_first and self.json_calls == 1:
            raise LLMUnavailableError()
        return LLMResult(data={'n': self.json_calls}, model=self.model, elapsed_seconds=0.1)

    def generate_tool_calls(self, system_instruction, prompt, tools, options=None):
        self.tool_calls += 1
        return ToolCallResult(calls=[ToolCall('find_sellers', {'produce': 'mango'})], text='', model=self.model,
                              elapsed_seconds=0.1)


@LOCMEM
class CacheTests(SimpleTestCase):
    def setUp(self):
        cache.clear()

    def test_identical_requests_are_served_from_cache(self):
        inner = CountingProvider()
        provider = CachingLLMProvider(inner, ttl_seconds=60)
        first = provider.generate_json('sys', 'prompt', {'type': 'object'})
        second = provider.generate_json('sys', 'prompt', {'type': 'object'})
        self.assertEqual((inner.json_calls, first.cached, second.cached, second.data), (1, False, True, {'n': 1}))
        provider.generate_json('sys', 'other prompt', {'type': 'object'})
        provider.generate_json('sys', 'prompt', {'type': 'object'}, llm_module.GenerationOptions(temperature=0.9))
        self.assertEqual(inner.json_calls, 3)
        spec = [ToolSpec('find_sellers', 'd', {'type': 'object'})]
        provider.generate_tool_calls('sys', 'p', spec)
        cached = provider.generate_tool_calls('sys', 'p', spec)
        self.assertEqual((inner.tool_calls, cached.cached, cached.calls[0].arguments), (1, True, {'produce': 'mango'}))

    def test_errors_are_not_cached(self):
        inner = CountingProvider(fail_first=True)
        provider = CachingLLMProvider(inner, ttl_seconds=60)
        with self.assertRaises(LLMUnavailableError):
            provider.generate_json('sys', 'p', {})
        self.assertEqual(provider.generate_json('sys', 'p', {}).data, {'n': 2})

    def test_query_embeddings_are_cached(self):
        embedder = mock.Mock(identity='hashing:test:4')
        embedder.embed_query.return_value = [0.5, 0.5, 0.5, 0.5]
        with override_settings(AI_EMBEDDING_QUERY_CACHE_SECONDS=60):
            cached_query_embedding(embedder, 'How do I pay?')
            self.assertEqual(cached_query_embedding(embedder, 'How do I pay?'), [0.5, 0.5, 0.5, 0.5])
        self.assertEqual(embedder.embed_query.call_count, 1)


class SwitchableProvider(CountingProvider):
    """Stand-in for another vendor, loaded through AI_LLM_PROVIDER_CLASS."""
    name, model = 'other-vendor', 'other-1'

    def generate_json(self, system_instruction, prompt, schema, options=None):
        if system_instruction == router.PLANNER_INSTRUCTION:
            return LLMResult(data=plan('general_knowledge'), model=self.model, elapsed_seconds=0)
        return LLMResult(data=answer('Store ripe tomatoes at room temperature.'), model=self.model, elapsed_seconds=0)


@LOCMEM
class ProviderSwitchingTests(MarketplaceData):
    @override_settings(AI_LLM_PROVIDER_CLASS='assistant.tests_llm.SwitchableProvider', AI_LLM_CACHE_SECONDS=0)
    def test_chatbot_runs_on_another_provider_without_code_changes(self):
        provider = get_llm_provider()
        self.assertIsInstance(provider, SwitchableProvider)
        reply = handle_message(self.buyer1, 'How do I store tomatoes?')  # real _get_llm(), no patching
        self.assertEqual(reply.reply, 'Store ripe tomatoes at room temperature.')

    def test_bad_provider_configuration(self):
        for setting in ({'AI_LLM_PROVIDER_CLASS': 'nope.Missing'},
                        {'AI_LLM_PROVIDER_CLASS': 'assistant.tests_llm.api_error'},
                        {'AI_LLM_PROVIDER_CLASS': '', 'AI_LLM_PROVIDER': 'unknown-vendor'},
                        {'AI_LLM_PROVIDER_CLASS': '', 'AI_LLM_PROVIDER': ''}):
            with override_settings(**setting):
                with self.assertRaises(LLMNotConfiguredError, msg=str(setting)):
                    get_llm_provider()

    @override_settings(AI_LLM_PROVIDER='gemini', AI_LLM_API_KEY='k', AI_LLM_MODEL='m', AI_LLM_CACHE_SECONDS=120)
    def test_cache_wrapper_is_applied_from_settings(self):
        self.assertIsInstance(get_llm_provider(), CachingLLMProvider)
        self.assertIsInstance(get_llm_provider(use_cache=False), GeminiLLMProvider)


class NativeScriptedLLM(ScriptedLLM):
    def __init__(self, tool_calls, compose=None):
        super().__init__(plan('clarify'), compose)
        self.tool_calls = tool_calls
        self.tools_seen = None

    def generate_tool_calls(self, system_instruction, prompt, tools, options=None):
        self.calls.append({'stage': 'planner', 'prompt': prompt, 'schema': None})
        self.tools_seen = [t.name for t in tools]
        return ToolCallResult(calls=self.tool_calls, text='', model='fake', elapsed_seconds=0)


@LOCMEM
@override_settings(AI_ASSISTANT_PLANNER_MODE='native_tools')
class NativeToolCallingTests(MarketplaceData):
    def test_native_tool_call_reaches_the_service(self):
        llm = NativeScriptedLLM([ToolCall('search_products', {'query': 'tomato'})], [answer('Tomato is ₱60.00/kg.')])
        with mock.patch.object(data_tools, 'search_products', wraps=data_tools.search_products) as spy:
            reply = handle_message(self.buyer1, 'cheapest tomato', llm=llm)
        self.assertTrue(spy.called)
        self.assertEqual(reply.intent, 'product_search')
        self.assertIn('ask_clarification', llm.tools_seen)
        self.assertNotIn('my_store_top_products', llm.tools_seen)  # buyer: seller tools never offered

    def test_control_tools(self):
        cases = [(ToolCall('ask_clarification', {'question': 'Which product?', 'options': ['Rice']}), 'clarification'),
                 (ToolCall('decline_request', {'reason': 'action_request'}), 'unsupported')]
        for call, status in cases:
            reply = handle_message(self.buyer1, 'x', llm=NativeScriptedLLM([call]))
            self.assertEqual(reply.status, status)
        reply = handle_message(self.buyer1, 'store tomatoes?',
                               llm=NativeScriptedLLM([ToolCall('answer_general_knowledge', {})],
                                                     [answer('Keep them cool and dry.')]))
        self.assertEqual((reply.intent, reply.reply), ('general_knowledge', 'Keep them cool and dry.'))

    def test_native_calls_are_validated_like_structured_ones(self):
        llm = NativeScriptedLLM([ToolCall('run_sql', {'q': 'select 1'}),
                                 ToolCall('my_orders', {'user_id': self.buyer2.id})], [answer('Done.')])
        reply = handle_message(self.buyer1, 'x', llm=llm)
        self.assertEqual([(r['tool'], r['error']) for r in reply.route], [('my_orders', 'INVALID_ARGUMENT')])

    def test_plan_from_tool_calls(self):
        self.assertEqual(plan_from_tool_calls([ToolCall('find_sellers', {}), ToolCall('help_docs', {'question': 'q'})])
                         ['intent'], 'multiple')
        self.assertEqual(plan_from_tool_calls([ToolCall('marketplace_order_counts', {})])['intent'],
                         'marketplace_analytics')

    def test_gemini_adapter_sends_function_declarations(self):
        provider, calls = gemini([SimpleNamespace(
            function_calls=[SimpleNamespace(name='find_sellers', args={'produce': 'mango'})],
            text=None, prompt_feedback=None)])
        result = provider.generate_tool_calls('sys', 'who sells mango', [ToolSpec('find_sellers', 'd', {
            'type': 'object', 'properties': {'produce': {'type': 'string'}}})])
        self.assertEqual([(c.name, c.arguments) for c in result.calls], [('find_sellers', {'produce': 'mango'})])
        config = calls[0]['config']
        self.assertEqual(config.tools[0].function_declarations[0].name, 'find_sellers')
        self.assertEqual(str(config.tool_config.function_calling_config.mode).split('.')[-1], 'ANY')
        empty, _ = gemini([SimpleNamespace(function_calls=[], text='hi', prompt_feedback=None)])
        with self.assertRaises(LLMResponseError):
            empty.generate_tool_calls('sys', 'x', [ToolSpec('a', 'd', {'type': 'object'})])


@LOCMEM
class DatabaseResultsRequiredTests(MarketplaceData):
    def test_no_statistics_without_database_results(self):
        failing = {'tool': 'marketplace_order_counts', 'ok': False,
                   'error': {'code': 'UNAVAILABLE', 'message': 'Marketplace statistics are unavailable right now.'}}
        llm = ScriptedLLM(plan('marketplace_analytics', ('marketplace_order_counts', {})),
                          [answer('There are 500 completed orders.')])
        with mock.patch.object(analytics_tools, 'run_tool', return_value=failing):
            reply = handle_message(self.buyer1, 'How many orders?', llm=llm)
        self.assertEqual(reply.reply, router.ANALYTICS_UNAVAILABLE)
        self.assertEqual([c['stage'] for c in llm.calls], ['planner'])  # composer never asked
        self.assertNotIn('500', reply.reply)

    def test_small_invented_numbers_are_caught(self):
        llm = ScriptedLLM(plan('marketplace_analytics', ('marketplace_order_counts', {})),
                          [answer('There are 5 completed orders.'), answer('There are 7 completed orders.')])
        reply = handle_message(self.buyer1, 'How many orders?', llm=llm)
        self.assertEqual(reply.reply, router.UNVERIFIED_REPLY)  # real count is 12
        self.assertFalse(reply.verified)
