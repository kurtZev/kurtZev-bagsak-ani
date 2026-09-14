import json
from decimal import Decimal
from django.db.models import Max
from rest_framework import serializers
from sellers.serializers import SellerPublicSerializer
from sellers.models import SellerProfile
from .models import Category, Product, ProductImage, ProductInteraction, ProductVariant
from config.district4_boundaries import (
    normalize_municipality_name,
    validate_municipality_coordinates,
    is_within_4th_district,
    ILOILO_4TH_DISTRICT_NAMES,
)
from config.upload_validation import validate_image_upload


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


class ProductVariantSerializer(serializers.ModelSerializer):
    """
    Selectable product option (colour / size). Buyers read these to build the
    options UI; the owning seller writes them through the nested `variants` field.
    """
    label = serializers.CharField(read_only=True)
    effective_price = serializers.DecimalField(max_digits=10, decimal_places=2, read_only=True)

    class Meta:
        model = ProductVariant
        fields = [
            'id',
            'color',
            'size',
            'stock',
            'price',
            'effective_price',
            'label',
            'is_active',
        ]
        read_only_fields = ['id', 'label', 'effective_price']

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
    # Signed result of a FRESH scan made on Add Product (POST
    # /api/products/freshness-scan/). Only a token issued to this seller for
    # the exact cover photo being uploaded is applied; anything else is ignored.
    freshness_scan_token = serializers.CharField(
        write_only=True, required=False, allow_blank=True, max_length=2000
    )

    class Meta:
        model = Product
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
            'created_at',
            'updated_at',
        ]
        read_only_fields = [
            'freshness_status',
            'ai_verified',
            'ai_verification_active',
            'freshness_score',
            'ai_confidence',
            'ai_verified_at',
            'ai_verification_expires_at',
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
    _JSON_LIST_FIELDS = ('variants', 'remove_image_ids', 'image_order')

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

    def get_effective_price(self, obj):
        return str(obj.effective_price)

    def get_bagsak_savings_amount(self, obj):
        if obj.is_bagsak_currently_active and obj.bagsak_price is not None:
            ref = obj.original_price if obj.original_price is not None else obj.price
            return str(max(Decimal('0'), ref - obj.bagsak_price))
        return None

    def get_freshness_status(self, obj):
        return obj.effective_freshness_status

    def get_ai_verified(self, obj):
        return obj.is_ai_verification_active

    def get_ai_verification_active(self, obj):
        return obj.is_ai_verification_active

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
        for image_file in value:
            validate_image_file(image_file)
        return value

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
        else:
            attrs['municipality'] = 'Barotac Nuevo'
            attrs['city'] = 'Barotac Nuevo'
            attrs['province'] = 'Iloilo'
            attrs['district'] = '4th District'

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

        # Product count is a plan limit (Free 10, Pro 50, Premium unlimited),
        # enforced here against the server-side subscription, not the app's.
        request_user = getattr(self.context.get('request'), 'user', None)
        if (
            self.instance is None
            and request_user is not None
            and getattr(request_user, 'is_authenticated', False)
            and not getattr(request_user, 'is_admin_user', False)
        ):
            seller_profile = getattr(request_user, 'seller_profile', None)
            if seller_profile is not None:
                from subscriptions.services import get_or_create_subscription
                sub = get_or_create_subscription(request_user)
                if not sub.can_add_product(Product.objects.filter(seller=seller_profile).count()):
                    raise serializers.ValidationError({
                        'max_products': (
                            f"Your {sub.config['name']} plan allows up to {sub.max_products} "
                            "products. Upgrade your subscription to add more."
                        )
                    })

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

        return attrs

    def create(self, validated_data):
        request = self.context.get('request')
        user = request.user if request else None
        variants_data = validated_data.pop('variants', None)
        new_images = validated_data.pop('new_images', None) or []
        # Edit-only fields; harmless to receive on create, never acted on here.
        validated_data.pop('remove_image_ids', None)
        validated_data.pop('image_order', None)
        validated_data.pop('primary_image_id', None)
        scan_token = validated_data.pop('freshness_scan_token', '')
        # Read before anything is saved: storage may move a large temporary upload.
        cover_bytes = None
        cover_file = new_images[0] if new_images else validated_data.get('image')
        if scan_token and cover_file:
            cover_file.seek(0)
            cover_bytes = cover_file.read()
            cover_file.seek(0)

        # Determine seller
        if 'seller' not in validated_data:
            if user and hasattr(user, 'seller_profile') and user.seller_profile.status == SellerProfile.Status.APPROVED:
                validated_data['seller'] = user.seller_profile
            else:
                raise serializers.ValidationError({"seller": "An approved seller profile is required to create a product."})

        product = super().create(validated_data)

        for variant in variants_data or []:
            ProductVariant.objects.create(product=product, **variant)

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
            if apply_scan_token(product, scan_token, cover_bytes, user):
                product.refresh_from_db()

        return product

    def update(self, instance, validated_data):
        # `variants` is only replaced when the client explicitly sends it, so
        # ordinary product edits (name, price, image, …) leave options untouched.
        variants_data = validated_data.pop('variants', None)
        # Scan tokens only apply to a product being created; edits re-check the saved photo.
        validated_data.pop('freshness_scan_token', None)
        new_images = validated_data.pop('new_images', None) or []
        remove_image_ids = validated_data.pop('remove_image_ids', None) or []
        image_order = validated_data.pop('image_order', None) or []
        primary_image_id = validated_data.pop('primary_image_id', None)

        # What a freshness verification was issued for; see the end of update().
        previous_image_name = instance.image.name if instance.image else ''
        previous_category_id = instance.category_id
        previous_name = instance.name
        cover_photo_changed = 'image' in validated_data

        product = super().update(instance, validated_data)

        if variants_data is not None:
            product.variants.all().delete()
            for variant in variants_data:
                ProductVariant.objects.create(product=product, **variant)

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
