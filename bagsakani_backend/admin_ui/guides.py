"""
Step-by-step help panels for staff pages (owner 2026-12-10). Plain HTML and
JavaScript in admin_ui/guide_panel.html: no new dependency.

Each step has plain words and, when it points at something, a CSS selector.
The panel lights that part up and catches every click, so nothing is pressed.
Finished / Later is kept in the browser (localStorage).
"""


def _stuck(user):
    if user.is_superuser:
        last = ("As super admin you can do a step for someone: open the order, then 'Do a step', and write "
                "the reason. It is saved in the order's history.")
    else:
        last = "You can look and call. Only a BagsakAni super admin can do a step or move money."
    return [
        {'text': 'This page lists orders whose step has not moved for a while. The longest wait is at the top.',
         'sel': '#content-main table'},
        {'text': 'The Step column says what the order waits for: the coordinator to accept, the buyer to pay, '
                 'the payment to be checked, or a rider.', 'sel': '#content-main th:nth-child(2)'},
        {'text': 'Call or Text opens your own phone. There is no paid SMS.', 'sel': "#content-main a[href^='tel:']"},
        {'text': 'Open the order number to see its whole history: who did what, and when.',
         'sel': '#content-main td a'},
        {'text': last, 'sel': ''},
        {'text': 'Change Minutes to see orders that waited less or more.', 'sel': "input[name='minutes']"},
    ]


def _order(user):
    steps = [
        {'text': 'This is one order: the buyer, the farms, the lines and the money.', 'sel': '#content-main fieldset'},
        {'text': 'Order history is at the bottom: every step with who did it and when.', 'sel': '#events-group'},
        {'text': 'Stuck orders opens the list of orders that have waited too long.',
         'sel': ".object-tools a[href*='stuck']"},
    ]
    if user.is_superuser:
        steps.append({'text': "Do a step: accept, mark paid, send to pick up, cancel, or refund the delivery fee. "
                              "Write the reason; it goes into the history.",
                      'sel': ".object-tools a[href*='override']"})
    else:
        steps.append({'text': 'You can read everything here. Changing money is for BagsakAni admins only.', 'sel': ''})
    return steps


def _mao_queue(user):
    return [
        {'text': 'These farmers are waiting for your check. Each one shows how many working days are left.',
         'sel': 'main a.card'},
        {'text': 'The numbers at the top count every case: waiting, with the province, verified.', 'sel': '.stats'},
        {'text': 'Open a farmer to see the ID, papers and farm photos.', 'sel': 'main a.card'},
        {'text': 'Cases not checked in time move up: to the provincial office, then to BagsakAni. '
                 'You can still act on them.', 'sel': 'main p.muted'},
        {'text': 'The menu has verified producers, market prices and the monthly summary.', 'sel': 'header nav'},
    ]


def _mao_detail(user):
    return [
        {'text': 'Check the name, the ID and the farm photos.', 'sel': 'main h1'},
        {'text': "Called the farmer and the number is theirs? Press 'The number is theirs'.",
         'sel': "form:has(input[value='PHONE_CONFIRMED'])"},
        {'text': 'Verify when the farm is real.', 'sel': "form:has(input[value='VERIFY'])"},
        {'text': 'Not sure? Schedule a field visit, or ask for more papers.',
         'sel': "form:has(input[value='NEEDS_MORE'])"},
        {'text': 'This guide never presses a button. Nothing is saved until you press one yourself.', 'sel': ''},
    ]


GUIDES = {
    'stuck': ('Stuck orders', _stuck),
    'order': ('Order history', _order),
    'mao_queue': ('Checking farmers', _mao_queue),
    'mao_detail': ('One farmer', _mao_detail),
}


def guide(guide_id, user):
    title, steps = GUIDES[guide_id]
    return {'id': guide_id, 'title': title, 'steps': steps(user),
            'done': 'Done! You can replay this any time with the "How it works" link on this page.'}
