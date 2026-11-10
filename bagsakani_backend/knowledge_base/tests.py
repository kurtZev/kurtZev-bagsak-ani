"""
Knowledge-base tests. They run on the SQLite test database with the offline
`hashing` embedding provider, so no network, key or pgvector is needed.
"""
import tempfile
from io import StringIO
from pathlib import Path

from django.core.management import CommandError, call_command
from django.test import TestCase, override_settings

from accounts.models import User
from ai_services.embeddings import EmbeddingUnavailableError, HashingEmbeddingProvider, get_embedding_provider
from sellers.models import SellerProfile

from . import chunking, loaders, security
from .ingestion import KnowledgeBaseIngestor
from .models import Audience, KnowledgeChunk, KnowledgeDocument
from .retrieval import RetrievalError, audiences_for_user, lexical_bonus, search

DIMS = 64


def make_pdf(page_texts):
    """A minimal valid PDF; an empty string gives a page with no text layer."""
    objects = ['<< /Type /Catalog /Pages 2 0 R >>']
    kids = ' '.join(f'{3 + 2 * i} 0 R' for i in range(len(page_texts)))
    objects.append(f'<< /Type /Pages /Kids [{kids}] /Count {len(page_texts)} >>')
    font_id = 3 + 2 * len(page_texts)
    for i, text in enumerate(page_texts):
        content_id = 4 + 2 * i
        objects.append(f'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents {content_id} 0 R '
                       f'/Resources << /Font << /F1 {font_id} 0 R >> >> >>')
        stream = f'BT /F1 12 Tf 72 720 Td ({text}) Tj ET' if text else ''
        objects.append(f'<< /Length {len(stream)} >>\nstream\n{stream}\nendstream')
    objects.append('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>')

    out = b'%PDF-1.4\n'
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f'{number} 0 obj\n{body}\nendobj\n'.encode('latin-1')
    xref = len(out)
    out += f'xref\n0 {len(objects) + 1}\n0000000000 65535 f \n'.encode()
    for offset in offsets:
        out += f'{offset:010d} 00000 n \n'.encode()
    out += f'trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode()
    return out


class CountingProvider(HashingEmbeddingProvider):
    def __init__(self):
        super().__init__(model='test', dimensions=DIMS)
        self.embedded_texts = 0

    def embed_documents(self, texts, titles=None):
        self.embedded_texts += len(texts)
        return super().embed_documents(texts, titles)


class FailingProvider(CountingProvider):
    def embed_documents(self, texts, titles=None):
        raise EmbeddingUnavailableError('down')


FAQ = """---
title: Help Center FAQ
category: help
---

# Help Center FAQ

## How do I pay?

Pay in cash when you receive your order.

## How do I track my order?

Tap Orders in the bottom bar, then tap your order.
"""

SELLER_DOC = """# Seller Guide

## Bagsak Presyo

Use Bagsak Presyo to discount surplus harvest so nearby buyers are alerted first.
"""


class KBTestCase(TestCase):
    def setUp(self):
        from django.core.cache import cache
        cache.clear()  # cached query embeddings must not leak between tests
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.override = override_settings(
            AI_KB_DOCUMENTS_DIR=str(self.root), AI_EMBEDDING_PROVIDER='hashing', AI_EMBEDDING_MODEL='test',
            AI_EMBEDDING_DIMENSIONS=DIMS, AI_KB_MIN_SCORE=0.0, AI_KB_CHUNK_SIZE=1200, AI_KB_CHUNK_OVERLAP=150,
        )
        self.override.enable()

    def tearDown(self):
        self.override.disable()
        self._tmp.cleanup()

    def write(self, relative, content):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(content, bytes):
            path.write_bytes(content)
        else:
            path.write_text(content, encoding='utf-8')
        return path

    def ingest(self, provider=None, prune=False, **kwargs):
        provider = provider or CountingProvider()
        return KnowledgeBaseIngestor(provider=provider, root=self.root, **kwargs).run(prune=prune), provider


