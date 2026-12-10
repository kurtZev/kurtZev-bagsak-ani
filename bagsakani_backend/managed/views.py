"""
Managed by SmartPath API.

Farmer (his own store):
  GET  /api/managed/                     status, plans, this month, waiting approvals
  POST /api/managed/start/ {plan, consent: true}
  POST /api/managed/pay/                 pay this month (pay to account)
  POST /api/managed/pause/ | resume/ | stop/
  GET  /api/managed/activity/            "Done by SmartPath (name) for you"
  GET  /api/managed/access/              "Who opened your store"
  GET  /api/managed/approvals/           waiting for his OK (and answered)
  POST /api/managed/approvals/<id>/approve/ | decline/
  GET/POST /api/managed/send/            "Send to my manager" (note + photos)

SmartPath managers:
  GET  /api/managed/staff/stores/                   farms that hired us
  GET  /api/managed/staff/stores/<seller_id>/       one farm: photos sent, waiting, done
  POST /api/managed/staff/stores/<seller_id>/act/   {method, path, data, expected_updated_at, photo_ids}
  POST /api/managed/staff/submissions/<id>/done/
"""
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import permissions, status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.response import Response
from rest_framework.views import APIView

from . import services
from .models import ManagedAccess, ManagedAction, ManagedApproval, ManagedStore, ManagedSubmission
from .services import ManagedDenied


def _err(e):
    return Response({'detail': e.message, 'code': e.code}, status=e.status)


def _seller(request):
    from sellers.models import SellerProfile

    return SellerProfile.objects.filter(user=request.user).first()


class _FarmerView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def initial(self, request, *args, **kwargs):
        super().initial(request, *args, **kwargs)
        if services.ACTING.get() is not None:
            # A manager can never use the farmer's Managed by SmartPath page (consent, pay, approve).
            self.permission_denied(request, message='Only the farmer can open this.')
        self.seller = _seller(request)
        if self.seller is None:
            self.permission_denied(request, message='Farmers only.')


class StatusView(_FarmerView):
    def get(self, request):
        return Response(services.status_json(self.seller))


class StartView(_FarmerView):
    def post(self, request):
        try:
            services.start(self.seller, request.data.get('plan'), request.data.get('consent') in (True, 'true', '1'))
        except ManagedDenied as e:
            return _err(e)
        return Response(services.status_json(self.seller))


class PayView(_FarmerView):
    def post(self, request):
        from escrow import client
        from escrow import services as escrow_services

        if not services.enabled():
            return _err(ManagedDenied('Managed by SmartPath is not offered right now.'))
        try:
            p = escrow_services.start_managed_payment(self.seller)
        except (escrow_services.EscrowError, client.PaymentUnavailable, client.PaymentError) as e:
            return Response({'detail': getattr(e, 'message', None) or str(e) or 'Paying is not possible right now.'},
                            status=getattr(e, 'status', 400) or 400)
        return Response({'payment': escrow_services.payment_json(p, request)})


class _Switch(_FarmerView):
    fn = None

    def post(self, request):
        try:
            type(self).fn(self.seller)
        except ManagedDenied as e:
            return _err(e)
        return Response(services.status_json(self.seller))


class PauseView(_Switch):
    fn = staticmethod(services.pause)


class ResumeView(_Switch):
    fn = staticmethod(services.resume)


class StopView(_Switch):
    fn = staticmethod(services.stop)


class ActivityView(_FarmerView):
    def get(self, request):
        rows = ManagedAction.objects.filter(seller=self.seller)[:100]
        return Response({'results': [services.action_json(a) for a in rows]})


class AccessView(_FarmerView):
    def get(self, request):
        rows = ManagedAccess.objects.filter(seller=self.seller)[:100]
        return Response({'results': [services.access_json(a) for a in rows]})


class ApprovalsView(_FarmerView):
    def get(self, request):
        rows = ManagedApproval.objects.filter(seller=self.seller)[:100]
        return Response({'results': [services.approval_json(a) for a in rows]})


class DecideView(_FarmerView):
    approve = True

    def post(self, request, id):
        try:
            a = services.decide(self.seller, id, self.approve, host=request.get_host())
        except ManagedDenied as e:
            return _err(e)
        return Response(services.approval_json(a))


