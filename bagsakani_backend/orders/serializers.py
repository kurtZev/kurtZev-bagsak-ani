from decimal import Decimal
from django.db import transaction
from django.utils import timezone
from rest_framework import serializers
from accounts.serializers import UserSummarySerializer
from config.geo import (
    InvalidCoordinates,
    clean_coordinate_pair,
    straight_line_distance_km,
)
from products.models import Product
from .models import MeetupLocation, Order, OrderItem


class OrderItemSerializer(serializers.ModelSerializer):
    seller_name = serializers.CharField(source='seller.shop_name', read_only=True)
    seller_id = serializers.IntegerField(source='seller.id', read_only=True)
    seller_phone = serializers.CharField(source='seller.phone', read_only=True, default='')
    seller_address = serializers.CharField(source='seller.address', read_only=True, default='')
    seller_latitude = serializers.DecimalField(
        source='seller.latitude', max_digits=10, decimal_places=6, read_only=True, default=None
    )
    seller_longitude = serializers.DecimalField(
        source='seller.longitude', max_digits=10, decimal_places=6, read_only=True, default=None
    )
    distance_km = serializers.SerializerMethodField()
    total_price = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)
    is_priced_by_weight = serializers.SerializerMethodField()
    scale_photo_url = serializers.SerializerMethodField()

    class Meta:
        model = OrderItem
        fields = [
            'id',
            'product',
            'seller_id',
            'seller_name',
            'seller_phone',
            'seller_address',
            'seller_latitude',
            'seller_longitude',
            'distance_km',
            'product_name',
            'variant',
            'variant_label',
            'quantity',
            'price',
            'standard_price',
            'pricing_rule',
            'is_preorder',
            'expected_harvest_date',
            'unit',
            'image_url',
            'total_price',
            'commission_rate',
            'commission_amount',
            'seller_net',
            'is_suki',
            'is_priced_by_weight',
            'ordered_quantity',
            'actual_weight',
            'scale_photo_url',
            'weighed_at',
            'weight_status',
            'weight_adjustment_amount',
            'weight_over_tolerance',
        ]

    def get_is_priced_by_weight(self, obj):
        from .weighing import is_weight_unit
        return is_weight_unit(obj.unit)

    def get_scale_photo_url(self, obj):
        if not obj.scale_photo:
            return ''
        request = self.context.get('request')
        url = obj.scale_photo.url
        return request.build_absolute_uri(url) if request else url

    def get_distance_km(self, obj):
        """
        Straight-line distance from this seller's farm to the buyer's drop-off
        point. ``None`` whenever either end has no coordinates — which is the
        normal case for meet-up, pickup, and pre-existing orders.
        """
        if obj.seller is None:
            return None
        order = obj.order
        return straight_line_distance_km(
            obj.seller.latitude,
            obj.seller.longitude,
            order.delivery_latitude,
            order.delivery_longitude,
        )


class DeliveryLocationMixin:
    """
    Range-checks the buyer's drop-off coordinates on every write path.

    Coordinates coming from the app are never trusted, and latitude/longitude
    must always arrive together so an order can never hold half a pin.
    """

    def validate(self, attrs):
        attrs = super().validate(attrs)

        if 'delivery_latitude' not in attrs and 'delivery_longitude' not in attrs:
            return attrs

        instance = getattr(self, 'instance', None)
        latitude = attrs.get(
            'delivery_latitude', getattr(instance, 'delivery_latitude', None)
        )
        longitude = attrs.get(
            'delivery_longitude', getattr(instance, 'delivery_longitude', None)
        )

        try:
            latitude, longitude = clean_coordinate_pair(latitude, longitude)
        except InvalidCoordinates as error:
            raise serializers.ValidationError({'delivery_latitude': str(error)})

        attrs['delivery_latitude'] = latitude
        attrs['delivery_longitude'] = longitude
        return attrs


