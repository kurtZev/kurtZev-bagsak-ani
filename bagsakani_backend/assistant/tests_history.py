"""
Conversation history: creation, saved turns, paginated retrieval, listing,
renaming, deletion, continuation -- and ownership, privacy and query limits.
"""
import json
import uuid
from unittest import mock

from django.db import connection
from django.test import TestCase, override_settings
from django.test.utils import CaptureQueriesContext
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import AccessToken

from accounts.models import User

from . import router
from .models import AIConversation, AIMessage
from .services import safe_title
from .tests import ScriptedLLM, answer, plan

BASE = '/api/ai/conversations/'


def client_for(user):
    client = APIClient()
    client.credentials(HTTP_AUTHORIZATION=f'Bearer {AccessToken.for_user(user)}')
    return client


class HistoryTestCase(TestCase):
    @classmethod
    def setUpTestData(cls):
        cls.maria = User.objects.create_user(email='maria@example.com', name='Maria', password='Pass-word-123')
        cls.jose = User.objects.create_user(email='jose@example.com', name='Jose', password='Pass-word-123')

    def conversation(self, user, n_messages=0, title='Talk'):
        conversation = AIConversation.objects.create(user=user, title=title, message_count=n_messages)
        AIMessage.objects.bulk_create([
            AIMessage(conversation=conversation, role='user' if i % 2 == 0 else 'assistant', content=f'message {i}')
            for i in range(n_messages)
        ])
        return conversation

    def chat(self, user, message, conversation_id=None, reply='Here is the answer.'):
        llm = ScriptedLLM(plan('general_knowledge'), [answer(reply)])
        self.llm = llm
        body = {'message': message}
        if conversation_id:
            body['conversation_id'] = str(conversation_id)
        with mock.patch.object(router, '_get_llm', return_value=llm):
            return client_for(user).post('/api/ai/chat/', body, format='json')


class CreateAndSaveTests(HistoryTestCase):
    def test_create_empty_conversation(self):
        response = client_for(self.maria).post(BASE, {'title': 'Rice prices'}, format='json')
        self.assertEqual(response.status_code, 201)
        conversation = AIConversation.objects.get(id=response.json()['id'])
        self.assertEqual((conversation.user, conversation.title, conversation.message_count),
                         (self.maria, 'Rice prices', 0))
        untitled = client_for(self.maria).post(BASE, {}, format='json').json()
        self.assertEqual(untitled['title'], 'New conversation')

    def test_chat_saves_both_turns_and_continues(self):
        first = self.chat(self.maria, 'How do I store tomatoes?', reply='Keep them cool.').json()
        second = self.chat(self.maria, 'And mangoes?', first['conversation_id'], reply='Keep them dry.').json()
        self.assertEqual(second['conversation_id'], first['conversation_id'])
        conversation = AIConversation.objects.get(id=first['conversation_id'])
        self.assertEqual(conversation.message_count, 4)
        self.assertEqual(list(conversation.messages.order_by('id').values_list('role', 'content')), [
            ('user', 'How do I store tomatoes?'), ('assistant', 'Keep them cool.'),
            ('user', 'And mangoes?'), ('assistant', 'Keep them dry.')])
        # Continuation sends the earlier turns as context.
        self.assertIn('user: How do I store tomatoes?', self.llm.prompts('planner')[0])

    def test_first_message_titles_an_empty_conversation(self):
        empty = client_for(self.maria).post(BASE, {}, format='json').json()
        self.chat(self.maria, 'Who sells mangoes?', empty['id'])
        self.assertEqual(AIConversation.objects.get(id=empty['id']).title, 'Who sells mangoes?')
        named = client_for(self.maria).post(BASE, {'title': 'My list'}, format='json').json()
        self.chat(self.maria, 'Who sells rice?', named['id'])
        self.assertEqual(AIConversation.objects.get(id=named['id']).title, 'My list')

    def test_stored_metadata_is_minimal(self):
        llm = ScriptedLLM(plan('seller_discovery', ('find_sellers', {'produce': 'mango'})), [answer('None found.')])
        with mock.patch.object(router, '_get_llm', return_value=llm):
            body = client_for(self.maria).post('/api/ai/chat/', {'message': 'Who sells mangoes?'},
                                               format='json').json()
        stored = AIMessage.objects.get(conversation_id=body['conversation_id'], role='assistant').metadata
        self.assertEqual(set(stored), {'sources', 'cards', 'clarification', 'general_information',
                                       'unsupported_reason'})
        self.assertNotIn('route', stored)
        for source in stored['sources']:
            self.assertNotIn('scope', source)
        self.assertEqual(stored['sources'][0]['tool'], 'find_sellers')

    @override_settings(AI_MAX_CONVERSATIONS_PER_USER=3)
    def test_conversations_per_user_are_capped(self):
        oldest = self.conversation(self.maria, title='oldest')
        AIConversation.objects.filter(id=oldest.id).update(updated_at='2026-01-01T00:00:00Z')
        for title in ('b', 'c'):
            self.conversation(self.maria, title=title)
        client_for(self.maria).post(BASE, {'title': 'd'}, format='json')
        self.assertFalse(AIConversation.objects.filter(id=oldest.id).exists())
        self.assertEqual(AIConversation.objects.filter(user=self.maria).count(), 3)
        self.conversation(self.jose)  # other users are never affected
        self.assertEqual(AIConversation.objects.filter(user=self.jose).count(), 1)


