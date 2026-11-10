"""
Request-wide time budget for AI calls.

One chat message can make several provider calls in a row (planner, RAG
retrieval embedding, RAG answer, composer, a composer retry). Each call has
its own timeout, but together they could outlast the mobile app's request
timeout -- and on a sleeping Render free instance the cold start already used
part of it. A view opens a budget once:

    with time_budget(settings.AI_CHAT_TIME_BUDGET_SECONDS):
        ...

and every LLM / embedding call inside clips its own timeout to what is left,
or fails fast with a timeout error when less than MIN_CALL_SECONDS remain,
instead of starting a call that cannot finish in time. Nested budgets can
only shorten the deadline. Stored in a contextvar, so concurrent requests
(threads or async tasks) never share a budget.
"""
import contextvars
import time
from contextlib import contextmanager
from typing import Optional

MIN_CALL_SECONDS = 2.0

_deadline: contextvars.ContextVar = contextvars.ContextVar('bagsakani_ai_deadline', default=None)


@contextmanager
def time_budget(seconds):
    """Limit every AI call inside the block to finish within `seconds` (None/0 = no limit)."""
    if not seconds or float(seconds) <= 0:
        yield
        return
    current = _deadline.get()
    new = time.monotonic() + float(seconds)
    token = _deadline.set(new if current is None else min(current, new))
    try:
        yield
    finally:
        _deadline.reset(token)


def remaining() -> Optional[float]:
    """Seconds left in the current budget, or None when no budget is active."""
    deadline = _deadline.get()
    if deadline is None:
        return None
    return deadline - time.monotonic()