class OrderSerializer(serializers.ModelSerializer):
    items = OrderItemSerializer(many=True, read_only=True)
    user = UserSummarySerializer(read_only=True)
    status_display = serializers.CharField(source='get_status_display', read_only=True)
    payment_method_display = serializers.CharField(source='get_payment_method_display', read_only=True)
    transaction_method_display = serializers.CharField(source='get_transaction_method_display', read_only=True)
    review_status = serializers.SerializerMethodField()
    # `delivery_notes` is the stored column; `delivery_instructions` is the
    # name the delivery-location API speaks. Both read and write the same text.
    delivery_instructions = serializers.CharField(
        source='delivery_notes', required=False, allow_blank=True
    )
    has_delivery_location = serializers.BooleanField(read_only=True)
    estimated_distance_km = serializers.SerializerMethodField()
    money = serializers.SerializerMethodField()

    class Meta:
        model = Order
        fields = [
            'id',
            'order_number',
            'user',
            'status',
            'status_display',
            'payment_method',
            'payment_method_display',
            'transaction_method',
            'transaction_method_display',
            'meetup_details',
            'subtotal',
            'shipping_fee',
            'buyer_platform_fee',
            'member_discount_amount',
            'wowfund_amount',
            'total_amount',
            'recipient_name',
            'recipient_phone',
            'delivery_address',
            'delivery_latitude',
            'delivery_longitude',
            'has_delivery_location',
            'delivery_notes',
            'delivery_instructions',
            'estimated_distance_km',
            'tracking_number',
            'is_preorder',
            'for_someone_else',
            'cancelled_by',
            'money',
            'items',
            'review_status',
            'created_at',
            'updated_at',
        ]

    def get_money(self, obj):
        """Held money for this order (escrow app), or None for a plain cash order."""
        from escrow.services import order_money

        return order_money(obj)

    def get_estimated_distance_km(self, obj):
        """
        Farthest straight-line seller-to-drop-off distance in this order, so a
        multi-seller order reports the whole trip rather than the nearest farm.
        Straight-line only — not a road/driving distance.
        """
        if not obj.has_delivery_location:
            return None

        distances = []
        for item in obj.items.all():
            if item.seller is None:
                continue
            distance = straight_line_distance_km(
                item.seller.latitude,
                item.seller.longitude,
                obj.delivery_latitude,
                obj.delivery_longitude,
            )
            if distance is not None:
                distances.append(distance)

        return max(distances) if distances else None

    def _viewing_seller(self, obj):
        """
        The viewer's shop when they read this order as one of its sellers
        (not the buyer, not staff), else None. One checkout can hold several
        shops' items, and each shop may only see its own lines.
        """
        request = self.context.get('request')
        user = getattr(request, 'user', None)
        if user is None or not user.is_authenticated:
            return None
        if obj.user_id == user.id or getattr(user, 'is_admin_user', False):
            return None
        return getattr(user, 'seller_profile', None)

    def to_representation(self, instance):
        data = super().to_representation(instance)
        seller = self._viewing_seller(instance)
        if seller is not None:
            data['items'] = [item for item in data.get('items', []) if item.get('seller_id') == seller.id]
            # The farmer's own money in this order, in pesos.
            data['seller_summary'] = _seller_money(data['items'])
            # The buyer's name and the checkout recipient/phone are what a
            # seller needs to fulfil; the account email is not theirs to see.
            if isinstance(data.get('user'), dict):
                data['user'].pop('email', None)
        return data

    def get_review_status(self, obj):
        """
        Whether the buyer can still leave a review for this transaction, and
        which sellers are outstanding. Only the buyer sees a reviewable state.
        """
        from reviews.services import order_review_state

        request = self.context.get('request')
        return order_review_state(obj, request.user if request else None)


def _seller_money(items):
    sale = commission = net = Decimal('0.00')
    known = False
    rates = set()
    suki = False
    for item in items:
        sale += Decimal(str(item.get('total_price') or '0'))
        if item.get('commission_amount') is not None:
            known = True
            commission += Decimal(str(item['commission_amount']))
            net += Decimal(str(item['seller_net']))
            if item.get('commission_rate') is not None:
                rates.add(Decimal(str(item['commission_rate'])))
            suki = suki or bool(item.get('is_suki'))
    if not known:
        return None
    return {
        'sale': str(sale.quantize(Decimal('0.01'))),
        'commission': str(commission),
        'you_receive': str(net),
        # One rate per farm per order; null if lines somehow differ.
        'rate': str(next(iter(rates))) if len(rates) == 1 else None,
        'suki': suki,
    }


class OrderItemCreateInputSerializer(serializers.Serializer):
    """
    Only identifiers and quantity are accepted from the client. Names, prices
    and sellers are always resolved from the database at checkout time so a
    tampered request cannot change what an order costs.
    """
    product_id = serializers.IntegerField(required=True)
    variant_id = serializers.IntegerField(required=False, allow_null=True)
    quantity = serializers.DecimalField(max_digits=10, decimal_places=2)
    # The unit price the buyer agreed to (after a PRICE_CHANGED answer); only
    # ever compared against, never charged.
    seen_unit_price = serializers.DecimalField(max_digits=10, decimal_places=2, required=False, allow_null=True)

    def validate_quantity(self, value):
        if value is None or value <= Decimal('0'):
            raise serializers.ValidationError("Quantity must be greater than 0.")
        return value


# Delivery is the only method that incurs a shipping fee; meet-up and store
# pickup are handled directly between buyer and seller.
DELIVERY_SHIPPING_FEE = Decimal('45.00')


def _available_stock(product, variant):
    """The stock pool an order line draws from: variant, pre-order allocation, or on-hand."""
    if variant is not None:
        return variant.stock
    if product.is_preorder:
        return product.preorder_quantity or Decimal('0')
    return product.quantity


