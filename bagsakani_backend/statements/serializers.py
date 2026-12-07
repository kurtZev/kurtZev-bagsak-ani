"""Read-only views of statements. Every figure comes from the stored statement; nothing is computed here."""
from rest_framework import serializers

from .models import (
    FinancialAdjustment,
    FinancialAuditLog,
    SellerStatement,
    SellerStatementItem,
    StatementGenerationRun,
)

STATUS_HINTS = {
    SellerStatement.Status.PENDING: 'This week is still running. Figures can change until the week ends.',
    SellerStatement.Status.FINALIZED: 'Final. Later changes appear as adjustments in your next statement.',
    SellerStatement.Status.PAID: 'Settled.',
}


class StatementItemSerializer(serializers.ModelSerializer):
    item_type_label = serializers.CharField(source='get_item_type_display', read_only=True)

    class Meta:
        model = SellerStatementItem
        fields = ['id', 'item_type', 'item_type_label', 'order_number', 'description', 'variant_label',
                  'quantity', 'unit', 'unit_price', 'payment_method', 'transaction_method', 'order_status',
                  'transaction_at', 'is_late', 'gross_amount', 'fee_amount', 'net_amount']


class StatementSummarySerializer(serializers.ModelSerializer):
    status_label = serializers.CharField(source='get_status_display', read_only=True)
    status_hint = serializers.SerializerMethodField()

    class Meta:
        model = SellerStatement
        fields = ['id', 'statement_number', 'seller_id', 'seller_account_id', 'seller_name', 'period_start',
                  'period_end', 'generated_at', 'status', 'status_label', 'status_hint',
                  'completed_sales_count', 'transaction_count', 'gross_sales', 'commission_rate_percent',
                  'platform_fees', 'refunds_adjustments', 'other_deductions', 'net_earnings', 'paid_at',
                  'payout_reference']

    def get_status_hint(self, obj):
        return STATUS_HINTS.get(obj.status, '')


class StatementDetailSerializer(StatementSummarySerializer):
    items = StatementItemSerializer(many=True, read_only=True)

    class Meta(StatementSummarySerializer.Meta):
        fields = StatementSummarySerializer.Meta.fields + [
            'seller_owner_name', 'period_start_at', 'period_end_at', 'finalized_at', 'deductions_breakdown',
            'payout_note', 'items',
        ]


class PreviewLineSerializer(serializers.Serializer):
    item_type = serializers.CharField()
    order_number = serializers.CharField()
    description = serializers.CharField()
    variant_label = serializers.CharField()
    quantity = serializers.DecimalField(max_digits=10, decimal_places=2, allow_null=True)
    unit = serializers.CharField()
    unit_price = serializers.DecimalField(max_digits=10, decimal_places=2, allow_null=True)
    payment_method = serializers.CharField()
    order_status = serializers.CharField()
    transaction_at = serializers.DateTimeField()
    is_late = serializers.BooleanField()
    gross_amount = serializers.DecimalField(max_digits=14, decimal_places=2)
    fee_amount = serializers.DecimalField(max_digits=14, decimal_places=2)
    net_amount = serializers.DecimalField(max_digits=14, decimal_places=2)


class CurrentWeekSerializer(serializers.Serializer):
    status = serializers.CharField()
    status_label = serializers.SerializerMethodField()
    status_hint = serializers.SerializerMethodField()
    period_start = serializers.DateField()
    period_end = serializers.DateField()
    commission_rate_percent = serializers.DecimalField(max_digits=5, decimal_places=2)
    completed_sales_count = serializers.IntegerField()
    transaction_count = serializers.IntegerField()
    gross_sales = serializers.DecimalField(max_digits=14, decimal_places=2)
    platform_fees = serializers.DecimalField(max_digits=14, decimal_places=2)
    refunds_adjustments = serializers.DecimalField(max_digits=14, decimal_places=2)
    other_deductions = serializers.DecimalField(max_digits=14, decimal_places=2)
    net_earnings = serializers.DecimalField(max_digits=14, decimal_places=2)
    deductions_breakdown = serializers.ListField()
    items = PreviewLineSerializer(source='lines', many=True)

    def get_status_label(self, obj):
        return SellerStatement.Status(obj['status']).label

    def get_status_hint(self, obj):
        return STATUS_HINTS[SellerStatement.Status.PENDING]


class SellerSummarySerializer(serializers.Serializer):
    """A seller's totals to date (finalized statements plus the running week)."""
    commission_rate_percent = serializers.DecimalField(max_digits=5, decimal_places=2)
    gross_sales = serializers.DecimalField(max_digits=14, decimal_places=2)
    platform_fees = serializers.DecimalField(max_digits=14, decimal_places=2)
    refunds_adjustments = serializers.DecimalField(max_digits=14, decimal_places=2)
    other_deductions = serializers.DecimalField(max_digits=14, decimal_places=2)
    net_earnings = serializers.DecimalField(max_digits=14, decimal_places=2)
    completed_sales_count = serializers.IntegerField()


class AdjustmentSerializer(serializers.ModelSerializer):
    kind_label = serializers.CharField(source='get_kind_display', read_only=True)
    applied_statement_number = serializers.CharField(source='applied_statement.statement_number', default=None)
    source_statement_number = serializers.CharField(source='source_statement.statement_number', default=None)

    class Meta:
        model = FinancialAdjustment
        fields = ['id', 'seller_id', 'kind', 'kind_label', 'order_number', 'gross_amount', 'fee_amount',
                  'reason', 'effective_at', 'created_at', 'applied_statement_number', 'source_statement_number']


class AdjustmentInputSerializer(serializers.Serializer):
    seller_id = serializers.IntegerField()
    kind = serializers.ChoiceField(choices=[FinancialAdjustment.Kind.REFUND, FinancialAdjustment.Kind.DISPUTE,
                                            FinancialAdjustment.Kind.CORRECTION])
    amount = serializers.DecimalField(max_digits=14, decimal_places=2)
    reason = serializers.CharField(max_length=2000)
    order_item_id = serializers.IntegerField(required=False, allow_null=True)


class AuditLogSerializer(serializers.ModelSerializer):
    action_label = serializers.CharField(source='get_action_display', read_only=True)

    class Meta:
        model = FinancialAuditLog
        fields = ['id', 'action', 'action_label', 'actor_email', 'seller_id', 'statement_id', 'adjustment_id',
                  'details', 'created_at']


class GenerationRunSerializer(serializers.ModelSerializer):
    class Meta:
        model = StatementGenerationRun
        fields = ['id', 'period_start', 'trigger', 'status', 'seller_id', 'created_count', 'skipped_count',
                  'failed_count', 'error', 'started_at', 'finished_at']
