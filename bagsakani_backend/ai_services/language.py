"""
The app language for AI answers: English, Filipino or Hiligaynon.

The Flutter app sends the language chosen in Settings → Language as the
``Accept-Language`` header on every API request. ``AppLanguageMiddleware``
stores it for the request, so the assistant, the help-documentation answers
and the freshness scanner can all write their text in that language without
any endpoint changing. Requests without the header (older app versions,
the admin) stay English.
"""
import contextvars
from contextlib import contextmanager

ENGLISH = 'en'
FILIPINO = 'fil'
HILIGAYNON = 'hil'
SUPPORTED = (ENGLISH, FILIPINO, HILIGAYNON)

# Names the model understands, in the words used in prompts.
NAMES = {
    ENGLISH: 'English',
    FILIPINO: 'Filipino (Tagalog)',
    HILIGAYNON: 'Hiligaynon (Ilonggo)',
}

_ALIASES = {'tl': FILIPINO, 'tgl': FILIPINO, 'fil': FILIPINO, 'hil': HILIGAYNON, 'en': ENGLISH}

_current = contextvars.ContextVar('bagsakani_app_language', default=ENGLISH)


def normalize(value) -> str:
    """``'fil'``, ``'hil'`` or ``'en'`` for a language code or an Accept-Language value."""
    if not isinstance(value, str):
        return ENGLISH
    for part in value.split(','):
        tag = part.split(';')[0].strip().lower().replace('_', '-')
        primary = tag.split('-')[0]
        if primary in _ALIASES:
            return _ALIASES[primary]
    return ENGLISH


def current_language() -> str:
    return _current.get()


@contextmanager
def use_language(code):
    token = _current.set(normalize(code))
    try:
        yield _current.get()
    finally:
        _current.reset(token)


def reply_language_instruction(language=None) -> str:
    """One prompt line telling the model which language to write in."""
    language = language or current_language()
    if language == ENGLISH:
        return ('REPLY_LANGUAGE: English. If the user clearly writes in Filipino (Tagalog) or Hiligaynon '
                '(Ilonggo), reply in that language instead.')
    return (f'REPLY_LANGUAGE: {NAMES[language]}. The user set the app to this language: write the whole reply '
            f'in natural, simple {NAMES[language]} that local farmers and buyers use, unless the user clearly '
            'writes in another language. Keep product names, shop names, peso amounts, dates and app button '
            'names exactly as given.')


class AppLanguageMiddleware:
    """Makes the app's ``Accept-Language`` the AI language for this request."""

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        with use_language(request.headers.get('Accept-Language')):
            return self.get_response(request)