def _delivery_capacity_reached(seller):
    """A Pro seller's optional daily delivery cap, applied while their plan is active."""
    from django.utils import timezone
    from products.services.pricing import seller_has_paid_feature
    from subscriptions import plans

    cap = seller.delivery_max_orders_per_day
    if not cap or not seller_has_paid_feature(seller, plans.STORE_CUSTOMIZATION):
        return False
    today = timezone.localdate()
    start = timezone.make_aware(timezone.datetime(today.year, today.month, today.day))
    booked = Order.objects.filter(
        items__seller=seller,
        transaction_method=Order.TransactionMethod.DELIVERY,
        created_at__gte=start,
    ).exclude(status=Order.Status.CANCELLED).distinct().count()
    return booked >= cap


FARM_REASONS = {
    'no_subscription': "does not deliver (no BagsakAni Delivery subscription). Choose pickup.",
    'not_offered': "does not offer delivery. Choose pickup.",
    'full': "has no delivery room left today. Choose pickup or try tomorrow.",
    'too_far': "does not deliver that far. Choose pickup.",
    'too_heavy': "cannot carry that much in one trip. Choose pickup or a smaller order.",
    'no_pin': "needs your delivery pin on the map.",
    'group_off': "group delivery is not offered. Choose pickup or the farmer's delivery.",
    'not_member': "group delivery is for SmartPath Women members (link your account first).",
    'farm_far_from_group': "is too far from your SmartPath Women group's pickup place for group delivery.",
    'too_far_group': "your home is past your group's delivery distance.",
}


