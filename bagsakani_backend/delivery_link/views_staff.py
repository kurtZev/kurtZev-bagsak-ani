"""Staff API: order history, Stuck list (staff + SmartPath support), overrides (super admin)."""
from django.shortcuts import get_object_or_404
from rest_framework import permissions, status
from rest_framework.response import Response
from rest_framework.views import APIView

from accounts.permissions import IsAdminRole
from orders.models import Order

from . import staff


class OrderHistoryView(APIView):
    """GET /api/admin/orders/<id>/history/"""
    permission_classes = [permissions.IsAuthenticated, IsAdminRole]

    def get(self, request, order_id):
        return Response(staff.history(get_object_or_404(Order, pk=order_id)))


class StuckOrdersView(APIView):
    """GET /api/admin/orders/stuck/?minutes="""
    permission_classes = [permissions.IsAuthenticated, IsAdminRole]

    def get(self, request):
        try:
            minutes = int(request.query_params.get('minutes') or 0) or None
        except ValueError:
            minutes = None
        rows = staff.stuck(minutes=minutes)
        return Response({'minutes': minutes or staff.stuck_minutes(), 'count': len(rows), 'rows': rows})


class OrderOverrideView(APIView):
    """POST /api/admin/orders/<id>/override/ {action, reason, seller_id?, window_from?, window_to?, rider_id?, reference?}"""
    permission_classes = [permissions.IsAuthenticated, IsAdminRole]

    def get(self, request, order_id):
        return Response({'actions': staff.ACTIONS, 'allowed': request.user.is_superuser})

    def post(self, request, order_id):
        if not request.user.is_superuser:
            return Response({'detail': 'Only a super admin can do this.'}, status=status.HTTP_403_FORBIDDEN)
        order = get_object_or_404(Order, pk=order_id)
        d = request.data
        try:
            staff.override(request.user, order, d.get('action'), d.get('reason'), seller_id=d.get('seller_id'),
                           window_from=d.get('window_from'), window_to=d.get('window_to'),
                           rider_id=d.get('rider_id'), reference=d.get('reference') or '')
        except staff.OverrideError as exc:
            return Response({'detail': exc.message}, status=exc.status)
        order.refresh_from_db()
        return Response(staff.history(order))