class ChunkingTests(TestCase):
    def test_markdown_sections_are_kept_apart_and_labelled(self):
        chunks = chunking.chunk_markdown('# Policy\n\nIntro text.\n\n## GCash\n\nPay by GCash.\n', 1200, 100)
        self.assertEqual([(c.section, c.content) for c in chunks],
                         [('Policy', 'Intro text.'), ('Policy > GCash', 'Pay by GCash.')])

    def test_headings_inside_code_fences_are_not_sections(self):
        chunks = chunking.chunk_markdown('# Real\n\n```\n# not a heading\n```\n', 1200, 0)
        self.assertEqual(len(chunks), 1)
        self.assertEqual(chunks[0].section, 'Real')

    def test_size_limit_and_overlap(self):
        paragraphs = '\n\n'.join(f'Sentence number {i} talks about tomatoes and prices.' for i in range(60))
        chunks = chunking.chunk_text(paragraphs, 300, 60)
        self.assertGreater(len(chunks), 3)
        self.assertTrue(all(0 < len(c.content) <= 300 for c in chunks))
        for first, second in zip(chunks, chunks[1:]):
            self.assertTrue(second.content.startswith(chunking._tail(first.content, 60)[:20]))

    def test_oversized_paragraph_is_split_at_sentences(self):
        text = ' '.join(f'This is sentence {i}.' for i in range(200))
        chunks = chunking.chunk_text(text, 250, 0)
        self.assertTrue(all(len(c.content) <= 250 for c in chunks))
        self.assertTrue(all(c.content.endswith('.') for c in chunks))

    def test_pdf_pages_are_tracked(self):
        chunks = chunking.chunk_pages([(1, 'Page one text.'), (2, 'Page two text.')], 1200, 0)
        self.assertEqual((chunks[0].page_start, chunks[0].page_end), (1, 2))


class SecurityTests(TestCase):
    def test_path_rules(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'public').mkdir()
            for name in ('.env', '.env.render.local', 'prod.env', 'service-account.md', 'client_secret.txt',
                         'notes.json', 'key.pem', 'api-keys.md'):
                path = root / 'public' / name
                path.write_text('x')
                with self.assertRaises(security.ForbiddenDocumentError, msg=name):
                    security.check_path(path, root)
            hidden = root / 'public' / '_drafts' / 'a.md'
            hidden.parent.mkdir()
            hidden.write_text('x')
            with self.assertRaises(security.ForbiddenDocumentError):
                security.check_path(hidden, root)
            outside = Path(tmp).parent / 'outside.md'
            with self.assertRaises(security.ForbiddenDocumentError):
                security.check_path(outside, root)
            ok = root / 'public' / 'password-reset-help.md'
            ok.write_text('x')
            self.assertEqual(security.check_path(ok, root), ok.resolve())

    def test_secret_detection(self):
        self.assertEqual(security.find_secret('key AIza' + 'A' * 35), 'google_api_key')
        self.assertEqual(security.find_secret('DATABASE_URL=postgresql://postgres:hunter2@db:5432/x'),
                         'database_url_with_password')
        self.assertEqual(security.find_secret('-----BEGIN RSA PRIVATE KEY-----'), 'private_key')
        self.assertEqual(security.find_secret('GEMINI_API_KEY=abcd1234efgh5678ijkl'), 'assigned_secret')
        self.assertIsNone(security.find_secret('Your password must be at least 8 characters long.'))


class LoaderTests(TestCase):
    def test_front_matter_and_heading(self):
        doc = loaders.extract(Path('x.md'), 'md', FAQ.encode())
        self.assertEqual(doc.front_matter['title'], 'Help Center FAQ')
        self.assertEqual(doc.first_heading, 'Help Center FAQ')
        self.assertNotIn('category: help', doc.text)

    def test_pdf_text_is_extracted_per_page(self):
        doc = loaders.extract(Path('x.pdf'), 'pdf', make_pdf(['Meet up with the seller at the plaza.',
                                                               'Delivery is available from some sellers.']))
        self.assertEqual(doc.page_count, 2)
        self.assertIn('plaza', doc.pages[0][1])

    def test_pdf_without_text_layer(self):
        with self.assertRaises(loaders.NoExtractableTextError):
            loaders.extract(Path('x.pdf'), 'pdf', make_pdf(['', '']))

    def test_corrupt_pdf(self):
        with self.assertRaises(loaders.ExtractionError):
            loaders.extract(Path('x.pdf'), 'pdf', b'%PDF-1.4 this is not a pdf')


