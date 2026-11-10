"""
Storage for the AI assistant's knowledge base: BagsakAni documentation split
into chunks with one embedding each.

Only files from the knowledge-base documents folder are stored here (see
knowledge_base.ingestion). Marketplace records (products, orders, sellers) and
private seller files (verification documents, receipts) are never copied in.

`embedding` is a pgvector `vector` column with no fixed dimension, so the
embedding model can change without a schema migration. Each chunk records the
provider identity that produced its vector, and retrieval only compares
vectors of the currently configured identity.
"""
from django.db import models
from django.utils.translation import gettext_lazy as _
from pgvector.django import VectorField


class Audience(models.TextChoices):
    """Who may receive a document's text. Ordered from widest to narrowest."""
    PUBLIC = 'PUBLIC', _('Everyone')
    SELLER = 'SELLER', _('Approved sellers')
    ADMIN = 'ADMIN', _('Administrators')


AUDIENCE_RANK = {Audience.PUBLIC: 0, Audience.SELLER: 1, Audience.ADMIN: 2}


class KnowledgeDocument(models.Model):
    class Status(models.TextChoices):
        INDEXED = 'INDEXED', _('Indexed')
        NO_TEXT = 'NO_TEXT', _('No readable text')
        REJECTED = 'REJECTED', _('Rejected (possible secret)')
        FAILED = 'FAILED', _('Failed')

    class FileType(models.TextChoices):
        MARKDOWN = 'md', _('Markdown')
        TEXT = 'txt', _('Plain text')
        PDF = 'pdf', _('PDF')

    # Path relative to the documents folder, with forward slashes.
    source_path = models.CharField(max_length=500, unique=True)
    title = models.CharField(max_length=255)
    category = models.CharField(max_length=100, db_index=True)
    audience = models.CharField(max_length=10, choices=Audience.choices, default=Audience.PUBLIC, db_index=True)
    file_type = models.CharField(max_length=10, choices=FileType.choices)

    # SHA-256 of the file bytes; an unchanged file is not processed again.
    content_hash = models.CharField(max_length=64)
    status = models.CharField(max_length=20, choices=Status.choices, db_index=True)
    status_detail = models.CharField(max_length=500, blank=True, default='')
    chunk_count = models.PositiveIntegerField(default=0)
    page_count = models.PositiveIntegerField(null=True, blank=True)

    embedding_model = models.CharField(max_length=200, blank=True, default='')
    chunker_version = models.CharField(max_length=20, blank=True, default='')
    indexed_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = _('Knowledge Document')
        verbose_name_plural = _('Knowledge Documents')
        ordering = ['category', 'title']

    def __str__(self):
        return f'{self.title} ({self.source_path})'


class KnowledgeChunk(models.Model):
    document = models.ForeignKey(KnowledgeDocument, on_delete=models.CASCADE, related_name='chunks')
    chunk_index = models.PositiveIntegerField()
    # Heading path for Markdown ("Payment Policy > GCash"); blank otherwise.
    section = models.CharField(max_length=500, blank=True, default='')
    page_start = models.PositiveIntegerField(null=True, blank=True)
    page_end = models.PositiveIntegerField(null=True, blank=True)
    content = models.TextField()
    # SHA-256 of the exact text that was embedded (title + section + content).
    # Identical chunks inside one document are stored once, and an unchanged
    # chunk keeps its vector when the document is re-indexed.
    content_hash = models.CharField(max_length=64)
    char_count = models.PositiveIntegerField()
    embedding = VectorField(null=True, blank=True)
    embedding_model = models.CharField(max_length=200, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = _('Knowledge Chunk')
        verbose_name_plural = _('Knowledge Chunks')
        ordering = ['document_id', 'chunk_index']
        constraints = [
            models.UniqueConstraint(fields=['document', 'chunk_index'], name='kb_chunk_unique_index'),
            models.UniqueConstraint(fields=['document', 'content_hash'], name='kb_chunk_unique_content'),
        ]
        indexes = [
            models.Index(fields=['content_hash', 'embedding_model'], name='kb_chunk_hash_model_idx'),
        ]

    def __str__(self):
        return f'{self.document.title} #{self.chunk_index}'
