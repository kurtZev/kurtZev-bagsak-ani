import json
from decimal import Decimal
from django.db.models import Max
from rest_framework import serializers
from catalog.models import Commodity
from catalog.serializers import CommoditySummarySerializer
from sellers.serializers import SellerPublicSerializer
from sellers.models import SellerProfile
from .models import (
    Category,
    Product,
    ProductBulkPrice,
    ProductImage,
    ProductInteraction,
    ProductVariant,
    ScheduledSale,
)
from config.district4_boundaries import (
    normalize_municipality_name,
    validate_municipality_coordinates,
    is_within_4th_district,
    ILOILO_4TH_DISTRICT_NAMES,
)
from config.upload_validation import validate_image_upload
from .freshness_levels import percentage_payload


def validate_image_file(image_file, max_size_mb=5):
    return validate_image_upload(image_file, max_mb=max_size_mb, field_label='Image')


class CategorySerializer(serializers.ModelSerializer):
    class Meta:
        model = Category
        fields = [
            'id',
            'name',
            'description',
            'image',
            'is_active',
            'created_at',
            'updated_at',
        ]
        read_only_fields = ['id', 'created_at', 'updated_at']

    def validate_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Category name cannot be blank.")
        name = value.strip()
        existing = Category.objects.filter(name__iexact=name)
        if self.instance:
            existing = existing.exclude(pk=self.instance.pk)
        if existing.exists():
            raise serializers.ValidationError("A category with this name already exists.")
        return name

    def validate_image(self, value):
        return validate_image_file(value)


class CategorySummarySerializer(serializers.ModelSerializer):
    class Meta:
        model = Category
        fields = ['id', 'name', 'image']


def _low_stock_units(context):
    """MarketSettings.low_stock_units, read once per response."""
    if context is not None and '_low_stock_units' in context:
        return context['_low_stock_units']
    from market.models import MarketSettings

    value = MarketSettings.get().low_stock_units
    if context is not None:
        try:
            context['_low_stock_units'] = value
        except TypeError:
            pass
    return value


class ProductVariantSerializer(serializers.ModelSerializer):
    """
    Selectable product option (colour / size). Buyers read these to build the
    options UI; the owning seller writes them through the nested `variants` field.
    """
    label = serializers.CharField(read_only=True)
    effective_price = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)
    stock_status = serializers.SerializerMethodField()

    class Meta:
        model = ProductVariant
        fields = [
            'id',
            'color',
            'size',
            'stock',
            'stock_status',
            'price',
            'effective_price',
            'label',
            'is_active',
        ]
        read_only_fields = ['id', 'label', 'effective_price', 'stock_status']

    def get_stock_status(self, obj):
        from .services.visibility import stock_status

        return stock_status(obj.stock or Decimal('0'), _low_stock_units(self.context))

    def validate(self, attrs):
        if not (attrs.get('color') or '').strip() and not (attrs.get('size') or '').strip():
            raise serializers.ValidationError(
                'A variant needs at least a colour or a size.'
            )
        if attrs.get('stock') is not None and attrs['stock'] < Decimal('0'):
            raise serializers.ValidationError({'stock': 'Variant stock cannot be negative.'})
        if attrs.get('price') is not None and attrs['price'] <= Decimal('0'):
            raise serializers.ValidationError({'price': 'Variant price must be greater than 0.'})
        return attrs


class ProductBulkPriceSerializer(serializers.ModelSerializer):
    """
    One wholesale tier ("10+ kg at ₱90/kg"). Written by the owning seller
    through the nested ``bulk_prices`` field; the server applies it at
    checkout from the ordered quantity.
    """
    class Meta:
        model = ProductBulkPrice
        fields = ['id', 'min_quantity', 'unit_price']
        read_only_fields = ['id']

    def validate_min_quantity(self, value):
        if value is None or value <= Decimal('1'):
            raise serializers.ValidationError('A bulk tier must start above 1 unit.')
        return value

    def validate_unit_price(self, value):
        if value is None or value <= Decimal('0'):
            raise serializers.ValidationError('Bulk price must be greater than 0.')
        return value


class ProductImageSerializer(serializers.ModelSerializer):
    """
    One photo in a product's gallery. Read-only here — writes go through the
    `new_images` / `remove_image_ids` / `image_order` / `primary_image_id`
    fields on `ProductSerializer`, same as how `variants` is written.
    """
    class Meta:
        model = ProductImage
        fields = ['id', 'image', 'is_primary', 'display_order', 'created_at']
        read_only_fields = fields


class ProductListSerializer(serializers.ListSerializer):
    """
    Serializes a list of products after loading the per-shop figures of all
    their sellers in bulk (ratings, follower counts), so a page of cards costs
    a fixed number of queries instead of a few per card.
    """

    def to_representation(self, data):
        from django.db import models as dj_models
        from products.services.listing import preload_seller_stats

        items = list(data.all() if isinstance(data, dj_models.manager.BaseManager) else data)
        preload_seller_stats(self.context, (getattr(p, 'seller', None) for p in items))
        return super().to_representation(items)