class IngestionTests(KBTestCase):
    def test_indexes_with_metadata(self):
        self.write('public/help/faq.md', FAQ)
        summary, provider = self.ingest()
        self.assertEqual(summary.count('indexed'), 1)
        doc = KnowledgeDocument.objects.get()
        self.assertEqual((doc.title, doc.category, doc.audience, doc.source_path, doc.file_type, doc.status),
                         ('Help Center FAQ', 'help', Audience.PUBLIC, 'public/help/faq.md', 'md', 'INDEXED'))
        self.assertIsNotNone(doc.indexed_at)
        chunks = list(doc.chunks.all())
        self.assertEqual([c.chunk_index for c in chunks], list(range(len(chunks))))
        self.assertEqual(doc.chunk_count, len(chunks))
        self.assertEqual(len(chunks[0].embedding), DIMS)
        self.assertEqual(chunks[0].embedding_model, provider.identity)
        self.assertEqual(provider.embedded_texts, len(chunks))

    def test_unchanged_file_makes_no_api_calls(self):
        self.write('public/help/faq.md', FAQ)
        self.ingest()
        summary, provider = self.ingest()
        self.assertEqual(summary.count('unchanged'), 1)
        self.assertEqual(provider.embedded_texts, 0)

    def test_changed_file_reuses_vectors_of_unchanged_chunks(self):
        path = self.write('public/help/faq.md', FAQ)
        self.ingest()
        path.write_text(FAQ + '\n## How do I cancel?\n\nCancel before the seller ships.\n', encoding='utf-8')
        summary, provider = self.ingest()
        result = summary.results[0]
        self.assertEqual(result.action, 'indexed')
        self.assertEqual(result.embedded, 1)
        self.assertEqual(result.reused, result.chunks - 1)
        self.assertEqual(provider.embedded_texts, 1)

    def test_force_reprocesses_without_reembedding(self):
        self.write('public/help/faq.md', FAQ)
        self.ingest()
        summary, provider = self.ingest(force=True)
        self.assertEqual(summary.results[0].action, 'indexed')
        self.assertEqual(provider.embedded_texts, 0)

    @override_settings(AI_KB_CHUNK_SIZE=60, AI_KB_CHUNK_OVERLAP=0)
    def test_duplicate_chunks_are_stored_once(self):
        repeated = 'Meet-up rules are agreed in chat with the seller.'
        self.write('public/help/dup.txt', '\n\n'.join([repeated] * 3 + ['Other content here, different.']))
        summary, provider = self.ingest()
        self.assertEqual(KnowledgeChunk.objects.filter(content=repeated).count(), 1)
        self.assertEqual(KnowledgeChunk.objects.count(), 2)
        self.assertEqual(provider.embedded_texts, 2)

    def test_secret_in_text_rejects_whole_document(self):
        self.write('public/help/leak.md', FAQ + '\nGEMINI_API_KEY=AIza' + 'B' * 35 + '\n')
        summary, provider = self.ingest()
        self.assertEqual(summary.results[0].action, 'rejected')
        doc = KnowledgeDocument.objects.get()
        self.assertEqual(doc.status, KnowledgeDocument.Status.REJECTED)
        self.assertNotIn('AIza', doc.status_detail)
        self.assertEqual(KnowledgeChunk.objects.count(), 0)
        self.assertEqual(provider.embedded_texts, 0)

    def test_secret_files_are_never_read(self):
        self.write('public/.env', 'SECRET_KEY=x')
        self.write('public/help/.env.local', 'SECRET_KEY=x')
        summary, _ = self.ingest()
        self.assertEqual(KnowledgeDocument.objects.count(), 0)
        self.assertFalse(any(r.action == 'indexed' for r in summary.results))

    def test_scanned_pdf_is_recorded_without_chunks(self):
        self.write('public/guides/scan.pdf', make_pdf(['']))
        summary, _ = self.ingest()
        self.assertEqual(summary.results[0].action, 'no_text')
        self.assertEqual(KnowledgeDocument.objects.get().status, KnowledgeDocument.Status.NO_TEXT)

    def test_text_pdf_is_indexed_with_pages(self):
        self.write('public/guides/meetup.pdf', make_pdf(['Meet up with the seller at an agreed public place.']))
        self.ingest()
        chunk = KnowledgeChunk.objects.get()
        self.assertEqual((chunk.page_start, chunk.page_end), (1, 1))
        self.assertEqual(KnowledgeDocument.objects.get().page_count, 1)

    def test_provider_outage_keeps_previous_index(self):
        path = self.write('public/help/faq.md', FAQ)
        self.ingest()
        before = list(KnowledgeChunk.objects.values_list('content', flat=True))
        path.write_text(FAQ + '\n## New\n\nBrand new answer text.\n', encoding='utf-8')
        summary, _ = self.ingest(provider=FailingProvider())
        self.assertTrue(summary.has_failures)
        self.assertEqual(list(KnowledgeChunk.objects.values_list('content', flat=True)), before)
        self.assertEqual(KnowledgeDocument.objects.get().status, KnowledgeDocument.Status.INDEXED)

    def test_audience_comes_from_folder_and_can_only_narrow(self):
        self.write('sellers/guides/guide.md', SELLER_DOC)
        self.write('sellers/guides/widen.md', '---\naudience: public\n---\n' + SELLER_DOC.replace('Guide', 'Two'))
        self.write('public/help/narrow.md', '---\naudience: admin\n---\n' + FAQ.split('---\n', 2)[2])
        self.ingest()
        audiences = dict(KnowledgeDocument.objects.values_list('source_path', 'audience'))
        self.assertEqual(audiences, {
            'sellers/guides/guide.md': Audience.SELLER,
            'sellers/guides/widen.md': Audience.SELLER,
            'public/help/narrow.md': Audience.ADMIN,
        })

    def test_files_outside_audience_folders_are_refused(self):
        path = self.write('loose.md', FAQ)
        summary, _ = self.ingest()
        self.assertEqual(summary.results, [])  # not discovered
        result = KnowledgeBaseIngestor(provider=CountingProvider(), root=self.root).ingest_file(path)
        self.assertEqual(result.action, 'skipped')

    def test_prune_removes_deleted_files(self):
        path = self.write('public/help/faq.md', FAQ)
        self.ingest()
        path.unlink()
        summary, _ = self.ingest()
        self.assertEqual(summary.orphaned, ['public/help/faq.md'])
        self.assertEqual(KnowledgeDocument.objects.count(), 1)
        summary, _ = self.ingest(prune=True)
        self.assertEqual(summary.pruned, ['public/help/faq.md'])
        self.assertEqual(KnowledgeDocument.objects.count(), 0)

    def test_dry_run_writes_nothing(self):
        self.write('public/help/faq.md', FAQ)
        summary, provider = self.ingest(dry_run=True)
        self.assertEqual(summary.count('would_index'), 1)
        self.assertEqual(KnowledgeDocument.objects.count(), 0)
        self.assertEqual(provider.embedded_texts, 0)


