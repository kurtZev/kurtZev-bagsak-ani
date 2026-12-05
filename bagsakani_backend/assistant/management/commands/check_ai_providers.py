from django.conf import settings
from django.core.management.base import BaseCommand, CommandError

from ai_services.embeddings import EmbeddingError, get_embedding_provider
from ai_services.llm import LLMError, ToolSpec, generation_options, get_llm_provider


class Command(BaseCommand):
    help = ('Show the AI provider configuration and, with --live, verify the selected models support what '
            'BagsakAni needs: text generation, structured JSON output, function calling and embeddings. '
            'API keys are only reported as set / not set.')

    def add_arguments(self, parser):
        parser.add_argument('--live', action='store_true', help='Make 4 small API calls to verify capabilities.')

    def line(self, ok, text):
        self.stdout.write((self.style.SUCCESS('  PASS ') if ok else self.style.ERROR('  FAIL ')) + text)
        return ok

    def handle(self, *args, **options):
        llm_key = bool(getattr(settings, 'AI_LLM_API_KEY', ''))
        emb_key = bool(getattr(settings, 'AI_EMBEDDING_API_KEY', ''))
        self.stdout.write('LLM (chat assistant, RAG answers):')
        self.stdout.write(f'  provider={settings.AI_LLM_PROVIDER or "-"} class={settings.AI_LLM_PROVIDER_CLASS or "-"} '
                          f'model={settings.AI_LLM_MODEL or "-"} fallbacks={settings.AI_LLM_FALLBACK_MODELS} '
                          f'api_key={"set" if llm_key else "NOT SET"}')
        for purpose in ('planner', 'composer', 'rag'):
            o = generation_options(purpose)
            self.stdout.write(f'  {purpose}: temperature={o.temperature} max_output_tokens={o.max_output_tokens} '
                              f'top_p={o.top_p}')
        self.stdout.write(f'  timeout={settings.AI_LLM_TIMEOUT_SECONDS}s budget={settings.AI_LLM_TOTAL_TIMEOUT_SECONDS}s '
                          f'retries={settings.AI_LLM_MAX_RETRIES} cooldown={settings.AI_LLM_COOLDOWN_SECONDS}s '
                          f'cache={settings.AI_LLM_CACHE_SECONDS}s planner_mode={settings.AI_ASSISTANT_PLANNER_MODE}')
        self.stdout.write('Embeddings (knowledge base):')
        self.stdout.write(f'  provider={settings.AI_EMBEDDING_PROVIDER} model={settings.AI_EMBEDDING_MODEL} '
                          f'dimensions={settings.AI_EMBEDDING_DIMENSIONS} api_key={"set" if emb_key else "NOT SET"}')
        self.stdout.write('Freshness scanner (separate, unchanged): '
                          f'model={getattr(settings, "GEMINI_FRESHNESS_MODEL", "-")}')

        ok = True
        try:
            llm = get_llm_provider(use_cache=False)
            ok &= self.line(True, f'LLM provider builds: {llm!r}')
        except LLMError as exc:
            llm = None
            ok &= self.line(False, f'LLM provider: {exc}')
        try:
            embedder = get_embedding_provider()
            ok &= self.line(True, f'Embedding provider builds: {embedder.identity}')
        except EmbeddingError as exc:
            embedder = None
            ok &= self.line(False, f'Embedding provider: {exc}')

        if options['live']:
            self.stdout.write('Live capability checks:')
            if llm is not None:
                info = llm.describe_model()
                actions = info.get('supported_actions')
                if info.get('error'):
                    ok &= self.line(False, f'model metadata for {info["model"]}: {info["error"]}')
                elif actions is not None:
                    ok &= self.line('generateContent' in actions,
                                    f'{info["model"]} supports generateContent (actions: {", ".join(actions)}; '
                                    f'output limit {info.get("output_token_limit")} tokens)')
                try:
                    result = llm.generate_json(
                        'Return the requested JSON only.', 'Return {"ok": true, "word": "kamatis"}.',
                        {'type': 'object', 'properties': {'ok': {'type': 'boolean'}, 'word': {'type': 'string'}},
                         'required': ['ok', 'word']}, generation_options('check'))
                    ok &= self.line(result.data.get('ok') is True, f'structured JSON output ({result.model})')
                except LLMError as exc:
                    ok &= self.line(False, f'structured JSON output: {exc.code}')
                try:
                    tool = ToolSpec('find_sellers', 'Find shops that sell a product.',
                                    {'type': 'object', 'properties': {'produce': {'type': 'string'}},
                                     'required': ['produce']})
                    calls = llm.generate_tool_calls('Use the tools to help.', 'Who sells mangoes?', [tool],
                                                    generation_options('check'))
                    good = calls.calls and calls.calls[0].name == 'find_sellers'
                    ok &= self.line(bool(good), f'function calling ({calls.model}): '
                                                f'{[(c.name, c.arguments) for c in calls.calls]}')
                except LLMError as exc:
                    ok &= self.line(False, f'function calling: {exc.code}')
            if embedder is not None:
                try:
                    vector = embedder.embed_query('Paano magbayad?')
                    ok &= self.line(len(vector) == embedder.dimensions, f'embeddings ({len(vector)} dimensions)')
                except EmbeddingError as exc:
                    ok &= self.line(False, f'embeddings: {exc}')

        if not ok:
            raise CommandError('AI providers are not ready; see above.')
        self.stdout.write(self.style.SUCCESS('AI providers ready.' if options['live'] else
                                             'Configuration OK (run with --live to test the APIs).'))
