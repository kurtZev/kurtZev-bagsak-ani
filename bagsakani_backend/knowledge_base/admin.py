from django.contrib import admin

from .models import KnowledgeChunk, KnowledgeDocument


class KnowledgeChunkInline(admin.TabularInline):
    model = KnowledgeChunk
    fields = ('chunk_index', 'section', 'page_start', 'page_end', 'char_count', 'content')
    readonly_fields = fields
    extra = 0
    can_delete = False
    show_change_link = False

    def has_add_permission(self, request, obj=None):
        return False


@admin.register(KnowledgeDocument)
class KnowledgeDocumentAdmin(admin.ModelAdmin):
    """Read-only: the files on disk are the source of truth; edit them and re-run ingestion."""
    list_display = ('title', 'category', 'audience', 'status', 'chunk_count', 'indexed_at', 'source_path')
    list_filter = ('status', 'audience', 'category', 'file_type')
    search_fields = ('title', 'source_path')
    readonly_fields = [f.name for f in KnowledgeDocument._meta.fields]
    inlines = [KnowledgeChunkInline]

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False
