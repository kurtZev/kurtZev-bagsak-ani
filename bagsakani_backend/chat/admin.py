from django.contrib import admin
from django.core.exceptions import PermissionDenied
from django.urls import path, reverse

from admin_ui.reports import csv_response, render_report

from .models import ContactShareAttempt, Conversation, Message


class MessageInline(admin.TabularInline):
    model = Message
    extra = 0
    readonly_fields = ('sender', 'message_type', 'content', 'image', 'is_read', 'read_at', 'created_at')
    can_delete = False


@admin.register(Conversation)
class ConversationAdmin(admin.ModelAdmin):
    list_display = ('id', 'buyer', 'farmer', 'product', 'updated_at', 'created_at')
    search_fields = ('buyer__name', 'buyer__email', 'farmer__name', 'farmer__email', 'product__name')
    list_filter = ('created_at', 'updated_at')
    inlines = [MessageInline]


@admin.register(Message)
class MessageAdmin(admin.ModelAdmin):
    list_display = ('id', 'conversation', 'sender', 'message_type', 'is_read', 'read_at', 'created_at')
    search_fields = ('content', 'sender__name', 'sender__email')
    list_filter = ('message_type', 'is_read', 'created_at')


@admin.register(ContactShareAttempt)
class ContactShareAttemptAdmin(admin.ModelAdmin):
    """Contact details typed before a paid order (shown hidden). Kinds only, never the text."""
    list_display = ('created_at', 'user', 'kind', 'conversation')
    list_filter = ('kind', 'created_at')
    search_fields = ('user__name', 'user__email')
    readonly_fields = ('user', 'conversation', 'kind', 'created_at')

    def has_add_permission(self, request):
        return False

    def has_change_permission(self, request, obj=None):
        return False

    def get_urls(self):
        view = self.admin_site.admin_view
        return [
            path('top/', view(self.top_view), name='chat_contactshareattempt_top'),
            path('leakage/', view(self.leakage_view), name='chat_contactshareattempt_leakage'),
        ] + super().get_urls()

    TOP_COLUMNS = ['User ID', 'Name', 'Email', 'Attempts', 'Chats', 'Kinds', 'Last attempt']

    def top_view(self, request):
        from .leakage import top_attempts

        if not self.has_view_permission(request):
            raise PermissionDenied
        sections = [{'title': '', 'columns': self.TOP_COLUMNS, 'rows': top_attempts()}]
        if request.GET.get('format') == 'csv':
            return csv_response('contact-attempts-30-days.csv', sections)
        return render_report(
            request, self.admin_site, title='Contact details typed before a paid order (last 30 days)',
            intro='People who typed phone numbers, emails or chat-app contacts before their first paid order '
                  'with the other person. The other person saw them hidden. This is for a friendly reminder, '
                  'not a penalty.',
            sections=sections, csv_url=reverse('admin:chat_contactshareattempt_top') + '?format=csv')

    STOPPED_COLUMNS = ['Buyer', 'Farmer', 'Store', 'Finished orders', 'Last finished order', 'Messages',
                       'Last message', 'Numbers shown']
    CHATTY_COLUMNS = ['Buyer', 'Farmer', 'Store', 'Messages', 'Last message']

    def leakage_view(self, request):
        from .leakage import CHATTY_MESSAGES, STOPPED_DAYS, pairs

        if not self.has_view_permission(request):
            raise PermissionDenied
        stopped, chatty = pairs()
        sections = [
            {'title': f'Ordered before, no order in {STOPPED_DAYS} days (both still signing in)',
             'columns': self.STOPPED_COLUMNS, 'rows': stopped},
            {'title': f'{CHATTY_MESSAGES} or more messages, never ordered',
             'columns': self.CHATTY_COLUMNS, 'rows': chatty},
        ]
        if request.GET.get('format') == 'csv':
            return csv_response('deals-that-may-have-left-the-app.csv', sections)
        return render_report(
            request, self.admin_site, title='Deals that may have left the app',
            intro='Plain counts only. A pair here may simply have stopped needing each other. Use it to see '
                  'where the app could help more (delivery, price, payment protection), not to accuse anyone.',
            sections=sections, csv_url=reverse('admin:chat_contactshareattempt_leakage') + '?format=csv')