class ProductSerializer(serializers.ModelSerializer):
    seller = SellerPublicSerializer(read_only=True)
    category = CategorySummarySerializer(read_only=True)
    variants = ProductVariantSerializer(many=True, required=False)
    images = ProductImageSerializer(many=True, read_only=True)
    # Multi-image gallery writes. `new_images` accepts repeated multipart file
    # parts (DRF's ListField already collects those via `getlist`) or, off the
    # multipart path, a plain JSON array. The other three are id lists/ints
    # that ride the same "JSON string in a multipart field" trick `variants`
    # already uses (see `to_internal_value`).
    new_images = serializers.ListField(
        child=serializers.ImageField(), write_only=True, required=False, allow_empty=True
    )
    remove_image_ids = serializers.ListField(
        child=serializers.IntegerField(), write_only=True, required=False, allow_empty=True
    )
    image_order = serializers.ListField(
        child=serializers.IntegerField(), write_only=True, required=False, allow_empty=True
    )
    primary_image_id = serializers.IntegerField(write_only=True, required=False, allow_null=True)
    category_id = serializers.PrimaryKeyRelatedField(
        queryset=Category.objects.filter(is_active=True),
        source='category',
        write_only=True,
        required=False,
        allow_null=True
    )
    # Standard catalogue entry, by code ("tomato", "bangus"). Optional so old
    # clients keep working; when sent, unit / freshness / animal / meat rules
    # are checked against it.
    commodity = serializers.SlugRelatedField(
        slug_field='code', queryset=Commodity.objects.filter(is_active=True),
        required=False, allow_null=True,
    )
    commodity_info = CommoditySummarySerializer(source='commodity', read_only=True)
    # Freshness facts buyers see.
    is_expired = serializers.SerializerMethodField()
    photo_is_old = serializers.SerializerMethodField()
    seller_freshness = serializers.SerializerMethodField()
    # "Market PHP 100/kg - you save PHP 34" from the DA price for the listing's
    # area (owner 2026-12-09). None when there is no recent price or no saving.
    market_compare = serializers.SerializerMethodField()
    # Proof for meat from an NMIS-accredited slaughterhouse. Write-only: it is
    # for staff, not buyers.
    accreditation_proof = serializers.FileField(write_only=True, required=False, allow_null=True)
    seller_id = serializers.PrimaryKeyRelatedField(
        queryset=SellerProfile.objects.filter(status=SellerProfile.Status.APPROVED),
        source='seller',
        write_only=True,
        required=False,
        help_text="Allowed for admin to assign product to specific seller."
    )
    # A product photo is optional in every direction:
    #  * omit the field -> current image untouched (plain edits keep the photo)
    #  * send a file    -> that exact file becomes the product image
    #  * send null      -> the image is cleared
    # The app's grey "no photo" tile is a UI fallback and is never uploaded.
    image = serializers.ImageField(required=False, allow_null=True)

    distance_km = serializers.SerializerMethodField()
    distance_tier = serializers.SerializerMethodField()
    relevance_label = serializers.SerializerMethodField()

    # Bagsak Presyo computed read-only fields
    is_bagsak_currently_active = serializers.SerializerMethodField()
    effective_price = serializers.SerializerMethodField()
    bagsak_savings_amount = serializers.SerializerMethodField()

    # AI freshness verification -- always computed/stored by Django, never
    # accepted from the client. `freshness_status` and `ai_verified` report
    # the *effective* state, so an expired verification never reads as FRESH.
    freshness_status = serializers.SerializerMethodField()
    ai_verified = serializers.SerializerMethodField()
    ai_verification_active = serializers.SerializerMethodField()
    # The freshness percentage buyers see ("75% Fresh"). Present only while
    # the latest confident scan is current (see
    # Product.has_current_freshness_scan); a product never scanned reports
    # freshness_scanned=false and nulls -- never 0%.
    freshness_scanned = serializers.SerializerMethodField()
    freshness_percentage = serializers.SerializerMethodField()
    freshness_label = serializers.SerializerMethodField()
    freshness_level = serializers.SerializerMethodField()
    freshness_scanned_at = serializers.SerializerMethodField()
    freshness_scan_expires_at = serializers.SerializerMethodField()
    # Signed result of a scan made on Add Product (POST
    # /api/products/freshness-scan/). Only a token issued to this seller for
    # the exact cover photo being uploaded is applied; anything else is ignored.
    freshness_scan_token = serializers.CharField(
        write_only=True, required=False, allow_blank=True, max_length=2000
    )

    # Wholesale tiers (all plans). Replaced only when the client sends them.
    bulk_prices = ProductBulkPriceSerializer(many=True, required=False)

    # Placement and trust signals, computed from the live subscription and
    # the seller's verification — never accepted from the client.
    is_featured = serializers.SerializerMethodField()
    is_promoted = serializers.SerializerMethodField()
    is_priority_listing = serializers.SerializerMethodField()
    seller_is_verified = serializers.SerializerMethodField()
    # The farm's delivery days line ('' when not set), for the product page.
    seller_delivery_schedule = serializers.SerializerMethodField()
    # Owner-only: this listing is hidden from buyers because the seller has
    # more active listings than their current plan allows.
    is_over_plan_limit = serializers.SerializerMethodField()
    scheduled_sale = serializers.SerializerMethodField()
    pricing_rule = serializers.SerializerMethodField()
    # Buyers see only this; the farmer and staff see the full price history.
    price_updated_today = serializers.SerializerMethodField()
    # Owner 2026-12-10: every post says how many are left ("10 kg available");
    # 0 = Sold out (hidden from buyer lists, shown on a direct open).
    available_quantity = serializers.SerializerMethodField()
    stock_status = serializers.SerializerMethodField()

    def get_available_quantity(self, obj):
        from .services.visibility import available_quantity

        return str(available_quantity(obj).quantize(Decimal('0.01')))

    def get_stock_status(self, obj):
        from .services.visibility import available_quantity, stock_status

        return stock_status(available_quantity(obj), _low_stock_units(self.context))

    def get_price_updated_today(self, obj):
        from django.utils import timezone as tz

        changed = getattr(obj, 'price_changed_at', None)
        return bool(changed and tz.localtime(changed).date() == tz.localdate())

    class Meta:
        model = Product
        list_serializer_class = ProductListSerializer
        fields = [
            'id',
            'seller',
            'seller_id',
            'category',
            'category_id',
            'name',
            'description',
            'price',
            'quantity',
            'unit',
            'image',
            'images',
            'new_images',
            'remove_image_ids',
            'image_order',
            'primary_image_id',
            'freshness_scan_token',
            'variants',
            'harvest_date',
            'condition_note',
            'commodity',
            'commodity_info',
            'fresh_since',
            'photo_source',
            'photo_taken_at',
            'expires_at',
            'is_expired',
            'photo_is_old',
            'live_weight_kg',
            'age_months',
            'vaccination_note',
            'has_shipping_permit',
            'accreditation_proof',
            'accreditation_status',
            'accreditation_note',
            'seller_freshness',
            'market_compare',
            'available_for_delivery',
            'is_available',
            'latitude',
            'longitude',
            'barangay',
            'city',
            'municipality',
            'district',
            'province',
            'location_name',
            'view_count',
            'order_count',
            'distance_km',
            'distance_tier',
            'relevance_label',
            'price_updated_today',
            'available_quantity',
            'stock_status',
            # Bagsak Presyo fields
            'is_bagsak_presyo',
            'bagsak_is_active',
            'is_bagsak_currently_active',
            'original_price',
            'bagsak_price',
            'effective_price',
            'bagsak_discount_percentage',
            'bagsak_savings_amount',
            'bagsak_reason',
            'bagsak_quantity',
            'bagsak_started_at',
            'bagsak_expires_at',
            # AI freshness verification (read-only)
            'freshness_status',
            'ai_verified',
            'ai_verification_active',
            'freshness_score',
            'ai_confidence',
            'ai_verified_at',
            'ai_verification_expires_at',
            'freshness_scanned',
            'freshness_percentage',
            'freshness_label',
            'freshness_level',
            'freshness_scanned_at',
            'freshness_scan_expires_at',
            # Subscription-era marketplace fields
            'bulk_prices',
            'is_new_harvest',
            'is_preorder',
            'expected_harvest_date',
            'preorder_quantity',
            'is_featured',
            'is_promoted',
            'is_priority_listing',
            'seller_is_verified',
            'seller_delivery_schedule',
            'is_over_plan_limit',
            'scheduled_sale',
            'pricing_rule',
            'created_at',
            'updated_at',
        ]
        read_only_fields = [
            'expires_at',
            'accreditation_status',
            'accreditation_note',
            'is_featured',
            'is_promoted',
            'is_priority_listing',
            'seller_is_verified',
            'seller_delivery_schedule',
            'is_over_plan_limit',
            'scheduled_sale',
            'pricing_rule',
            'freshness_status',
            'ai_verified',
            'ai_verification_active',
            'freshness_score',
            'ai_confidence',
            'ai_verified_at',
            'ai_verification_expires_at',
            'freshness_scanned',
            'freshness_percentage',
            'freshness_label',
            'freshness_level',
            'freshness_scanned_at',
            'freshness_scan_expires_at',
            'id',
            'seller',
            'category',
            'district',
            'view_count',
            'order_count',
            'distance_km',
            'distance_tier',
            'relevance_label',
            'is_bagsak_currently_active',
            'effective_price',
            'bagsak_savings_amount',
            'created_at',
            'updated_at',
        ]

    # Fields that are logically lists but, over multipart (which cannot carry
    # nested JSON), arrive as one JSON-encoded string field.
    _JSON_LIST_FIELDS = ('variants', 'remove_image_ids', 'image_order', 'bulk_prices')

    def to_internal_value(self, data):
        if not any(isinstance(data.get(f), str) for f in self._JSON_LIST_FIELDS):
            return super().to_internal_value(data)

        # Flatten the QueryDict into a plain dict so the nested serializer
        # parses normally. `new_images` must always stay a list — even with
        # exactly one file — since it's a ListField; collapsing it to a bare
        # file would fail validation, and collapsing several down to the last
        # one would silently drop every image but one.
        getlist = getattr(data, 'getlist', None)
        if getlist:
            flat = {}
            for key in data:
                values = getlist(key)
                if key == 'new_images':
                    flat[key] = values
                else:
                    flat[key] = values if len(values) > 1 else (values[0] if values else None)
        else:
            flat = {key: data.get(key) for key in data}

        for field_name in self._JSON_LIST_FIELDS:
            raw = flat.get(field_name)
            if not isinstance(raw, str):
                continue
            stripped = raw.strip()
            if not stripped:
                flat.pop(field_name, None)
                continue
            try:
                parsed = json.loads(stripped)
            except ValueError:
                raise serializers.ValidationError({field_name: f'{field_name} must be valid JSON.'})
            if not isinstance(parsed, list):
                raise serializers.ValidationError({field_name: f'{field_name} must be a list.'})
            flat[field_name] = parsed

        return super().to_internal_value(flat)

    def get_distance_km(self, obj):
        return getattr(obj, 'annotated_distance_km', None)

    def get_distance_tier(self, obj):
        return getattr(obj, 'annotated_distance_tier', '')

    def get_relevance_label(self, obj):
        return getattr(obj, 'annotated_relevance_label', '')

    def get_is_bagsak_currently_active(self, obj):
        return obj.is_bagsak_currently_active

    def _quote(self, obj):
        from products.services.pricing import quote

        cache = self.context.setdefault('_price_quote_cache', {})
        if obj.pk not in cache:
            cache[obj.pk] = quote(obj)
        return cache[obj.pk]

    def get_effective_price(self, obj):
        # Price for one unit right now: Bagsak Presyo or a running scheduled
        # sale when lower than the standard price. Bulk tiers depend on the
        # quantity and are applied in the cart and at checkout.
        return str(self._quote(obj).unit_price)

    def get_pricing_rule(self, obj):
        return self._quote(obj).rule

    def get_scheduled_sale(self, obj):
        """The running sale, else the next upcoming one, while the seller holds Pro."""
        from django.utils import timezone as tz
        from products.models import ScheduledSale
        from products.services.pricing import seller_has_paid_feature
        from subscriptions import plans

        if obj.pk is None or not seller_has_paid_feature(obj.seller, plans.SCHEDULED_SALE):
            return None
        now = tz.now()
        prefetched = getattr(obj, 'prefetched_sales', None)
        if prefetched is not None:
            # Already SCHEDULED and ordered by starts_at (services.listing).
            sale = next((s for s in prefetched if s.status == ScheduledSale.Status.SCHEDULED and s.ends_at > now), None)
        else:
            sale = obj.scheduled_sales.filter(
                status=ScheduledSale.Status.SCHEDULED, ends_at__gt=now,
            ).order_by('starts_at').first()
        if sale is None:
            return None
        return {
            'id': sale.id,
            'sale_price': str(sale.sale_price),
            'starts_at': sale.starts_at,
            'ends_at': sale.ends_at,
            'phase': sale.phase,
        }

    def _placement(self, obj):
        from products.services.promotions import placement_state

        cache = self.context.setdefault('_placement_cache', {})
        if obj.pk not in cache:
            cache[obj.pk] = placement_state(obj)
        return cache[obj.pk]

    def get_is_featured(self, obj):
        return self._placement(obj)[0]

    def get_is_promoted(self, obj):
        return self._placement(obj)[1]

    def get_is_priority_listing(self, obj):
        return self._placement(obj)[2]

    def get_seller_is_verified(self, obj):
        # Verification is the admin-approved seller application (ID / permit
        # review) — independent of any subscription plan.
        seller = obj.seller
        return bool(seller and seller.status == SellerProfile.Status.APPROVED and seller.user.is_active)

    def get_seller_delivery_schedule(self, obj):
        from sellers.schedule import delivery_schedule_text

        return delivery_schedule_text(obj.seller) if obj.seller else ''

    def get_is_over_plan_limit(self, obj):
        request = self.context.get('request')
        user = getattr(request, 'user', None)
        if not obj.is_available or user is None or not user.is_authenticated or obj.seller.user_id != user.id:
            return False
        from products.services.visibility import over_limit_ids

        cache = self.context.setdefault('_over_limit_cache', {})
        if obj.seller_id not in cache:
            cache[obj.seller_id] = over_limit_ids(obj.seller)
        return obj.pk in cache[obj.seller_id]

    def get_bagsak_savings_amount(self, obj):
        if obj.is_bagsak_currently_active and obj.bagsak_price is not None:
            ref = obj.original_price if obj.original_price is not None else obj.price
            return str(max(Decimal('0'), ref - obj.bagsak_price))
        return None

    def get_is_expired(self, obj):
        return obj.is_expired

    def get_photo_is_old(self, obj):
        return obj.photo_is_old

    def get_market_compare(self, obj):
        commodity = getattr(obj, 'commodity', None)
        if commodity is None or obj.price is None:
            return None
        from prices.areas import for_product
        from prices.models import PriceType
        from prices.services import _area_key, _mid, cached_local_price, per_reference_unit

        area = for_product(obj)
        key = (commodity.pk, _area_key(area))
        cache = self.context.setdefault('_market_price_cache', {})
        if key not in cache:
            retail = cached_local_price(commodity, PriceType.RETAIL, area) if area else None
            cache[key] = retail if retail and not retail['stale'] else None
        retail = cache[key]
        if retail is None:
            return None
        market = _mid(retail)
        mine = per_reference_unit(commodity, obj.price, obj.unit, retail['unit'])
        if market is None or mine is None or mine >= market:
            return None
        save = (market - mine).quantize(Decimal('0.01'))
        unit = retail['unit']
        return {
            'market_price': str(market.quantize(Decimal('0.01'))), 'unit': unit, 'you_save': str(save),
            'save_percent': int((save / market * 100).quantize(Decimal('1'))),
            'label': f'Market ₱{market:.2f}/{unit}. You save ₱{save}/{unit}.',
            'source': retail['label'],
        }

    def get_seller_freshness(self, obj):
        from products.services.freshness_checks import seller_freshness_summary

        cache = self.context.setdefault('_seller_freshness_cache', {})
        if obj.seller_id not in cache:
            cache.update(seller_freshness_summary([obj.seller_id]))
        return cache.get(obj.seller_id)

    # The AI scan is advisory. Its "not fresh" verdict is for the seller and
    # staff only (it flags the listing for a staff check); buyers see
    # "pending" and no percentage, and judge freshness by the facts
    # (fresh_since, photo date, seller_freshness) instead.
    _AI_DOUBT = ('NOT_FRESH',)

    def _viewer_sees_ai_doubt(self, obj):
        request = self.context.get('request')
        user = getattr(request, 'user', None)
        if user is None or not user.is_authenticated:
            return False
        return bool(getattr(user, 'is_admin_user', False) or obj.seller.user_id == user.id)

    def get_freshness_status(self, obj):
        status = obj.effective_freshness_status
        if status in self._AI_DOUBT and not self._viewer_sees_ai_doubt(obj):
            return Product.FreshnessStatus.PENDING
        return status

    def get_ai_verified(self, obj):
        return obj.is_ai_verification_active

    def get_ai_verification_active(self, obj):
        return obj.is_ai_verification_active

    def _current_freshness(self, obj):
        # One check per product per response; it may look up the cover photo.
        cache = self.context.setdefault('_freshness_scan_cache', {})
        if obj.pk not in cache:
            from django.conf import settings as dj

            # AI check off (owner 2026-12-09): no percentage is shown at all.
            current = getattr(dj, 'AI_FRESHNESS_ENABLED', False) and obj.has_current_freshness_scan
            if current and obj.ai_flagged and not self._viewer_sees_ai_doubt(obj):
                current = False
            cache[obj.pk] = percentage_payload(obj.freshness_score if current else None) | {
                'scanned': current,
            }
        return cache[obj.pk]

    def get_freshness_scanned(self, obj):
        return self._current_freshness(obj)['scanned']

    def get_freshness_percentage(self, obj):
        return self._current_freshness(obj)['freshness_percentage']

    def get_freshness_label(self, obj):
        return self._current_freshness(obj)['freshness_label']

    def get_freshness_level(self, obj):
        return self._current_freshness(obj)['freshness_level']

    def get_freshness_scanned_at(self, obj):
        if not self._current_freshness(obj)['scanned']:
            return None
        return serializers.DateTimeField().to_representation(obj.freshness_scanned_at)

    def get_freshness_scan_expires_at(self, obj):
        if not self._current_freshness(obj)['scanned']:
            return None
        return serializers.DateTimeField().to_representation(obj.freshness_scan_expires_at)

    def validate_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Product name is required.")
        if len(value.strip()) < 2:
            raise serializers.ValidationError("Product name must be at least 2 characters long.")
        return value.strip()

    def validate_price(self, value):
        if value is None or value <= Decimal('0'):
            raise serializers.ValidationError("Price must be greater than 0.")
        return value

    def validate_quantity(self, value):
        if value is None or value < Decimal('0'):
            raise serializers.ValidationError("Quantity cannot be negative.")
        return value

    def validate_unit(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Unit of measure is required (e.g., kg, piece, sack).")
        return value.strip()

    def validate_image(self, value):
        return validate_image_file(value)

    def validate_new_images(self, value):
        # The cleaned copies (EXIF/GPS removed) are the ones saved.
        return [validate_image_file(image_file) for image_file in value]

    def validate(self, attrs):
        attrs = super().validate(attrs)

        municipality = attrs.get('municipality') or getattr(self.instance, 'municipality', None) or attrs.get('city')
        lat = attrs.get('latitude', getattr(self.instance, 'latitude', None))
        lon = attrs.get('longitude', getattr(self.instance, 'longitude', None))

        if municipality:
            norm_mun = normalize_municipality_name(municipality)
            if norm_mun not in ILOILO_4TH_DISTRICT_NAMES:
                raise serializers.ValidationError({
                    "municipality": f"'{municipality}' is outside the 4th District of Iloilo service area. Supported areas: {', '.join(ILOILO_4TH_DISTRICT_NAMES)}."
                })
            attrs['municipality'] = norm_mun
            attrs['city'] = norm_mun
            attrs['province'] = 'Iloilo'
            attrs['district'] = '4th District'

            # Geographic boundary coordinate validation (Scenario 14 requirement)
            if lat is not None and lon is not None:
                if not validate_municipality_coordinates(norm_mun, float(lat), float(lon)):
                    raise serializers.ValidationError({
                        "coordinates": f"Supplied coordinates ({lat}, {lon}) do not fall within the official boundary of {norm_mun}, 4th District of Iloilo."
                    })
        elif lat is not None and lon is not None:
            within, resolved_mun = is_within_4th_district(float(lat), float(lon))
            if not within:
                raise serializers.ValidationError({
                    "location": f"Product location ({lat}, {lon}) is outside the 4th District of Iloilo service area."
                })
            attrs['municipality'] = resolved_mun
            attrs['city'] = resolved_mun
            attrs['province'] = 'Iloilo'
            attrs['district'] = '4th District'
        # No town and no coordinates: leave the location unset rather than
        # placing the product in a municipality the seller never chose. An
        # update keeps whatever location the product already has.

        # Bagsak Presyo validation (only when it's being enabled)
        is_bagsak = attrs.get('is_bagsak_presyo', getattr(self.instance, 'is_bagsak_presyo', False))
        if is_bagsak:
            ref_price = attrs.get('original_price') or attrs.get('price') or getattr(self.instance, 'price', None)
            bagsak_price = attrs.get('bagsak_price', getattr(self.instance, 'bagsak_price', None))
            bagsak_qty = attrs.get('bagsak_quantity', getattr(self.instance, 'bagsak_quantity', None))
            bagsak_expires = attrs.get('bagsak_expires_at', getattr(self.instance, 'bagsak_expires_at', None))

            if bagsak_price is not None:
                if bagsak_price <= Decimal('0'):
                    raise serializers.ValidationError({
                        'bagsak_price': 'Bagsak Presyo price must be greater than zero.'
                    })
                if ref_price and bagsak_price >= ref_price:
                    raise serializers.ValidationError({
                        'bagsak_price': 'Bagsak Presyo price must be lower than the original price.'
                    })
                # Auto-calculate discount percentage
                if ref_price and ref_price > 0:
                    discount_pct = ((ref_price - bagsak_price) / ref_price) * Decimal('100')
                    attrs['bagsak_discount_percentage'] = round(discount_pct, 2)

            if bagsak_qty is not None and bagsak_qty < Decimal('0'):
                raise serializers.ValidationError({
                    'bagsak_quantity': 'Bagsak Presyo quantity cannot be negative.'
                })

            if bagsak_expires is not None:
                from django.utils import timezone as tz
                if bagsak_expires <= tz.now():
                    raise serializers.ValidationError({
                        'bagsak_expires_at': 'Offer expiration must be a future date and time.'
                    })

        # Active listings are a plan limit (Trial/Free 10, Pro 50, Premium 100),
        # enforced against the server-side subscription, never the app's.
        # Creating an active product and re-listing an archived one both add
        # an active listing; archived products never count.
        request_user = getattr(self.context.get('request'), 'user', None)

        # Ownership comes from the signed-in account, never the request body:
        # only an administrator may assign a product to a shop via seller_id.
        # The app sends its own seller_id, so a non-admin's value is dropped
        # (create() then uses their own profile; an edit keeps the owner).
        if 'seller' in attrs and not getattr(request_user, 'is_admin_user', False):
            attrs.pop('seller')

        if (
            request_user is not None
            and getattr(request_user, 'is_authenticated', False)
            and not getattr(request_user, 'is_admin_user', False)
        ):
            from subscriptions.entitlements import check_product_limit

            becomes_available = attrs.get('is_available', True if self.instance is None else self.instance.is_available)
            from producers.gate import check_provisional_listing_limit
            if self.instance is None:
                seller_profile = getattr(request_user, 'seller_profile', None)
                if seller_profile is not None and becomes_available:
                    check_product_limit(request_user, seller_profile)
                    check_provisional_listing_limit(seller_profile)
            elif becomes_available and not self.instance.is_available:
                check_product_limit(request_user, self.instance.seller, exclude_pk=self.instance.pk)
                check_provisional_listing_limit(self.instance.seller, exclude_pk=self.instance.pk)

        # Pre-order for an upcoming harvest.
        is_preorder = attrs.get('is_preorder', getattr(self.instance, 'is_preorder', False))
        if is_preorder:
            harvest = attrs.get('expected_harvest_date', getattr(self.instance, 'expected_harvest_date', None))
            preorder_qty = attrs.get('preorder_quantity', getattr(self.instance, 'preorder_quantity', None))
            from django.utils import timezone as tz
            if harvest is None:
                raise serializers.ValidationError({'expected_harvest_date': 'Set the expected harvest date for a pre-order.'})
            date_being_set = 'expected_harvest_date' in attrs or attrs.get('is_preorder')
            if date_being_set and harvest < tz.localdate():
                raise serializers.ValidationError({'expected_harvest_date': 'The expected harvest date cannot be in the past.'})
            if preorder_qty is None or preorder_qty <= Decimal('0'):
                raise serializers.ValidationError({'preorder_quantity': 'Set how much can be pre-ordered.'})

        # Wholesale tiers must get cheaper as the quantity grows, and stay
        # below the standard price.
        tiers = attrs.get('bulk_prices')
        if tiers is not None:
            standard = attrs.get('price', getattr(self.instance, 'price', None))
            ordered = sorted(tiers, key=lambda t: t['min_quantity'])
            if len(ordered) > 5:
                raise serializers.ValidationError({'bulk_prices': 'A product can have at most 5 bulk price tiers.'})
            seen = set()
            previous = standard
            for tier in ordered:
                if tier['min_quantity'] in seen:
                    raise serializers.ValidationError({'bulk_prices': 'Each bulk tier needs a different minimum quantity.'})
                seen.add(tier['min_quantity'])
                if previous is not None and tier['unit_price'] >= previous:
                    raise serializers.ValidationError({
                        'bulk_prices': 'Each bulk tier must be cheaper than the standard price and the tier before it.',
                    })
                previous = tier['unit_price']
            attrs['bulk_prices'] = ordered

        new_images = attrs.get('new_images') or []
        if new_images:
            seller_user = self.instance.seller.user if self.instance is not None else (
                getattr(self.context.get('request'), 'user', None)
            )
            existing_count = self.instance.images.count() if self.instance is not None else 0

            valid_removed_count = 0
            remove_ids = attrs.get('remove_image_ids') or []
            if self.instance is not None and remove_ids:
                valid_removed_count = self.instance.images.filter(id__in=remove_ids).count()

            if seller_user is not None and getattr(seller_user, 'is_authenticated', False):
                from subscriptions.services import get_or_create_subscription
                sub = get_or_create_subscription(seller_user)
                projected = existing_count - valid_removed_count + len(new_images)
                if projected > sub.max_images_per_product:
                    raise serializers.ValidationError({
                        'new_images': (
                            f"Your {sub.config['name']} plan allows up to {sub.max_images_per_product} "
                            "photos per product. Remove a photo or upgrade your subscription to add more."
                        )
                    })

        self._validate_freshness_facts(attrs)
        return attrs

    def _validate_freshness_facts(self, attrs):
        """
        Rules that follow from the catalogue entry. Only applied when the
        listing has a commodity, so legacy listings and old clients keep working.
        """
        from datetime import timedelta
        from django.utils import timezone as tz

        instance = self.instance
        now = tz.now()
        skew = timedelta(minutes=10)

        def current(name, default=None):
            if name in attrs:
                return attrs[name]
            return getattr(instance, name, default) if instance is not None else default

        for name in ('fresh_since', 'photo_taken_at'):
            value = attrs.get(name)
            if value is not None and value > now + skew:
                raise serializers.ValidationError({name: 'This cannot be in the future.'})

        if attrs.get('photo_source') == Product.PhotoSource.CAMERA and not attrs.get('photo_taken_at'):
            attrs['photo_taken_at'] = now

        commodity = current('commodity')
        if commodity is None:
            self._price_check = None
            return

        unit = attrs.get('unit')
        if instance is None and (unit is None or (unit == 'kg' and 'kg' not in commodity.units())):
            # Old clients always send kg; a commodity sold by the head/tray
            # gets its own default unit instead.
            attrs['unit'] = commodity.default_unit
        elif unit is not None and unit not in commodity.units():
            raise serializers.ValidationError({
                'unit': f"{commodity.name_en} is sold by: {', '.join(commodity.units())}.",
            })
        elif unit is None and instance is not None and 'commodity' in attrs and instance.unit not in commodity.units():
            raise serializers.ValidationError({
                'unit': f"{commodity.name_en} is sold by: {', '.join(commodity.units())}.",
            })

        fact = commodity.freshness_fact
        if not current('is_preorder', False):
            fresh_since = current('fresh_since')
            if fact == Commodity.FreshnessFact.CATCH_TIME and fresh_since is None:
                raise serializers.ValidationError({'fresh_since': 'Say when it was caught.'})
            if fact in (Commodity.FreshnessFact.HARVEST_DATE, Commodity.FreshnessFact.PRODUCED_DATE) \
                    and fresh_since is None and current('harvest_date') is None:
                word = 'harvested' if fact == Commodity.FreshnessFact.HARVEST_DATE else 'made'
                raise serializers.ValidationError({'fresh_since': f'Say when it was {word}.'})

        if commodity.sale_rule == Commodity.SaleRule.LIVE_ONLY:
            missing = {}
            if current('live_weight_kg') is None:
                missing['live_weight_kg'] = 'Give the live weight in kg.'
            if current('age_months') is None:
                missing['age_months'] = 'Give the age in months.'
            if not (current('vaccination_note') or '').strip():
                missing['vaccination_note'] = 'Say which vaccines it had, or "none".'
            if missing:
                raise serializers.ValidationError(missing)

        if commodity.sale_rule == Commodity.SaleRule.ACCREDITED_ONLY:
            if 'accreditation_proof' in attrs:
                has_proof = bool(attrs['accreditation_proof'])
            else:
                has_proof = bool(instance is not None and instance.accreditation_proof)
            if not has_proof:
                raise serializers.ValidationError({
                    'accreditation_proof': 'Meat can only be sold from an NMIS-accredited slaughterhouse. '
                                           'Upload the slaughterhouse receipt or certificate.',
                })

        self._check_price(attrs, commodity)

    def _check_price(self, attrs, commodity):
        """Hard stop above a price ceiling/freeze; a warning above the DA price."""
        self._price_check = None
        instance = self.instance
        if instance is not None and not ({'price', 'commodity', 'unit', 'variants', 'bulk_prices', 'bagsak_price'}
                                         & set(attrs)):
            return
        price = attrs.get('price', getattr(instance, 'price', None))
        unit = attrs.get('unit', getattr(instance, 'unit', None))
        if price is None or unit is None:
            return
        from types import SimpleNamespace

        from prices.areas import for_product
        from prices.services import check_category_median_price, check_listing_price

        # The listing's own town decides which SRP/freeze and which market price apply.
        place = SimpleNamespace(**{
            name: attrs.get(name, getattr(instance, name, None) if instance is not None
                            else Product._meta.get_field(name).get_default()) or ''
            for name in ('municipality', 'city', 'province')
        })
        area = for_product(place)
        result = check_listing_price(commodity, price, unit, area=area) if commodity is not None else {
            'ceiling_exceeded': False, 'ceiling_message': '', 'warning': None, 'da_high': None,
            'da_unit': None, 'da_date': None, 'reference': None, 'suggested_farm_price': None,
        }
        if result.get('ceiling_exceeded'):
            raise serializers.ValidationError({'price': result['ceiling_message']})
        # Category + Town/Province median fallback for custom/unlisted products or missing DA/PSA data.
        if commodity is None or not result.get('da_high'):
            category = attrs.get('category', getattr(instance, 'category', None))
            med = check_category_median_price(
                category, price, unit,
                municipality=place.municipality,
                province=place.province,
                exclude_id=getattr(instance, 'pk', None),
            )
            if med is not None:
                result['median_check'] = med
                if med.get('outlier') and not result.get('warning'):
                    result['warning'] = med['warning']
        # The same SRP / price-freeze stop (and DA warning) for every other price
        # a buyer can pay: an option's own price, Bagsak Presyo, bulk tiers.
        others = [('variants', v.get('price'), f"{v.get('size') or ''} {v.get('color') or ''}".strip())
                  for v in (attrs.get('variants') or []) if v.get('price') is not None]
        others += [('bulk_prices', t.get('unit_price'), f"{t.get('min_quantity')}+")
                   for t in (attrs.get('bulk_prices') or []) if t.get('unit_price') is not None]
        if attrs.get('bagsak_price') is not None:
            others.append(('bagsak_price', attrs['bagsak_price'], 'Bagsak Presyo'))
        result['other_warnings'] = []
        for field, other_price, label in others:
            other = check_listing_price(commodity, other_price, unit, area=area)
            if other.get('ceiling_exceeded'):
                raise serializers.ValidationError({field: f"{label}: {other['ceiling_message']}"})
            if other.get('warning'):
                result['other_warnings'].append({'field': field, 'label': label, 'warning': other['warning']})
        self._price_check = result

    @staticmethod
    def _apply_accreditation(validated_data):
        if validated_data.get('accreditation_proof'):
            # A new proof always goes back to staff.
            validated_data['accreditation_status'] = Product.Accreditation.PENDING
            validated_data['accreditation_reviewed_at'] = None
            validated_data['accreditation_reviewed_by'] = None
            validated_data['accreditation_note'] = ''
        else:
            validated_data.pop('accreditation_proof', None)

    def to_representation(self, instance):
        data = super().to_representation(instance)
        if getattr(instance, 'ai_flagged', False) and not self._viewer_sees_ai_doubt(instance):
            for key in ('freshness_score', 'ai_confidence'):
                if key in data:
                    data[key] = None
        # Only on the response to the seller's own create/update.
        price_check = getattr(self, '_price_check', None)
        if price_check is not None:
            data['price_check'] = price_check
        return data

    def create(self, validated_data):
        request = self.context.get('request')
        user = request.user if request else None
        variants_data = validated_data.pop('variants', None)
        bulk_prices_data = validated_data.pop('bulk_prices', None)
        new_images = validated_data.pop('new_images', None) or []
        # Edit-only fields; harmless to receive on create, never acted on here.
        validated_data.pop('remove_image_ids', None)
        validated_data.pop('image_order', None)
        validated_data.pop('primary_image_id', None)
        scan_token = validated_data.pop('freshness_scan_token', '')
        self._apply_accreditation(validated_data)
        # Read before anything is saved: storage may move a large temporary upload.
        cover_bytes = None
        cover_fingerprint = None
        cover_file = new_images[0] if new_images else validated_data.get('image')
        if scan_token and cover_file:
            cover_file.seek(0)
            cover_bytes = cover_file.read()
            cover_file.seek(0)
            # The scan token is bound to the photo the app sent, before its
            # metadata was stripped (config.upload_validation).
            cover_fingerprint = getattr(cover_file, 'source_sha256', None)

        # Determine seller
        if 'seller' not in validated_data:
            if user and hasattr(user, 'seller_profile') and user.seller_profile.status == SellerProfile.Status.APPROVED:
                validated_data['seller'] = user.seller_profile
            else:
                raise serializers.ValidationError({"seller": "An approved seller profile is required to create a product."})

        product = super().create(validated_data)

        from farmtools.models import StockChange
        from farmtools.stock import log as stock_log

        for variant in variants_data or []:
            v = ProductVariant.objects.create(product=product, **variant)
            stock_log(product, v, v.stock, StockChange.Reason.FIRST, by=user)
        if not variants_data and not product.is_preorder:
            stock_log(product, None, product.quantity, StockChange.Reason.FIRST, by=user)

        for tier in bulk_prices_data or []:
            ProductBulkPrice.objects.create(product=product, **tier)

        if new_images:
            primary_image = None
            primary_file = None
            for index, image_file in enumerate(new_images):
                product_image = ProductImage.objects.create(
                    product=product,
                    image=image_file,
                    is_primary=(index == 0),
                    display_order=index,
                )
                if index == 0:
                    primary_image, primary_file = product_image, image_file
            if primary_image is not None:
                product.sync_primary_image(primary_image, uploaded_file=primary_file)
        elif product.image:
            # Legacy single-image client: mirror the same photo into the
            # gallery so it isn't invisible to the new multi-image UI.
            ProductImage.objects.create(
                product=product,
                image=product.image.name,
                is_primary=True,
                display_order=0,
            )

        if cover_bytes:
            from products.services.freshness_verification import apply_scan_token
            if apply_scan_token(product, scan_token, cover_bytes, user, fingerprint=cover_fingerprint):
                product.refresh_from_db()

        return product

    def update(self, instance, validated_data):
        # `variants` is only replaced when the client explicitly sends it, so
        # ordinary product edits (name, price, image, …) leave options untouched.
        variants_data = validated_data.pop('variants', None)
        bulk_prices_data = validated_data.pop('bulk_prices', None)
        was_preorder = instance.is_preorder
        # Scan tokens only apply to a product being created; edits re-check the saved photo.
        validated_data.pop('freshness_scan_token', None)
        self._apply_accreditation(validated_data)
        new_images = validated_data.pop('new_images', None) or []
        remove_image_ids = validated_data.pop('remove_image_ids', None) or []
        image_order = validated_data.pop('image_order', None) or []
        primary_image_id = validated_data.pop('primary_image_id', None)

        # What a freshness verification was issued for; see the end of update().
        previous_image_name = instance.image.name if instance.image else ''
        previous_category_id = instance.category_id
        previous_name = instance.name
        cover_photo_changed = 'image' in validated_data
        from .price_history import record as record_prices, snapshot as price_snapshot

        prices_before = price_snapshot(instance)
        quantity_before = instance.quantity or Decimal('0')
        variant_stock_before = {(v.color, v.size): v.stock for v in instance.variants.all()}
        editor = getattr(self.context.get('request'), 'user', None)

        product = super().update(instance, validated_data)

        from farmtools.models import StockChange
        from farmtools.stock import log as stock_log

        has_options = bool(variants_data) if variants_data is not None else product.variants.exists()
        if (not product.is_preorder and not has_options
                and (product.quantity or Decimal('0')) != quantity_before):
            stock_log(product, None, (product.quantity or Decimal('0')) - quantity_before,
                      StockChange.Reason.EDITED, by=editor)

        if variants_data is not None:
            product.variants.all().delete()
            for variant in variants_data:
                v = ProductVariant.objects.create(product=product, **variant)
                before = variant_stock_before.get((v.color, v.size), Decimal('0'))
                stock_log(product, v, (v.stock or Decimal('0')) - before, StockChange.Reason.EDITED, by=editor)

        if bulk_prices_data is not None:
            product.bulk_prices.all().delete()
            for tier in bulk_prices_data:
                ProductBulkPrice.objects.create(product=product, **tier)

        record_prices(product, prices_before, price_snapshot(product),
                      user=getattr(self.context.get('request'), 'user', None))

        if was_preorder and not product.is_preorder:
            # The harvest is in: tell buyers holding pre-orders.
            try:
                from products.services.alerts import notify_preorder_available
                notify_preorder_available(product)
            except Exception:  # pragma: no cover - never block the edit
                import logging
                logging.getLogger(__name__).exception('Pre-order availability alert failed for %s', product.pk)

        # Only ever remove images that actually belong to this product — an id
        # for another seller's product simply matches nothing here.
        removed_primary = False
        if remove_image_ids:
            to_remove = product.images.filter(id__in=remove_image_ids)
            removed_primary = to_remove.filter(is_primary=True).exists()
            to_remove.delete()

        first_new_image = None
        first_new_file = None
        if new_images:
            had_existing = product.images.exists()
            next_order = (product.images.aggregate(Max('display_order'))['display_order__max'] or -1) + 1
            for offset, image_file in enumerate(new_images):
                product_image = ProductImage.objects.create(
                    product=product,
                    image=image_file,
                    is_primary=False,
                    display_order=next_order + offset,
                )
                if offset == 0 and not had_existing:
                    first_new_image, first_new_file = product_image, image_file

        if first_new_image is not None:
            # The product had no photos at all before this edit: the first
            # newly added one automatically becomes the cover photo.
            product.images.exclude(pk=first_new_image.pk).update(is_primary=False)
            ProductImage.objects.filter(pk=first_new_image.pk).update(is_primary=True)
            product.sync_primary_image(first_new_image, uploaded_file=first_new_file)
            cover_photo_changed = True
        elif primary_image_id is not None:
            new_primary = product.images.filter(id=primary_image_id).first()
            if new_primary is not None and not new_primary.is_primary:
                product.images.exclude(pk=new_primary.pk).update(is_primary=False)
                new_primary.is_primary = True
                new_primary.save(update_fields=['is_primary'])
                product.sync_primary_image(new_primary)
                cover_photo_changed = True
        elif removed_primary:
            # The cover photo was just removed; promote the next one in order.
            fallback = product.images.order_by('display_order', 'id').first()
            if fallback is not None:
                product.images.exclude(pk=fallback.pk).update(is_primary=False)
                fallback.is_primary = True
                fallback.save(update_fields=['is_primary'])
                product.sync_primary_image(fallback)

        if image_order:
            scoped_ids = set(product.images.values_list('id', flat=True))
            order_index = 0
            for image_id in image_order:
                if image_id in scoped_ids:
                    ProductImage.objects.filter(pk=image_id).update(display_order=order_index)
                    order_index += 1

        # A freshness verification only holds for the photo and product it was
        # issued for. Reordering or adding non-cover photos leaves it intact.
        current_image_name = product.image.name if product.image else ''
        if (cover_photo_changed
                or removed_primary
                or current_image_name != previous_image_name
                or product.category_id != previous_category_id
                or product.name != previous_name):
            product.invalidate_ai_verification()

        return product


class ProductInteractionSerializer(serializers.ModelSerializer):
    class Meta:
        model = ProductInteraction
        fields = [
            'id',
            'user',
            'product',
            'category',
            'seller',
            'interaction_type',
            'search_query',
            'created_at',
        ]
        read_only_fields = ['id', 'user', 'created_at']


class ScheduledSaleSerializer(serializers.ModelSerializer):
    product_name = serializers.CharField(source='product.name', read_only=True)
    standard_price = serializers.DecimalField(source='product.price', max_digits=10, decimal_places=2, read_only=True)
    phase = serializers.CharField(read_only=True)

    class Meta:
        model = ScheduledSale
        fields = [
            'id', 'product', 'product_name', 'standard_price', 'sale_price',
            'starts_at', 'ends_at', 'status', 'phase', 'created_at',
        ]
        read_only_fields = fields


class ScheduledSaleCreateSerializer(serializers.Serializer):
    """
    Schedules one sale per selected product. Either a fixed ``sale_price`` or a
    ``discount_percent`` (applied to each product's standard price). Windows
    may not overlap an existing scheduled sale of the same product.
    """
    product_ids = serializers.ListField(child=serializers.IntegerField(), allow_empty=False, max_length=50)
    sale_price = serializers.DecimalField(max_digits=10, decimal_places=2, required=False)
    discount_percent = serializers.DecimalField(max_digits=5, decimal_places=2, required=False)
    starts_at = serializers.DateTimeField()
    ends_at = serializers.DateTimeField()

    MAX_DURATION_DAYS = 30

    def validate(self, attrs):
        from datetime import timedelta
        from django.utils import timezone as tz
        from .models import ScheduledSale

        seller = self.context['seller']
        if (attrs.get('sale_price') is None) == (attrs.get('discount_percent') is None):
            raise serializers.ValidationError('Provide either a sale price or a discount percentage.')
        if attrs['starts_at'] <= tz.now():
            raise serializers.ValidationError({'starts_at': 'The sale must start in the future.'})
        if attrs['ends_at'] <= attrs['starts_at']:
            raise serializers.ValidationError({'ends_at': 'The sale must end after it starts.'})
        if attrs['ends_at'] - attrs['starts_at'] > timedelta(days=self.MAX_DURATION_DAYS):
            raise serializers.ValidationError({'ends_at': f'A sale can run for at most {self.MAX_DURATION_DAYS} days.'})
        discount = attrs.get('discount_percent')
        if discount is not None and not (Decimal('0') < discount < Decimal('100')):
            raise serializers.ValidationError({'discount_percent': 'Discount must be between 0 and 100 percent.'})

        ids = list(dict.fromkeys(attrs['product_ids']))
        products = list(Product.objects.filter(id__in=ids, seller=seller))
        if len(products) != len(ids):
            raise serializers.ValidationError({'product_ids': 'You can only schedule sales for your own products.'})

        plans_out = []
        for product in products:
            price = attrs.get('sale_price')
            if price is None:
                price = (product.price * (Decimal('100') - discount) / Decimal('100')).quantize(Decimal('0.01'))
            if price <= Decimal('0') or price >= product.price:
                raise serializers.ValidationError({
                    'sale_price': f"The sale price for '{product.name}' must be above 0 and below ₱{product.price}.",
                })
            from prices.areas import for_product
            from prices.services import check_listing_price

            ceiling = (check_listing_price(product.commodity, price, product.unit, area=for_product(product))
                       if product.commodity_id else {})
            if ceiling.get('ceiling_exceeded'):
                raise serializers.ValidationError({'sale_price': f"'{product.name}': {ceiling['ceiling_message']}"})
            overlaps = ScheduledSale.objects.filter(
                product=product, status=ScheduledSale.Status.SCHEDULED,
                starts_at__lt=attrs['ends_at'], ends_at__gt=attrs['starts_at'],
            ).exists()
            if overlaps:
                raise serializers.ValidationError({
                    'starts_at': f"'{product.name}' already has a sale scheduled in that time.",
                })
            plans_out.append((product, price))
        attrs['planned'] = plans_out
        return attrs

    def create(self, validated_data):
        from .models import ScheduledSale

        from django.utils import timezone as tz

        from .price_history import record

        seller = self.context['seller']
        user = getattr(self.context.get('request'), 'user', None)
        sales = []
        for product, price in validated_data['planned']:
            sales.append(ScheduledSale.objects.create(
                product=product, seller=seller, sale_price=price,
                starts_at=validated_data['starts_at'], ends_at=validated_data['ends_at'],
            ))
            when = f"{tz.localtime(validated_data['starts_at']):%b %d} to {tz.localtime(validated_data['ends_at']):%b %d}"
            record(product, {}, {}, user=user, kind_label=('SALE', when, product.price, price))
        return sales
