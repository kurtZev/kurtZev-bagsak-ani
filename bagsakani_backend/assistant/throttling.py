"""
Extra limits for POST /api/ai/chat/, on top of the hourly `ai_chat` scope
applied by the default ScopedWriteThrottle. Each message can cost several
paid LLM and embedding calls, so bursts and daily totals are bounded too.
All counters are per signed-in user (config.throttling.UserThrottle).
"""
from config.throttling import UserThrottle


class AIChatBurstThrottle(UserThrottle):
    methods = ('POST',)
    scope = 'ai_chat_burst'


class AIChatDailyThrottle(UserThrottle):
    methods = ('POST',)
    scope = 'ai_chat_daily'