class OrderCreateSerializer(DeliveryLocationMixin, serializers.ModelSerializer):
    items = OrderItemCreateInputSerializer(many=True, write_only=True)
    delivery_instructions = serializers.CharField(
        source='delivery_notes', required=False, allow_blank=True
    )
    # Per farm (seller id -> pickup | farmer | group); see market.delivery_plan.
    farm_delivery = serializers.DictField(
        child=serializers.ChoiceField(choices=['pickup', 'farmer', 'group']),
        required=False, write_only=True)
    # The SmartPath Women delivery day (ISO time) when any farm goes by group.
    group_day = serializers.CharField(required=False, allow_blank=True, allow_null=True, write_only=True)
    # "I checked my order: items, amounts, how it comes, and that fresh goods
    # keep only a few days." Required when MarketSettings.require_order_review.
    reviewed = serializers.BooleanField(required=False, default=False, write_only=True)

    class Meta:
        model = Order
        fields = [
            'id',
            'order_number',
            'payment_method',
            'transaction_method',
            'meetup_details',
            'subtotal',
            'shipping_fee',
            'buyer_platform_fee',
            'member_discount_amount',
            'wowfund_amount',
            'total_amount',
            'recipient_name',
            'recipient_phone',
            'delivery_address',
            'delivery_latitude',
            'delivery_longitude',
            'delivery_notes',
            'delivery_instructions',
            'for_someone_else',
            'items',
            'farm_delivery',
            'group_day',
            'reviewed',
            'delivery_choices',
            'group_slot',
            'group_slot_label',
            'group_extra_fee',
            'created_at',
        ]
        # Money is computed server-side, never accepted from the client.
        read_only_fields = [
            'id',
            'order_number',
            'subtotal',
            'shipping_fee',
            'buyer_platform_fee',
            'member_discount_amount',
            'wowfund_amount',
            'total_amount',
            'delivery_choices',
            'group_slot',
            'group_slot_label',
            'group_extra_fee',
            'created_at',
        ]

    def validate_payment_method(self, value):
        if value == Order.PaymentMethod.ONLINE:
            from escrow.services import online_available

            if not online_available():
                raise serializers.ValidationError(
                    'Paying in the app is not available yet. Please choose cash on delivery.'
                )
            return value
        if value and value != Order.PaymentMethod.COD:
            raise serializers.ValidationError(
                'Choose cash on delivery or online payment (QR Ph, GCash, Maya).'
            )
        return value or Order.PaymentMethod.COD

    def _estimated_total(self, resolved, transaction_method):
        from products.services.pricing import quote

        total = sum((quote(line['product'], line['variant'], line['quantity']).line_total for line in resolved),
                    Decimal('0.00'))
        if transaction_method == Order.TransactionMethod.DELIVERY:
            total += DELIVERY_SHIPPING_FEE
        return total

    def _check_trust(self, attrs, resolved):
        """Trust level (market.trust): 402 pay online first / 409 not now. Skipped for orders the system makes."""
        if self.context.get('skip_trust'):
            return
        from market import trust

        user = self.context['request'].user
        method = attrs.get('payment_method') or Order.PaymentMethod.COD
        trust.check_order(
            user,
            self._estimated_total(resolved, attrs['transaction_method']),
            is_cod=method == Order.PaymentMethod.COD,
            for_someone_else=bool(attrs.get('for_someone_else')),
        )

    def validate(self, attrs):
        attrs = super().validate(attrs)

        items = attrs.get('items') or []
        if not items:
            raise serializers.ValidationError({'items': 'Your order must contain at least one item.'})

        transaction_method = attrs.get('transaction_method') or Order.TransactionMethod.MEET_UP
        farm_choice = attrs.get('farm_delivery')
        if farm_choice is not None:
            # Any farm delivered (farmer or group) makes it a delivery order.
            transaction_method = (Order.TransactionMethod.DELIVERY
                                  if any(v != 'pickup' for v in farm_choice.values())
                                  else Order.TransactionMethod.PICKUP)
        attrs['transaction_method'] = transaction_method

        # Resolve every line against the database.
        resolved = []
        for entry in items:
            product = Product.objects.filter(
                id=entry['product_id']
            ).select_related('seller').first()

            if product is None:
                raise serializers.ValidationError(
                    {'items': f"Product #{entry['product_id']} no longer exists."}
                )
            from products.services.visibility import is_publicly_listed
            if not product.is_available or not is_publicly_listed(product):
                raise serializers.ValidationError(
                    {'items': f"'{product.name}' is no longer available."}
                )
            if product.seller is None:
                raise serializers.ValidationError(
                    {'items': f"'{product.name}' has no seller and cannot be ordered."}
                )

            variant = None
            active_variants = product.variants.filter(is_active=True)
            if entry.get('variant_id'):
                variant = active_variants.filter(id=entry['variant_id']).first()
                if variant is None:
                    raise serializers.ValidationError(
                        {'items': f"The selected option for '{product.name}' is no longer available."}
                    )
            elif active_variants.exists():
                raise serializers.ValidationError(
                    {'items': f"Please choose an option for '{product.name}'."}
                )

            quantity = entry['quantity']
            available = _available_stock(product, variant)
            if quantity > available:
                raise serializers.ValidationError({
                    'items': (
                        f"Only {int(available)} left of '{product.name}"
                        f"{f' ({variant.label})' if variant else ''}'."
                    )
                })

            resolved.append({
                'product': product,
                'variant': variant,
                'quantity': quantity,
                'seen_unit_price': entry.get('seen_unit_price'),
            })

        # A pre-order waits for a harvest, so it cannot share an order with
        # produce that ships now.
        preorder_flags = {line['product'].is_preorder for line in resolved}
        if len(preorder_flags) > 1:
            raise serializers.ValidationError({
                'items': 'Pre-order items must be checked out separately from items available now.',
            })
        attrs['is_preorder'] = preorder_flags == {True}

        # Delivery is only permitted when every seller in the order supports it
        # (old apps; with farm_delivery each farm is checked in create()).
        if transaction_method == Order.TransactionMethod.DELIVERY:
            for line in (resolved if farm_choice is None else []):
                seller = line['product'].seller
                if not seller.delivery_enabled:
                    raise serializers.ValidationError({
                        'transaction_method': (
                            f"{seller.shop_name} does not offer delivery. "
                            f"Please choose meet up or store pickup."
                        )
                    })
                if _delivery_capacity_reached(seller):
                    raise serializers.ValidationError({
                        'transaction_method': (
                            f"{seller.shop_name} has reached today's delivery capacity. "
                            f"Please choose meet up or store pickup."
                        )
                    })

            if not (attrs.get('delivery_address') or '').strip():
                raise serializers.ValidationError(
                    {'delivery_address': 'A delivery address is required for delivery orders.'}
                )
            if not (attrs.get('recipient_name') or '').strip():
                raise serializers.ValidationError(
                    {'recipient_name': 'A recipient name is required for delivery orders.'}
                )
            # An exact drop-off pin is what makes the delivery findable; a text
            # address alone is not enough.
            if attrs.get('delivery_latitude') is None or attrs.get('delivery_longitude') is None:
                raise serializers.ValidationError({
                    'delivery_latitude': (
                        'Please select your delivery location before placing your order.'
                    )
                })

        # For someone else: the delivery PIN goes to that person, so their
        # name and phone are needed whatever the hand-over.
        if attrs.get('for_someone_else'):
            if not (attrs.get('recipient_name') or '').strip():
                raise serializers.ValidationError(
                    {'recipient_name': 'Enter the name of the person who will receive it.'})
            if len(''.join(ch for ch in (attrs.get('recipient_phone') or '') if ch.isdigit())) < 10:
                raise serializers.ValidationError(
                    {'recipient_phone': 'Enter the mobile number of the person who will receive it.'})

        if farm_choice and any(v == 'group' for v in farm_choice.values()) \
                and (attrs.get('payment_method') or Order.PaymentMethod.COD) == Order.PaymentMethod.COD:
            # The SmartPath Women rider never carries a BagsakAni farmer's cash.
            raise serializers.ValidationError({'payment_method': (
                'Group delivery is paid in the app (QR Ph, GCash or Maya), so the rider carries no cash for the farm.')})
        if (attrs.get('payment_method') or Order.PaymentMethod.COD) == Order.PaymentMethod.COD:
            # A farm that owes BagsakAni too much from cash sales takes no cash (market.farmer_cod).
            from market.farmer_cod import check_cash_order

            sellers = {line['product'].seller_id: line['product'].seller for line in resolved}
            message = check_cash_order(sellers.values())
            if message:
                raise serializers.ValidationError({'payment_method': message})
        from market.models import MarketSettings

        if MarketSettings.get().require_order_review and not attrs.get('reviewed'):
            raise serializers.ValidationError({'reviewed': (
                'Please check your order first: the items, the amounts, how it reaches you, and how long '
                'fresh goods keep. Then tick "I checked my order".')})
        self._check_trust(attrs, resolved)
        attrs['resolved_items'] = resolved
        return attrs

    def _plan_farms(self, user, locked_lines, farm_choice, group_day, validated_data):
        """Check every farm's choice against market.delivery_plan; the fees are ours, never the app's."""
        from market import delivery_plan

        lat, lng = validated_data.get('delivery_latitude'), validated_data.get('delivery_longitude')
        lines = [(p, q, pr.line_total) for p, _v, q, pr in locked_lines]
        wants_group = any(v == 'group' for v in farm_choice.values())
        pl = delivery_plan.plan(user, lines, lat, lng, with_group=wants_group)
        shipping, choices, group_rows = Decimal('0.00'), [], []
        for row in pl['farms']:
            choice = farm_choice.get(str(row['seller_id']), 'pickup')
            opt = row['options'][choice]
            if not opt.get('available'):
                reason = opt.get('reason') or ''
                text = FARM_REASONS.get(reason) or (pl['group'] or {}).get('reason') or 'cannot deliver this.'
                raise serializers.ValidationError({'farm_delivery': f"{row['shop_name']}: {text}"})
            fee = Decimal(str(opt.get('fee') or '0')).quantize(Decimal('0.01'))
            shipping += fee
            entry = {'seller_id': row['seller_id'], 'method': choice, 'fee': str(fee),
                     'km': row['km'], 'kg': row['kg']}
            if choice == 'farmer':
                entry['breakdown'] = {k: str(v) for k, v in (opt.get('breakdown') or {}).items()}
                entry['vehicle'] = opt.get('vehicle')
            if choice == 'group':
                group_rows.append(row)
                entry['farm_to_group_km'] = opt.get('farm_to_group_km')
            choices.append(entry)
        group, extra = pl['group'], Decimal('0.00')
        if group_rows:
            if not group or not group.get('available'):
                raise serializers.ValidationError({'farm_delivery': 'Group delivery is not possible for this cart right now.'})
            goods = sum((r['goods'] for r in group_rows), Decimal('0'))
            if goods < Decimal(str(group.get('min_order') or 0)):
                raise serializers.ValidationError({'farm_delivery': (
                    f"Group delivery is for orders of P{Decimal(str(group['min_order'])):,.0f} or more "
                    f"(this part is P{goods:,.2f}).")})
            kg = sum(r['kg'] for r in group_rows)
            if group.get('max_kg') and kg > float(group['max_kg']):
                raise serializers.ValidationError({'farm_delivery': (
                    f"About {kg:.0f} kg is more than your group's rider carries ({float(group['max_kg']):.0f} kg). "
                    'Send part by pickup or the farmer.')})
            from django.utils.dateparse import parse_datetime

            want = parse_datetime(group_day) if group_day else None
            day = next((d for d in group.get('days') or []
                        if want is not None and parse_datetime(d['from']) == want), None)
            if day is None or not day.get('open'):
                raise serializers.ValidationError({'group_day': 'Choose one of your group\'s open delivery days.'})
            if group.get('extra_fee'):
                extra = Decimal(str(group['extra_fee'])).quantize(Decimal('0.01'))
                shipping += extra
            # PHP 30 per drop, free from PHP 2,000 of goods (BagsakAni's, toward the group fare).
            drop = delivery_plan.drop_fee(goods)
            shipping += drop
            group['drop_fee_charged'] = str(drop)
            group['chosen_day'] = day
            hub = (group.get('hub') or {}).get('name') or 'your group\'s pickup place'
            for c in choices:
                if c['method'] == 'group':
                    c['bring_to'] = hub
                    c['bring_by'] = day['from']
            first = next(c for c in choices if c['method'] == 'group')
            first['drop_fee'] = str(drop)
        return shipping, choices, group_rows, group, extra

    def _send_group_leg(self, order, group_rows, group, group_day):
        """The group part goes to SmartPath Women now; a refusal undoes the whole order."""
        from market import women_link

        sellers = {r['seller_id'] for r in group_rows}
        items = list(order.items.filter(seller_id__in=sellers).select_related('seller'))
        kg = sum(r['kg'] for r in group_rows)
        try:
            w = women_link.place_group_order(order, items, group['chosen_day']['from'], kg)
        except women_link.WomenUnavailable:
            raise serializers.ValidationError({'farm_delivery': (
                'SmartPath Women is not answering right now. Choose pickup or the farmer\'s delivery, or try again.')})
        except women_link.WomenRefused as exc:
            raise serializers.ValidationError({'farm_delivery': exc.message})
        order.group_slot = group['chosen_day']['from']
        order.group_slot_label = str(group['chosen_day'].get('label') or '')[:80]
        order.women_status = str(w.get('status') or 'waiting_goods')[:20]
        order.save(update_fields=['group_slot', 'group_slot_label', 'women_status'])

    @transaction.atomic
    def create(self, validated_data):
        from products.services.pricing import quote

        validated_data.pop('items', None)
        resolved = validated_data.pop('resolved_items')
        is_preorder = validated_data.pop('is_preorder', False)
        user = self.context['request'].user

        transaction_method = validated_data.get('transaction_method')

        # Re-read products/variants under a row lock so two buyers racing for
        # the last unit cannot both succeed.
        subtotal = Decimal('0.00')
        locked_lines = []

        for line in resolved:
            product = Product.objects.select_for_update(of=('self',)).select_related('seller__user').get(id=line['product'].id)
            variant = None
            if line['variant'] is not None:
                variant = product.variants.select_for_update().filter(id=line['variant'].id).first()
                if variant is None:
                    raise serializers.ValidationError(
                        {'items': f"The selected option for '{product.name}' is no longer available."}
                    )

            quantity = line['quantity']
            available = _available_stock(product, variant)
            if quantity > available:
                raise serializers.ValidationError({
                    'items': (
                        f"'{product.name}' sold out while you were checking out. "
                        f"Only {int(available)} left."
                    )
                })

            # The price is always recomputed here from the database: standard,
            # Bagsak Presyo, scheduled sale or bulk tier — never the client's.
            price = quote(product, variant, quantity)
            subtotal += price.line_total
            locked_lines.append((product, variant, quantity, price))

        # The buyer pays no more than the price they saw (orders.price_guard).
        from .price_guard import check as check_prices

        savings = check_prices(user, [(p, v, pr, line.get('seen_unit_price'), None)
                                      for line, (p, v, _q, pr) in zip(resolved, locked_lines)])

        # Farmers not yet on RSBSA / FishR (provisional) have an order-size cap.
        from producers.gate import check_provisional_order_value
        check_provisional_order_value((p, pr.line_total) for p, _v, _q, pr in locked_lines)

        from market import women_link
        from market.models import MarketSettings
        from market.women_membership import check_delivery_access, compute_member_pricing

        cfg = MarketSettings.get()
        farm_choice = validated_data.pop('farm_delivery', None)
        group_day = (validated_data.pop('group_day', '') or '').strip()
        reviewed = bool(validated_data.pop('reviewed', False))
        sellers_in_order = list({p.seller for p, _v, _q, _pr in locked_lines if p.seller_id})
        # Membership as SmartPath Women says now (cached 10 minutes), never by email.
        women_link.status(user)
        member_discount, wowfund_amount, is_women = compute_member_pricing(user, subtotal, cfg)

        choices, group_rows, group = [], [], None
        group_extra = Decimal('0.00')
        if farm_choice is not None:
            shipping_fee, choices, group_rows, group, group_extra = self._plan_farms(
                user, locked_lines, farm_choice, group_day, validated_data)
        elif transaction_method == Order.TransactionMethod.DELIVERY:
            allowed, route_kind, reason = check_delivery_access(user, sellers_in_order, cfg)
            if not allowed:
                raise serializers.ValidationError({'transaction_method': reason})
            shipping_fee = DELIVERY_SHIPPING_FEE
        else:
            shipping_fee = Decimal('0.00')

        buyer_platform_fee = (cfg.buyer_platform_fee or Decimal('0.00')).quantize(Decimal('0.01'))
        total_amount = max(
            Decimal('0.00'),
            (subtotal - member_discount + shipping_fee + buyer_platform_fee).quantize(Decimal('0.01')),
        )

        order = Order.objects.create(
            user=user,
            subtotal=subtotal.quantize(Decimal('0.01')),
            shipping_fee=shipping_fee,
            buyer_platform_fee=buyer_platform_fee,
            member_discount_amount=member_discount,
            wowfund_amount=wowfund_amount,
            total_amount=total_amount,
            status=(
                Order.Status.TO_PAY if validated_data.get('payment_method') == Order.PaymentMethod.ONLINE
                else Order.Status.PREORDER if is_preorder else Order.Status.TO_SHIP
            ),
            is_preorder=is_preorder,
            delivery_choices=choices,
            group_extra_fee=group_extra,
            reviewed_at=timezone.now() if reviewed else None,
            **validated_data
        )
        order.price_savings = savings
        if order.payment_method == Order.PaymentMethod.ONLINE:
            from escrow.services import ensure_order_escrow
            ensure_order_escrow(order)

        low_stock = []
        for product, variant, quantity, price in locked_lines:
            OrderItem.objects.create(
                order=order,
                product=product,
                seller=product.seller,
                variant=variant,
                product_name=product.name,
                variant_label=variant.label if variant else '',
                quantity=quantity,
                price=price.unit_price,
                standard_price=price.standard_price,
                pricing_rule=price.rule,
                is_preorder=product.is_preorder,
                expected_harvest_date=product.expected_harvest_date if product.is_preorder else None,
                unit=product.unit,
                image_url=product.image.url if product.image else '',
            )

            # Deduct the reserved stock from the pool the buyer actually drew from.
            if variant is not None:
                variant.stock = variant.stock - quantity
                variant.save(update_fields=['stock', 'updated_at'])
            if product.is_preorder and variant is None:
                product.preorder_quantity = max(Decimal('0.00'), (product.preorder_quantity or Decimal('0')) - quantity)
                product.save(update_fields=['preorder_quantity', 'updated_at'])
            else:
                product.quantity = max(Decimal('0.00'), product.quantity - quantity)
                product.save(update_fields=['quantity', 'updated_at'])
                low_stock.append(product)

        def remind_low_stock():
            from products.services.alerts import notify_low_stock
            for product in low_stock:
                try:
                    notify_low_stock(product)
                except Exception:  # pragma: no cover - never affects the order
                    pass

        transaction.on_commit(remind_low_stock)
        if group_rows:
            self._send_group_leg(order, group_rows, group, group_day)
        from market.commission import apply_to_order
        apply_to_order(order)

        def flag_far_first_order():
            from market.abuse import check_far_first_order
            try:
                check_far_first_order(order)
            except Exception:  # pragma: no cover - a staff signal never affects the order
                pass

        transaction.on_commit(flag_far_first_order)
        return order