class RetrievalTests(KBTestCase):
    def setUp(self):
        super().setUp()
        self.write('public/help/faq.md', FAQ)
        self.write('sellers/guides/guide.md', SELLER_DOC)
        self.ingest(provider=get_embedding_provider())

    def test_relevant_chunk_ranks_first(self):
        results = search('How do I pay for my order in cash?', {Audience.PUBLIC})
        self.assertEqual(results[0].section, 'Help Center FAQ > How do I pay?')
        self.assertEqual(results[0].title, 'Help Center FAQ')
        self.assertGreater(results[0].score, results[-1].score)

    def test_public_users_never_get_seller_documents(self):
        results = search('Bagsak Presyo surplus harvest discount', {Audience.PUBLIC}, top_k=20, min_score=-1)
        self.assertTrue(results)  # public chunks come back, just never the seller one
        self.assertTrue(all(r.audience == Audience.PUBLIC for r in results))
        seller_results = search('Bagsak Presyo surplus harvest discount', {Audience.PUBLIC, Audience.SELLER})
        self.assertEqual(seller_results[0].audience, Audience.SELLER)

    def test_unknown_audience_values_are_ignored(self):
        self.assertEqual(search('pay', {'EVERYTHING'}), [])

    def test_other_embedding_models_are_not_compared(self):
        other = HashingEmbeddingProvider(model='other', dimensions=32)
        self.assertEqual(search('pay', {Audience.PUBLIC}, provider=other), [])

    def test_min_score_filters(self):
        self.assertEqual(search('completely unrelated zebra', {Audience.PUBLIC}, min_score=0.99), [])

    def test_bad_queries(self):
        with self.assertRaises(RetrievalError):
            search('   ', {Audience.PUBLIC})
        with self.assertRaises(RetrievalError):
            search('x' * 2001, {Audience.PUBLIC})

    def test_audiences_for_user(self):
        from django.contrib.auth.models import AnonymousUser

        buyer = User.objects.create_user(email='b@example.com', name='Buyer', password='Pass-word-123')
        pending = User.objects.create_user(email='p@example.com', name='Pending', password='Pass-word-123')
        SellerProfile.objects.create(user=pending, shop_name='Pending Farm')
        seller = User.objects.create_user(email='s@example.com', name='Seller', password='Pass-word-123')
        SellerProfile.objects.create(user=seller, shop_name='Farm', status=SellerProfile.Status.APPROVED)
        admin = User.objects.create_user(email='a@example.com', name='Admin', password='Pass-word-123',
                                         role=User.Role.ADMIN)

        self.assertEqual(audiences_for_user(AnonymousUser()), {Audience.PUBLIC})
        self.assertEqual(audiences_for_user(None), {Audience.PUBLIC})
        self.assertEqual(audiences_for_user(buyer), {Audience.PUBLIC})
        self.assertEqual(audiences_for_user(pending), {Audience.PUBLIC})
        self.assertEqual(audiences_for_user(seller), {Audience.PUBLIC, Audience.SELLER})
        self.assertEqual(audiences_for_user(admin), {Audience.PUBLIC, Audience.SELLER, Audience.ADMIN})


