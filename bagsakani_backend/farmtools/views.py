"""
Farm tools API (/api/farm/):

  GET  stock/<product_id>/            stock history of one post (?variant_id=)
  POST stock/<product_id>/            {action: add|spoiled|correct, quantity, variant_id?, note}
  GET  walk-in/?month=YYYY-MM         walk-in sales
  POST walk-in/                       {lines: [{product_id, variant_id?, quantity, unit_price?}], buyer_name?, note?}
  GET  walk-in/<id>/                  one sale with its receipt text
  GET  expenses/?month=YYYY-MM        expenses
  POST expenses/                      {category, amount, spent_on, note?, photo?}
  PATCH/DELETE expenses/<id>/
  GET  money-book/?month=YYYY-MM      the month's profit

The farmer uses his own. Staff and SmartPath support may read a farm's with
?seller=<id>, never change it.
"""
from datetime import date

from django.shortcuts import get_object_or_404
from rest_framework import serializers, status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.permissions import SAFE_METHODS, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from config.upload_validation import validate_image_upload

from . import money_book, stock, walk_in
from .models import Expense, WalkInSale

ONLY_FARMER = 'Only the farmer can change this. Staff can look to help.'


def _is_staff(user):
    from accounts.roles import is_support

    return bool(getattr(user, 'is_admin_user', False) or user.is_superuser or is_support(user))


def farm_for(request):
    """(seller, read_only) or raises FarmToolError."""
    from sellers.models import SellerProfile

    wanted = request.query_params.get('seller')
    if wanted:
        if not _is_staff(request.user):
            raise stock.FarmToolError('Not allowed.', status=403)
        if request.method not in SAFE_METHODS:
            raise stock.FarmToolError(ONLY_FARMER, status=403)
        seller = SellerProfile.objects.filter(pk=wanted).first()
        if seller is None:
            raise stock.FarmToolError('Farm not found.', status=404)
        return seller, True
    seller = getattr(request.user, 'seller_profile', None)
    if seller is None:
        raise stock.FarmToolError('Only farmers have these tools.', status=403)
    if request.method not in SAFE_METHODS and not seller.is_approved:
        raise stock.FarmToolError('Your farm is not approved yet.', status=403)
    return seller, False


def _error(exc):
    body = {'detail': exc.message}
    if exc.field:
        body['field'] = exc.field
    return Response(body, status=exc.status)


class _FarmView(APIView):
    permission_classes = [IsAuthenticated]

    def handle_exception(self, exc):
        if isinstance(exc, stock.FarmToolError):
            return _error(exc)
        return super().handle_exception(exc)


class StockView(_FarmView):
    def get(self, request, product_id):
        from products.models import Product

        seller, _ = farm_for(request)
        product = get_object_or_404(Product, pk=product_id, seller=seller)
        variant_id = request.query_params.get('variant_id') or None
        return Response({
            'product_id': product.pk, 'product_name': product.name, 'unit': product.unit,
            'quantity': str(product.quantity),
            'variants': [{'id': v.id, 'label': v.label, 'stock': str(v.stock)}
                         for v in product.variants.filter(is_active=True)],
            'history': stock.history(product, variant_id),
        })

    def post(self, request, product_id):
        seller, _ = farm_for(request)
        d = request.data
        row = stock.adjust(request.user, seller, product_id, d.get('action'), d.get('quantity'),
                           variant_id=d.get('variant_id') or None, note=d.get('note') or '')
        return Response(stock.row_json(row), status=status.HTTP_201_CREATED)


def _month_range(request):
    return money_book.month_bounds(request.query_params.get('month'))


class WalkInListView(_FarmView):
    def get(self, request):
        from statements.sales_record import _aware
        from datetime import timedelta

        seller, _ = farm_for(request)
        start, end = _month_range(request)
        sales = (WalkInSale.objects.filter(seller=seller, sold_at__gte=_aware(start),
                                           sold_at__lt=_aware(end + timedelta(days=1)))
                 .select_related('seller').prefetch_related('lines')[:300])
        return Response({'results': [walk_in.sale_json(s, with_text=False) for s in sales]})

    def post(self, request):
        seller, _ = farm_for(request)
        d = request.data
        sale = walk_in.sell(request.user, seller, d.get('lines'), buyer_name=d.get('buyer_name') or '',
                            note=d.get('note') or '')
        return Response(walk_in.sale_json(sale), status=status.HTTP_201_CREATED)


class WalkInDetailView(_FarmView):
    def get(self, request, pk):
        seller, _ = farm_for(request)
        sale = get_object_or_404(WalkInSale.objects.select_related('seller').prefetch_related('lines'),
                                 pk=pk, seller=seller)
        return Response(walk_in.sale_json(sale))


class ExpenseInput(serializers.ModelSerializer):
    class Meta:
        model = Expense
        fields = ['category', 'amount', 'spent_on', 'note', 'photo']
        extra_kwargs = {'photo': {'required': False, 'allow_null': True}}

    def validate_amount(self, value):
        if value is None or value <= 0:
            raise serializers.ValidationError('Type an amount more than 0.')
        return value

    def validate_spent_on(self, value):
        from django.utils import timezone

        if value > timezone.localdate():
            raise serializers.ValidationError('That day has not come yet.')
        if value < date(2020, 1, 1):
            raise serializers.ValidationError('Choose a day from 2020.')
        return value

    def validate_photo(self, value):
        return validate_image_upload(value, field_label='Receipt photo') if value else value


def expense_json(e, request=None):
    photo = ''
    if e.photo:
        try:
            photo = e.photo.url
        except Exception:  # pragma: no cover - storage not reachable
            photo = ''
    return {'id': e.id, 'category': e.category, 'category_label': e.get_category_display(),
            'amount': str(e.amount), 'spent_on': e.spent_on, 'note': e.note, 'photo_url': photo}


class ExpenseListView(_FarmView):
    parser_classes = [JSONParser, MultiPartParser, FormParser]

    def get(self, request):
        seller, _ = farm_for(request)
        start, end = _month_range(request)
        rows = Expense.objects.filter(seller=seller, spent_on__gte=start, spent_on__lte=end)[:500]
        return Response({'results': [expense_json(e) for e in rows]})

    def post(self, request):
        seller, _ = farm_for(request)
        s = ExpenseInput(data=request.data)
        s.is_valid(raise_exception=True)
        e = s.save(seller=seller, by_user=request.user)
        return Response(expense_json(e), status=status.HTTP_201_CREATED)


class ExpenseDetailView(_FarmView):
    parser_classes = [JSONParser, MultiPartParser, FormParser]

    def _get(self, request, pk):
        seller, _ = farm_for(request)
        return get_object_or_404(Expense, pk=pk, seller=seller)

    def get(self, request, pk):
        return Response(expense_json(self._get(request, pk)))

    def patch(self, request, pk):
        e = self._get(request, pk)
        s = ExpenseInput(e, data=request.data, partial=True)
        s.is_valid(raise_exception=True)
        e = s.save()
        return Response(expense_json(e))

    def delete(self, request, pk):
        self._get(request, pk).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class MoneyBookView(_FarmView):
    def get(self, request):
        seller, read_only = farm_for(request)
        out = money_book.book(seller, request.query_params.get('month'))
        out['read_only'] = read_only
        return Response(out)