class OrderStatusUpdateSerializer(serializers.ModelSerializer):
    class Meta:
        model = Order
        fields = ['status', 'tracking_number']

    def validate_status(self, value):
        # A buyer's cancellation is final: the seller cannot revive the order.
        if self.instance is not None and self.instance.status == Order.Status.CANCELLED:
            raise serializers.ValidationError('This order was cancelled by the buyer.')
        # Only the seller's harvest turns a pre-order into a shippable order;
        # a normal order can never be moved back into the pre-order state.
        if value == Order.Status.PREORDER and self.instance is not None and not self.instance.is_preorder:
            raise serializers.ValidationError('Only pre-orders can be in the pre-order state.')
        # Money is confirmed by PayMongo only, never by a status change.
        if value == Order.Status.TO_PAY:
            raise serializers.ValidationError('Only the payment can change this.')
        if self.instance is not None and self.instance.status == Order.Status.TO_PAY:
            raise serializers.ValidationError('Wait until the buyer has paid online.')
        # Held money is released when the buyer confirms (or 24 h after it arrives).
        if (value == Order.Status.COMPLETED and self.instance is not None
                and self.instance.payment_method == Order.PaymentMethod.ONLINE):
            raise serializers.ValidationError(
                'The buyer confirms they received it; if they do not, it completes by itself after the '
                'complaint time.')
        return value


