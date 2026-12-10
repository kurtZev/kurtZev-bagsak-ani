"""
"How it works" guides (owner 2026-12-10): which guides a person finished and
which first-visit offers they put off ("Later"). Kept on the user so the
ticks follow them to a new phone; the app keeps a local copy as fallback.

GET  /api/users/me/guides/  -> {"done": {id: "2026-12-10"}, "later": {role: "2026-12-10"}, "guides": [...]}
POST /api/users/me/guides/  {"done": id} | {"undone": id} | {"later": role}
"""
from django.utils import timezone
from rest_framework import permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

GUIDES = {
    # id: role
    'buyer_order': 'buyer',
    'farmer_quick_sell': 'farmer',
    'farmer_walk_in': 'farmer',
    'farmer_spoiled': 'farmer',
    'farmer_money_book': 'farmer',
    'farmer_deliveries': 'own_vehicle',
}
ROLES = {'buyer', 'farmer', 'own_vehicle'}


def state(user):
    g = user.guides if isinstance(user.guides, dict) else {}
    done = {k: v for k, v in (g.get('done') or {}).items() if k in GUIDES}
    later = {k: v for k, v in (g.get('later') or {}).items() if k in ROLES}
    return {'done': done, 'later': later}


class GuidesView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        out = state(request.user)
        out['guides'] = [{'id': k, 'role': v} for k, v in GUIDES.items()]
        return Response(out)

    def post(self, request):
        s = state(request.user)
        today = timezone.localdate().isoformat()
        d = request.data
        if d.get('done') in GUIDES:
            s['done'][d['done']] = today
        elif d.get('undone') in GUIDES:
            s['done'].pop(d['undone'], None)
        elif d.get('later') in ROLES:
            s['later'][d['later']] = today
        else:
            return Response({'detail': 'Unknown guide.'}, status=status.HTTP_400_BAD_REQUEST)
        request.user.guides = s
        request.user.save(update_fields=['guides', 'updated_at'])
        return Response(s)