class SendView(_FarmerView):
    parser_classes = [MultiPartParser, FormParser, JSONParser]

    def get(self, request):
        rows = ManagedSubmission.objects.filter(seller=self.seller).prefetch_related('photos')[:50]
        return Response({'results': [services.submission_json(s) for s in rows]})

    def post(self, request):
        from config.upload_validation import validate_image_upload

        if services.active_store(self.seller) is None:
            return _err(ManagedDenied('Managed by SmartPath is not on for your store (paid and not paused).'))
        images = request.FILES.getlist('photos')
        try:
            images = [validate_image_upload(i, max_mb=8, field_label='Photo') for i in images]
        except Exception as e:  # serializers.ValidationError
            return Response({'detail': str(getattr(e, 'detail', e))}, status=status.HTTP_400_BAD_REQUEST)
        try:
            sub = services.submit(self.seller, request.data.get('note'), images)
        except ManagedDenied as e:
            return _err(e)
        return Response(services.submission_json(sub), status=status.HTTP_201_CREATED)


# ---------------------------------------------------------------------------
# SmartPath managers
# ---------------------------------------------------------------------------

class _StaffView(APIView):
    permission_classes = [permissions.IsAuthenticated]

    def initial(self, request, *args, **kwargs):
        super().initial(request, *args, **kwargs)
        if not services.enabled():
            self.permission_denied(request, message='Managed by SmartPath is switched off in BagsakAni.')
        if not services.can_manage(request.user):
            self.permission_denied(request, message='Only SmartPath managers can open this.')


def store_row(store):
    s = store.seller
    return {'seller_id': s.pk, 'shop_name': s.shop_name, 'phone': s.phone, 'plan': store.plan,
            'plan_name': store.get_plan_display(), 'consent_on': store.consent_on,
            'active': services.active_store(s) is not None,
            'manager': services.staff_name(store.manager) if store.manager else '',
            'new_photos': ManagedSubmission.objects.filter(seller=s, status=ManagedSubmission.Status.NEW).count(),
            'waiting_for_farmer': ManagedApproval.objects.filter(
                seller=s, status=ManagedApproval.Status.PENDING).count()}


class StaffStoresView(_StaffView):
    def get(self, request):
        stores = ManagedStore.objects.select_related('seller', 'manager').order_by('seller__shop_name')
        return Response({'results': [store_row(s) for s in stores]})


class StaffStoreView(_StaffView):
    def get(self, request, seller_id):
        from sellers.models import SellerProfile

        seller = get_object_or_404(SellerProfile, pk=seller_id)
        try:
            store = services.check_access(request.user, seller)
        except ManagedDenied as e:
            return _err(e)
        services.log_access(request.user, seller, 'Opened the store page')
        subs = ManagedSubmission.objects.filter(seller=seller).prefetch_related('photos')[:30]
        return Response({
            **store_row(store),
            'submissions': [services.submission_json(x, staff=True) for x in subs],
            'approvals': [services.approval_json(a) for a in ManagedApproval.objects.filter(seller=seller)[:30]],
            'actions': [services.action_json(a) for a in ManagedAction.objects.filter(seller=seller)[:30]],
        })


class StaffActView(_StaffView):
    def post(self, request, seller_id):
        from sellers.models import SellerProfile

        seller = get_object_or_404(SellerProfile, pk=seller_id)
        d = request.data
        try:
            result = services.act_for(request.user, seller, d.get('method'), d.get('path'), d.get('data') or {},
                                      expected_updated_at=d.get('expected_updated_at'),
                                      photo_ids=d.get('photo_ids') or [], host=request.get_host())
        except ManagedDenied as e:
            return _err(e)
        return Response(result.json(), status=200 if result.status < 400 else result.status)


class StaffSubmissionDoneView(_StaffView):
    def post(self, request, id):
        sub = get_object_or_404(ManagedSubmission, pk=id)
        try:
            services.check_access(request.user, sub.seller)
        except ManagedDenied as e:
            return _err(e)
        sub.status = ManagedSubmission.Status.DONE
        sub.handled_by = request.user
        sub.handled_at = timezone.now()
        sub.save(update_fields=['status', 'handled_by', 'handled_at'])
        return Response(services.submission_json(sub, staff=True))
