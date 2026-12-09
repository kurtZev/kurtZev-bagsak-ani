"""
The farm's delivery days as buyers read them, in one plain line:

    Delivers: Tue, Fri · order by 5 PM the day before
    Delivers: Every day · order by 10 AM the same day · Poblacion only

Empty when the farmer has not set any delivery day (the app hides the line).
"""
DAY_SHORT = {'MON': 'Mon', 'TUE': 'Tue', 'WED': 'Wed', 'THU': 'Thu', 'FRI': 'Fri', 'SAT': 'Sat', 'SUN': 'Sun'}
ORDER = list(DAY_SHORT)


def _time(t):
    hour = t.hour % 12 or 12
    suffix = 'AM' if t.hour < 12 else 'PM'
    return f'{hour}:{t.minute:02d} {suffix}' if t.minute else f'{hour} {suffix}'


def delivery_schedule_text(seller):
    days = [d for d in ORDER if d in (seller.delivery_days or [])]
    if not days:
        return ''
    if len(days) == 7:
        parts = ['Delivers: Every day']
    elif days == ORDER[:6]:
        parts = ['Delivers: Mon to Sat']
    elif days == ORDER[:5]:
        parts = ['Delivers: Mon to Fri']
    else:
        parts = ['Delivers: ' + ', '.join(DAY_SHORT[d] for d in days)]
    if seller.delivery_cutoff_time:
        when = 'the day before' if seller.delivery_cutoff_day_before else 'the same day'
        parts.append(f'order by {_time(seller.delivery_cutoff_time)} {when}')
    note = (seller.delivery_days_note or '').strip()
    if note:
        parts.append(note)
    return ' · '.join(parts)