class SteeredProvider(HashingEmbeddingProvider):
    """Chunks containing `near` sit slightly closer to every query (0.995 vs 0.989), like compressed real scores."""

    def __init__(self, near):
        super().__init__(model='steered', dimensions=4)
        self.near = near

    def _vector(self, text):
        return [1.0, 0.0, 0.0, 0.0] if self.near in text else [0.97, 0.243, 0.0, 0.0]

    def embed_documents(self, texts, titles=None):
        return [self._vector(t) for t in texts]

    def embed_query(self, text):
        return [1.0, 0.1, 0.0, 0.0]


POLICIES = """# Subscription Policy

## Free plan

Every seller starts on the free plan with BagsakAni basics.

## Pro — 99 for 30 days

Upgrade for more listings and priority placement.
"""

TERMS = """# Terms

## Buyers and sellers

BagsakAni is a marketplace that connects buyers with local farmers.

## Changes to these Terms

We may update BagsakAni terms; continued use of BagsakAni means you accept them.
"""


class HybridRerankTests(KBTestCase):
    """Embedding scores of short policy chunks are compressed; keyword and definition signals must reorder them."""

    def test_lexical_bonus_signals(self):
        self.assertEqual(lexical_bonus('What is BagsakAni?', 'Terms', 'Changes', 'We may update BagsakAni terms.'), 0.0)
        definition = lexical_bonus('What is BagsakAni?', 'Terms', 'Buyers', 'BagsakAni is a marketplace.')
        self.assertAlmostEqual(definition, 0.1)
        heading = lexical_bonus('How does BagsakAni Pro work?', 'Subscription Policy', 'Pro plan', 'Upgrade.')
        body = lexical_bonus('How does BagsakAni Pro work?', 'Subscription Policy', 'Free', 'Not a pro feature.')
        self.assertGreater(heading, body)
        self.assertGreater(body, 0.0)
        # whole words only: "pro" must not match "product" or "provide"
        self.assertEqual(lexical_bonus('Pro', 'Products', 'We provide produce', 'products'), 0.0)

    def test_heading_keyword_outranks_closer_vector(self):
        self.write('public/policies/subscription.md', POLICIES)
        provider = SteeredProvider(near='free plan')
        self.ingest(provider=provider)
        with self.settings(AI_KB_HYBRID_RERANK=False):
            self.assertIn('Free plan', search('How does BagsakAni Pro work?', {Audience.PUBLIC}, top_k=1,
                                              provider=provider)[0].section)
        result = search('How does BagsakAni Pro work?', {Audience.PUBLIC}, top_k=1, provider=provider)[0]
        self.assertIn('Pro', result.section)
        expected = (0.97 + 0.0243) / ((1.01 ** 0.5) * ((0.97 ** 2 + 0.243 ** 2) ** 0.5))
        self.assertAlmostEqual(result.score, round(expected, 4), places=3)  # reported score is still cosine

    def test_definition_question_finds_the_definition(self):
        self.write('public/policies/terms.md', TERMS)
        provider = SteeredProvider(near='continued use')
        self.ingest(provider=provider)
        result = search('What is BagsakAni?', {Audience.PUBLIC}, top_k=1, provider=provider)[0]
        self.assertIn('BagsakAni is a marketplace', result.content)

    def test_min_score_still_applies_to_vector_score(self):
        self.write('public/policies/subscription.md', POLICIES)
        provider = SteeredProvider(near='free plan')
        self.ingest(provider=provider)
        results = search('How does BagsakAni Pro work?', {Audience.PUBLIC}, min_score=0.993, provider=provider)
        self.assertTrue(results)
        self.assertTrue(all('Free plan' in r.section for r in results))

    def test_answer_far_down_the_vector_order_is_still_reranked(self):
        # Production: the "Pro" chunk ranked 37th of 78 by vector score; a 20-chunk pool never saw it.
        sections = ''.join(f'## Topic {i}\n\nGeneral free plan note number {i}.\n\n' for i in range(40))
        self.write('public/policies/subscription.md',
                   '# Subscription Policy\n\n' + sections + '## Pro — 99 for 30 days\n\nUpgrade for more listings.\n')
        provider = SteeredProvider(near='free plan')
        self.ingest(provider=provider)
        result = search('How does BagsakAni Pro work?', {Audience.PUBLIC}, top_k=5, provider=provider)
        self.assertIn('Pro', result[0].section)
        with self.settings(AI_KB_RERANK_POOL=20):
            narrow = search('How does BagsakAni Pro work?', {Audience.PUBLIC}, top_k=5, provider=provider)
        self.assertFalse(any('Pro' in r.section for r in narrow))  # the old default missed it


class CommandTests(KBTestCase):
    def test_ingest_search_and_check_commands(self):
        self.write('public/help/faq.md', FAQ)
        out = StringIO()
        call_command('ingest_knowledge_base', '--dry-run', stdout=out)
        self.assertIn('would_index', out.getvalue())
        self.assertEqual(KnowledgeDocument.objects.count(), 0)

        out = StringIO()
        call_command('ingest_knowledge_base', stdout=out)
        self.assertIn('indexed', out.getvalue())

        out = StringIO()
        call_command('search_knowledge_base', 'How do I pay?', stdout=out)
        self.assertIn('Help Center FAQ', out.getvalue())

        out = StringIO()
        call_command('check_knowledge_base', stdout=out)
        self.assertIn('Knowledge base ready', out.getvalue())

    @override_settings(AI_EMBEDDING_PROVIDER='nope')
    def test_misconfigured_provider_fails_cleanly(self):
        with self.assertRaises(CommandError):
            call_command('ingest_knowledge_base', stdout=StringIO())
