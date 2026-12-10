from django import template

from admin_ui.guides import guide

register = template.Library()


@register.inclusion_tag('admin_ui/guide_panel.html', takes_context=True)
def guide_panel(context, guide_id):
    request = context.get('request')
    user = getattr(request, 'user', None) or context.get('user')
    return {'guide': guide(guide_id, user)}