class OrderMeetupSerializer(serializers.ModelSerializer):
    """The agreed meeting place of a meet-up order — plain text, never blank."""

    class Meta:
        model = Order
        fields = ['meetup_details']

    def validate_meetup_details(self, value):
        value = (value or '').strip()
        if not value:
            raise serializers.ValidationError('Please enter a meeting place.')
        return value


class OrderDeliveryLocationSerializer(DeliveryLocationMixin, serializers.ModelSerializer):
    """
    The buyer's drop-off point for a single order — used by
    ``GET|PATCH /api/orders/{id}/delivery-location/``.

    Read access is limited by the view to the buyer, the sellers fulfilling the
    order, and staff. Buyer coordinates are never part of any public payload.
    """
    delivery_instructions = serializers.CharField(
        source='delivery_notes', required=False, allow_blank=True
    )
    has_delivery_location = serializers.BooleanField(read_only=True)
    estimated_distance_km = serializers.SerializerMethodField()

    class Meta:
        model = Order
        fields = [
            'id',
            'order_number',
            'transaction_method',
            'delivery_address',
            'delivery_latitude',
            'delivery_longitude',
            'delivery_instructions',
            'has_delivery_location',
            'estimated_distance_km',
            'updated_at',
        ]
        read_only_fields = [
            'id',
            'order_number',
            'transaction_method',
            'has_delivery_location',
            'estimated_distance_km',
            'updated_at',
        ]

    def get_estimated_distance_km(self, obj):
        """Farthest straight-line seller-to-drop-off distance; never a route."""
        return OrderSerializer.get_estimated_distance_km(self, obj)

    def validate_delivery_address(self, value):
        value = (value or '').strip()
        if not value:
            raise serializers.ValidationError('A delivery address is required.')
        return value

    def validate(self, attrs):
        attrs = super().validate(attrs)

        instance = self.instance
        latitude = attrs.get('delivery_latitude', instance.delivery_latitude)
        longitude = attrs.get('delivery_longitude', instance.delivery_longitude)
        if latitude is None or longitude is None:
            raise serializers.ValidationError({
                'delivery_latitude': (
                    'Please select your delivery location before saving.'
                )
            })

        address = attrs.get('delivery_address', instance.delivery_address)
        if not (address or '').strip():
            raise serializers.ValidationError({
                'delivery_address': 'A delivery address is required.'
            })

        return attrs


