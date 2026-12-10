"""Helpers for plain staff report pages: one template, CSV from the same rows."""
import csv
import io

from django.http import HttpResponse
from django.template.response import TemplateResponse


def _safe(value):
    text = '' if value is None else str(value)
    return "'" + text if text[:1] in ('=', '+', '-', '@') and not text.lstrip('-').replace('.', '', 1).isdigit() else text


def csv_response(filename, sections):
    buffer = io.StringIO()
    buffer.write('﻿')
    writer = csv.writer(buffer)
    for i, section in enumerate(sections):
        if i:
            writer.writerow([])
        if section.get('title') and len(sections) > 1:
            writer.writerow([section['title']])
        writer.writerow(section['columns'])
        for row in section['rows']:
            writer.writerow([_safe(c) for c in row])
    response = HttpResponse(buffer.getvalue(), content_type='text/csv; charset=utf-8')
    response['Content-Disposition'] = f'attachment; filename="{filename}"'
    return response


def render_report(request, admin_site, *, title, sections, intro='', csv_url='', pdf_url='', filters=None,
                  guide_id=''):
    context = {
        **admin_site.each_context(request),
        'title': title, 'intro': intro, 'sections': sections, 'csv_url': csv_url, 'pdf_url': pdf_url,
        'filters': filters or [], 'guide_id': guide_id,
    }
    return TemplateResponse(request, 'admin_ui/simple_report.html', context)