class TitlePrivacyTests(HistoryTestCase):
    def test_titles_never_carry_contact_details_or_order_numbers(self):
        self.assertEqual(
            safe_title('My number is 09171234567, order BSA-1A2B3C4D, email maria@example.com'),
            'My number is [phone], order [order], email [email]')
        self.assertEqual(safe_title('Call +63 917 123 4567 about 1234 5678 9012'),
                         'Call [phone] about [number]')
        self.assertEqual(safe_title('line one\nline\ttwo'), 'line one line two')
        self.assertEqual(len(safe_title('x' * 300)), 80)
        self.assertEqual(safe_title('Top 5 vegetables in 2026'), 'Top 5 vegetables in 2026')  # short numbers stay

    def test_auto_and_renamed_titles_are_cleaned(self):
        body = self.chat(self.maria, 'Where is order BSA-9Z8Y7X6W? My phone is 0917 123 4567').json()
        listed = client_for(self.maria).get(BASE).json()['results'][0]
        self.assertEqual(listed['title'], 'Where is order [order]? My phone is [phone]')
        renamed = client_for(self.maria).patch(f'{BASE}{body["conversation_id"]}/',
                                               {'title': 'Ask jose@example.com'}, format='json').json()
        self.assertEqual(renamed['title'], 'Ask [email]')

    def test_list_contains_summaries_only(self):
        self.chat(self.maria, 'How much is rice?', reply='Rice is ₱2,400.00 per sack at Passi Harvest Co-op.')
        row = client_for(self.maria).get(BASE).json()['results'][0]
        self.assertEqual(set(row), {'id', 'title', 'message_count', 'created_at', 'updated_at'})
        self.assertNotIn('Passi', json.dumps(row))
        self.assertNotIn('2,400', json.dumps(row))


class OwnershipTests(HistoryTestCase):
    def setUp(self):
        self.theirs = self.conversation(self.jose, n_messages=2, title='Jose private')

    def test_every_endpoint_hides_other_users_conversations(self):
        maria = client_for(self.maria)
        url = f'{BASE}{self.theirs.id}/'
        responses = [
            maria.get(url),
            maria.patch(url, {'title': 'hacked'}, format='json'),
            maria.delete(url),
            maria.get(url + 'messages/'),
        ]
        self.assertEqual([r.status_code for r in responses], [404, 404, 404, 404])
        self.assertTrue(all(r.json()['code'] == 'CONVERSATION_NOT_FOUND' for r in responses))
        self.theirs.refresh_from_db()
        self.assertEqual((self.theirs.title, self.theirs.messages.count()), ('Jose private', 2))
        self.assertEqual(self.chat(self.maria, 'continue', self.theirs.id).status_code, 404)
        self.assertEqual(self.theirs.messages.count(), 2)

    def test_missing_ids_look_the_same(self):
        missing = f'{BASE}{uuid.uuid4()}/'
        self.assertEqual(client_for(self.maria).get(missing).status_code, 404)
        self.assertEqual(client_for(self.maria).get(f'{BASE}not-a-uuid/').status_code, 404)

    def test_list_is_only_the_callers(self):
        mine = self.conversation(self.maria, title='Mine')
        ids = [r['id'] for r in client_for(self.maria).get(BASE).json()['results']]
        self.assertEqual(ids, [str(mine.id)])

    def test_authentication_is_required(self):
        anonymous = APIClient()
        for response in (anonymous.get(BASE), anonymous.post(BASE, {}, format='json'),
                         anonymous.get(f'{BASE}{self.theirs.id}/messages/'),
                         anonymous.patch(f'{BASE}{self.theirs.id}/', {'title': 'x'}, format='json')):
            self.assertEqual(response.status_code, 401)


