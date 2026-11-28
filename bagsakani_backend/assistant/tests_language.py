"""BagsakAni AI answers in the app language (Accept-Language: en / fil / hil)."""
from django.test import SimpleTestCase, RequestFactory

from ai_services import freshness_service
from ai_services.language import AppLanguageMiddleware, current_language, normalize, reply_language_instruction, use_language
from ai_services.llm import LLMError, LLMTimeoutError
from ai_services.messages import TRANSLATIONS, localize
from assistant import router, serializers, services, views
from knowledge_base import answering


class LanguageTests(SimpleTestCase):
    def test_normalize(self):
        for raw, expected in [('fil', 'fil'), ('hil', 'hil'), ('en-US,en;q=0.9', 'en'), ('tl-PH', 'fil'),
                              ('fr', 'en'), (None, 'en'), ('', 'en'), ('hil, en;q=0.5', 'hil')]:
            self.assertEqual(normalize(raw), expected, raw)

    def test_middleware_sets_language_for_the_request_only(self):
        seen = []
        middleware = AppLanguageMiddleware(lambda request: seen.append(current_language()) or 'ok')
        middleware(RequestFactory().get('/api/ai/chat/', HTTP_ACCEPT_LANGUAGE='hil'))
        self.assertEqual(seen, ['hil'])
        self.assertEqual(current_language(), 'en')

    def test_reply_language_instruction_names_the_language(self):
        with use_language('fil'):
            self.assertIn('Filipino (Tagalog)', reply_language_instruction())
        with use_language('hil'):
            self.assertIn('Hiligaynon (Ilonggo)', reply_language_instruction())
        self.assertIn('English', reply_language_instruction())

    def test_every_fixed_ai_message_is_translated(self):
        fixed = [
            *router.UNSUPPORTED_MESSAGES.values(), router.GENERIC_CLARIFICATION, router.ANALYTICS_UNAVAILABLE,
            router.UNVERIFIED_REPLY, router.AssistantError.user_message, answering.NO_DOCUMENTS_ANSWER,
            services.ConversationNotFound.user_message, services.ConversationFull.user_message,
            services.InvalidTitle.user_message, views.SERVICE_UNAVAILABLE, LLMError.user_message,
            LLMTimeoutError.user_message, *[m for k, m in serializers.ERROR_MESSAGES.items() if k != 'INVALID_CONVERSATION_ID'],
        ]
        for text in fixed:
            self.assertIn(text, TRANSLATIONS, text)
            for lang in ('fil', 'hil'):
                self.assertTrue(TRANSLATIONS[text].get(lang), f'{lang}: {text}')

    def test_localize_follows_the_request_language(self):
        english = router.GENERIC_CLARIFICATION
        self.assertEqual(localize(english), english)
        with use_language('hil'):
            self.assertNotEqual(localize(english), english)
            self.assertEqual(localize('Some unknown text'), 'Some unknown text')

    def test_prompts_carry_the_language(self):
        with use_language('fil'):
            self.assertIn('Filipino', answering.build_prompt('Paano mag-order?', [], []))
            self.assertIn('Filipino', freshness_service._language_note())
        self.assertEqual(freshness_service._language_note(), '')

    def test_message_limit_error_keeps_the_number(self):
        with use_language('fil'):
            text = localize(serializers.ERROR_MESSAGES['MESSAGE_TOO_LONG']).format(limit=1000)
        self.assertIn('1000', text)
        self.assertNotIn('{limit}', text)
