"""
"Was it fresh?" on receipt.

POST /api/products/receipt-checks/   (multipart or JSON)
    order_item_id, is_fresh (true/false), photo (required when false), note
GET  /api/products/receipt-checks/?order_id=<id>
    the buyer's answers for that order + when the window closes
"""
from django.shortcuts import get_object_or_404
from rest_framework import serializers, status
from rest_framework.parsers import FormParser, JSONParser, MultiPartParser
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from config.upload_validation import validate_image_upload
from orders.models import Order, OrderItem

from .models import FreshnessCheck
from .services.freshness_checks import FreshnessCheckError, record_check, window_closes_at


class ReceiptCheckSerializer(serializers.ModelSerializer):
    order_item_id = serializers.IntegerField(source='order_item.id', read_only=True)

    class Meta:
        model = FreshnessCheck
        fields = ['id', 'order_item_id', 'is_fresh', 'photo', 'note', 'refund_status', 'created_at']
        read_only_fields = fields


class ReceiptCheckInput(serializers.Serializer):
    order_item_id = serializers.IntegerField()
    is_fresh = serializers.BooleanField()
    photo = serializers.ImageField(required=False, allow_null=True)
    note = serializers.CharField(required=False, allow_blank=True, max_length=500)

    def validate_photo(self, value):
        return validate_image_upload(value) if value else value


class ReceiptCheckView(APIView):
    permission_classes = [IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser, JSONParser]

    def get(self, request):
        order = get_object_or_404(Order, pk=request.query_params.get('order_id') or 0, user=request.user)
        checks = FreshnessCheck.objects.filter(order_item__order=order).select_related('order_item')
        closes = window_closes_at(order)
        return Response({
            'order_id': order.pk,
            'window_closes_at': closes,
            'checks': ReceiptCheckSerializer(checks, many=True, context={'request': request}).data,
        })

    def post(self, request):
        data = ReceiptCheckInput(data=request.data)
        data.is_valid(raise_exception=True)
        item = OrderItem.objects.select_related('order').filter(pk=data.validated_data['order_item_id']).first()
        if item is None:
            return Response({'detail': 'Order item not found.'}, status=status.HTTP_404_NOT_FOUND)
        try:
            check = record_check(
                request.user, item, data.validated_data['is_fresh'],
                photo=data.validated_data.get('photo'), note=data.validated_data.get('note', ''),
            )
        except FreshnessCheckError as exc:
            return Response({'detail': exc.message}, status=exc.status)
        return Response(ReceiptCheckSerializer(check, context={'request': request}).data, status=status.HTTP_201_CREATED)