# ==========================================
# MEET-UP LOCATION
# ==========================================

class MeetupCoordinatesInputSerializer(serializers.Serializer):
    """A single GPS fix or confirmed pin sent by the buyer's app."""
    latitude = serializers.DecimalField(max_digits=12, decimal_places=8, coerce_to_string=False)
    longitude = serializers.DecimalField(max_digits=12, decimal_places=8, coerce_to_string=False)
    # Metres. Phones report a few metres to a few kilometres; anything beyond
    # 50 km is not a usable location at all.
    accuracy = serializers.FloatField(required=False, allow_null=True, min_value=0, max_value=50000)

    def validate(self, attrs):
        try:
            latitude, longitude = clean_coordinate_pair(
                attrs.get('latitude'), attrs.get('longitude'), allow_empty=False
            )
        except InvalidCoordinates as error:
            raise serializers.ValidationError({'latitude': str(error)})
        attrs['latitude'] = latitude
        attrs['longitude'] = longitude
        return attrs


class MeetupConfirmInputSerializer(MeetupCoordinatesInputSerializer):
    # Optional: start live sharing in the same tap as confirming the pin.
    share_live_location = serializers.BooleanField(required=False, default=False)


class MeetupSharingInputSerializer(serializers.Serializer):
    enabled = serializers.BooleanField()