class RenameAndDeleteTests(HistoryTestCase):
    def test_rename(self):
        conversation = self.conversation(self.maria, n_messages=2)
        before = AIConversation.objects.get(id=conversation.id).updated_at
        response = client_for(self.maria).patch(f'{BASE}{conversation.id}/', {'title': '  Tomato prices  '},
                                                format='json')
        self.assertEqual((response.status_code, response.json()['title']), (200, 'Tomato prices'))
        conversation.refresh_from_db()
        self.assertEqual(conversation.title, 'Tomato prices')
        self.assertEqual(conversation.updated_at, before)  # renaming doesn't reorder the list

    def test_rename_validation(self):
        conversation = self.conversation(self.maria)
        url = f'{BASE}{conversation.id}/'
        for body in ({}, {'title': ''}, {'title': '   '}, {'title': 'x' * 81}, {'title': 5}):
            response = client_for(self.maria).patch(url, body, format='json')
            self.assertEqual((response.status_code, response.json()['code']), (400, 'INVALID_TITLE'), body)
        self.assertEqual(client_for(self.maria).put(url, {'title': 'x'}, format='json').status_code, 405)

    def test_delete_removes_messages(self):
        conversation = self.conversation(self.maria, n_messages=4)
        self.assertEqual(client_for(self.maria).delete(f'{BASE}{conversation.id}/').status_code, 204)
        self.assertFalse(AIMessage.objects.filter(conversation_id=conversation.id).exists())
        self.assertEqual(client_for(self.maria).delete(f'{BASE}{conversation.id}/').status_code, 404)


class PaginationTests(HistoryTestCase):
    def test_messages_are_paged_newest_first_and_returned_in_order(self):
        conversation = self.conversation(self.maria, n_messages=75)
        url = f'{BASE}{conversation.id}/messages/'
        first = client_for(self.maria).get(url).json()
        self.assertEqual([m['content'] for m in first['results']], [f'message {i}' for i in range(45, 75)])
        self.assertTrue(first['has_more'])
        second = client_for(self.maria).get(url, {'before': first['next_before'], 'limit': 40}).json()
        self.assertEqual([m['content'] for m in second['results']], [f'message {i}' for i in range(5, 45)])
        last = client_for(self.maria).get(url, {'before': second['next_before']}).json()
        self.assertEqual([m['content'] for m in last['results']], [f'message {i}' for i in range(0, 5)])
        self.assertEqual((last['has_more'], last['next_before']), (False, None))

    def test_page_limits(self):
        conversation = self.conversation(self.maria, n_messages=3)
        url = f'{BASE}{conversation.id}/messages/'
        for params in ({'limit': 0}, {'limit': 51}, {'limit': 'ten'}, {'before': 'x'}, {'before': -1}):
            response = client_for(self.maria).get(url, params)
            self.assertEqual(response.status_code, 400, params)
        self.assertEqual(len(client_for(self.maria).get(url, {'limit': 1}).json()['results']), 1)

    def test_conversation_list_is_paginated(self):
        for i in range(25):
            self.conversation(self.maria, title=f'c{i}')
        page = client_for(self.maria).get(BASE).json()
        self.assertEqual((page['count'], len(page['results'])), (25, 20))
        self.assertIsNotNone(page['next'])

    def test_queries_do_not_grow_with_history_size(self):
        small = self.conversation(self.maria, n_messages=4)
        big = self.conversation(self.maria, n_messages=200)
        counts = []
        for conversation in (small, big):
            with CaptureQueriesContext(connection) as queries:
                client_for(self.maria).get(f'{BASE}{conversation.id}/messages/')
            counts.append(len(queries))
        self.assertEqual(counts[0], counts[1])
        # Only one page is read, never the whole history.
        message_queries = [q['sql'] for q in queries.captured_queries if 'assistant_aimessage' in q['sql']]
        self.assertEqual(len(message_queries), 1)
        self.assertIn('LIMIT 31', message_queries[0])

    def test_model_context_reads_only_recent_turns(self):
        conversation = self.conversation(self.maria, n_messages=150)
        with override_settings(AI_CONVERSATION_HISTORY_TURNS=6):
            self.chat(self.maria, 'next question', conversation.id)
        prompt = self.llm.prompts('planner')[0]
        self.assertIn('message 149', prompt)
        self.assertNotIn('message 143', prompt)

    def test_message_index_exists(self):
        names = {index.name for index in AIMessage._meta.indexes}
        self.assertIn('ai_msg_conv_id_desc_idx', names)
        names = {index.name for index in AIConversation._meta.indexes}
        self.assertIn('ai_conv_user_updated_idx', names)