def _iso(value):
    return value.isoformat() if value else None


def _coordinate(value):
    return None if value is None else str(value)


def meetup_location_payload(order, location, viewer_role, seller=None, now=None):
    """
    What one viewer may see of an order's meet-up location.

    The live location is included only while the buyer is sharing it and the
    order is still active. A seller never sees anything once the order has
    ended. Built by hand rather than with a ModelSerializer so no new model
    field can ever leak to a seller by default.
    """
    from django.utils import timezone

    now = now or timezone.now()
    order_active = order.status not in (Order.Status.COMPLETED, Order.Status.CANCELLED)
    visible = viewer_role == 'buyer' or order_active

    meetup_point = None
    live_location = None
    sharing = False
    expires_at = None

    if location is not None and visible:
        if location.meetup_location_confirmed and location.meetup_latitude is not None:
            meetup_point = {
                'latitude': _coordinate(location.meetup_latitude),
                'longitude': _coordinate(location.meetup_longitude),
                'accuracy': location.meetup_accuracy,
                'confirmed_at': _iso(location.meetup_confirmed_at),
            }
        sharing = bool(location.location_sharing_enabled and order_active)
        if sharing:
            expires_at = location.sharing_expires_at()
            if location.has_live_location:
                age = (now - location.location_updated_at).total_seconds() \
                    if location.location_updated_at else None
                live_location = {
                    'latitude': _coordinate(location.latitude),
                    'longitude': _coordinate(location.longitude),
                    'accuracy': location.accuracy,
                    'updated_at': _iso(location.location_updated_at),
                    'age_seconds': None if age is None else max(0, int(age)),
                    'is_stale': age is None or age > MeetupLocation.STALE_AFTER_SECONDS,
                }

    payload = {
        'order_id': order.id,
        'order_number': order.order_number,
        'order_status': order.status,
        'order_active': order_active,
        'viewer_role': viewer_role,
        'buyer_ready': bool(meetup_point),
        'meetup_location_confirmed': bool(meetup_point),
        'meetup_point': meetup_point,
        'location_sharing_enabled': sharing,
        'sharing_expires_at': _iso(expires_at),
        'live_location': live_location,
        'distance_from_store_km': None,
    }

    if viewer_role == 'seller' and seller is not None:
        target = live_location or meetup_point
        if target:
            payload['distance_from_store_km'] = straight_line_distance_km(
                seller.latitude,
                seller.longitude,
                Decimal(target['latitude']),
                Decimal(target['longitude']),
            )
    return payload
