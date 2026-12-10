import re
from rest_framework import serializers
from accounts.serializers import UserSummarySerializer
from config.geo import InvalidCoordinates, clean_coordinate_pair
from config.upload_validation import validate_image_upload, validate_verification_upload
from .models import MAX_SHOP_DESCRIPTION_LENGTH, SellerLocation, SellerProfile
from .services import followed_seller_ids, follower_count, following_count, is_store_open
from .pickup import can_see_full_address, contact_visible, owner_or_staff_view, pickup_area


class ShopImageValidationMixin:
    """Shared shop-photo gate for every serializer that writes shop_image."""

    def validate_shop_image(self, value):
        return validate_image_upload(value, max_mb=5, field_label='Shop image')


class VerificationDocumentValidationMixin:
    """
    Shared gate for the seller verification upload (Gov ID / RSBSA / permit).

    These files land in the private seller-verifications bucket, which also
    allows PDFs — validate_verification_upload accepts JPG/PNG/WEBP or a
    genuine PDF, never trusting the extension or client Content-Type alone.
    """

    def validate_verification_document(self, value):
        return validate_verification_upload(value, max_mb=10)


class SellerRatingMixin:
    """
    Exposes the seller's aggregated buyer rating. The figures are always
    derived from the reviews app so there is a single source of truth.
    """

    def get_verified_sales_count(self, obj):
        """
        "Verified sales": orders with this farm's goods completed in the app.
        Only these can be reviewed too (reviews.services.eligibility_error).
        """
        from orders.models import Order

        cache = self.context.setdefault('_seller_verified_sales_cache', {})
        if obj.pk not in cache:
            cache[obj.pk] = (Order.objects.filter(status=Order.Status.COMPLETED, items__seller=obj)
                             .values('pk').distinct().count())
        return cache[obj.pk]
    def get_rating_summary(self, obj):
        from reviews.services import rating_summary

        # Cached on the serializer context so a product list containing many
        # items from the same shop aggregates that shop's reviews only once.
        cache = self.context.setdefault('_seller_rating_cache', {})
        if obj.pk not in cache:
            cache[obj.pk] = rating_summary(obj)
        return cache[obj.pk]

    def get_average_rating(self, obj):
        return self.get_rating_summary(obj)['average_rating']

    def get_review_count(self, obj):
        return self.get_rating_summary(obj)['review_count']

    def get_rating_distribution(self, obj):
        return self.get_rating_summary(obj)['rating_distribution']


class SellerFollowMixin:
    """
    Exposes the shop's follower figures: the exact count, and whether the
    viewer making this request follows the shop.

    Both are computed on the server. ``followers_count`` prefers the
    ``followers_count`` annotation added by ``services.with_follower_counts``
    so a list of shops costs no extra query per shop, and falls back to a
    direct COUNT for the few code paths that serialize a single instance.

    Serializers using this mixin declare the two fields themselves, the same
    way they already declare the rating fields.
    """

    def get_followers_count(self, obj):
        annotated = getattr(obj, 'followers_count', None)
        if annotated is not None:
            return annotated

        # No annotation (a single instance, or a product list that nests its
        # shop): count once per shop and reuse it, the same way the rating
        # mixin caches its aggregate.
        cache = self.context.setdefault('_seller_follower_count_cache', {})
        if obj.pk not in cache:
            cache[obj.pk] = follower_count(obj)
        return cache[obj.pk]

    def get_is_following(self, obj):
        request = self.context.get('request')
        user = getattr(request, 'user', None)
        if not user or not user.is_authenticated:
            return False

        # One query per request, shared by every shop in the payload.
        if '_followed_seller_ids' not in self.context:
            self.context['_followed_seller_ids'] = followed_seller_ids(user)
        return obj.pk in self.context['_followed_seller_ids']

    def get_following_count(self, obj):
        """Shops the owner's account follows — a count only, never the list."""
        annotated = getattr(obj, 'following_count', None)
        if annotated is not None:
            return annotated
        # Cached per account so a product list with many cards from the same
        # shop counts once (products.services.listing preloads it in bulk).
        cache = self.context.setdefault('_user_following_count_cache', {})
        if obj.user_id not in cache:
            cache[obj.user_id] = following_count(obj.user_id)
        return cache[obj.user_id]


class PaidPlanMixin:
    """
    ``paid_plan``: ``'premium'`` or ``'pro'`` while the seller holds that
    approved, active, unexpired plan, otherwise null. It drives the public
    "Premium Seller" / "Pro Seller" badge, so trial and free sellers never
    get one. Serializers declare the field.
    """

    def get_paid_plan(self, obj):
        from subscriptions.services import has_active_subscription

        subscription = has_active_subscription(obj.user)
        return str(subscription.plan_id) if subscription else None


class StoreOpenStatusMixin:
    """
    ``is_open``: whether the store is open right now by its saved hours, or
    null when the seller has not set them. Serializers declare the field.
    """

    def get_is_open(self, obj):
        return is_store_open(obj.opening_time, obj.closing_time)


WEEKDAY_CODES = ('MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN')


class DeliveryScheduleMixin:
    """``delivery_schedule``: the one line buyers read ('' when no delivery day is set)."""

    def get_delivery_schedule(self, obj):
        from .schedule import delivery_schedule_text

        return delivery_schedule_text(obj)


class StoreTrustMixin:
    """
    ``is_verified``: the seller passed the admin verification of their
    application (ID / permit review). It is independent of the subscription —
    a Premium plan alone never earns the badge. ``identity_verified`` (a model
    field) is the stronger, separate seller identity verification.

    ``banner_image``: the Pro store banner, shown only while the seller holds
    an active Pro/Premium plan. The file itself is kept when a plan lapses.
    """

    def get_is_verified(self, obj):
        return obj.status == SellerProfile.Status.APPROVED and obj.user.is_active

    def get_banner_image(self, obj):
        from subscriptions.services import user_has_active_pro_subscription

        if not obj.banner_image or not user_has_active_pro_subscription(obj.user):
            return None
        request = self.context.get('request')
        url = obj.banner_image.url
        return request.build_absolute_uri(url) if request and url.startswith('/') else url


def validate_operating_days(value):
    if value in (None, ''):
        return []
    if not isinstance(value, list):
        raise serializers.ValidationError('Operating days must be a list such as ["MON", "TUE"].')
    days = []
    for item in value:
        code = str(item).strip().upper()[:3]
        if code not in WEEKDAY_CODES:
            raise serializers.ValidationError(f"'{item}' is not a weekday.")
        if code not in days:
            days.append(code)
    return sorted(days, key=WEEKDAY_CODES.index)


def shop_description_field():
    """
    The shop bio field, exactly as the seller typed it.

    Only leading/trailing whitespace is removed — the text is never rewritten,
    completed or given a default. Blank is always accepted, so a seller may
    clear their bio and save it empty.
    """
    return serializers.CharField(
        required=False,
        allow_blank=True,
        allow_null=True,
        trim_whitespace=True,
        max_length=MAX_SHOP_DESCRIPTION_LENGTH,
    )


class ShopDescriptionMixin:
    """Shared bio handling for every serializer that writes the shop bio."""

    def validate_description(self, value):
        return (value or '').strip()


class SellerLocationValidationMixin:
    """
    Validates farm coordinates for every write path.

    Coordinates from the app are never trusted: they are range-checked here and
    must always arrive as a pair, so a seller can never end up with half a pin.
    """

    def validate(self, attrs):
        attrs = super().validate(attrs)

        has_latitude = 'latitude' in attrs
        has_longitude = 'longitude' in attrs
        if not has_latitude and not has_longitude:
            return attrs

        instance = getattr(self, 'instance', None)
        latitude = attrs.get('latitude', getattr(instance, 'latitude', None))
        longitude = attrs.get('longitude', getattr(instance, 'longitude', None))

        try:
            latitude, longitude = clean_coordinate_pair(latitude, longitude)
        except InvalidCoordinates as error:
            raise serializers.ValidationError({'latitude': str(error)})

        attrs['latitude'] = latitude
        attrs['longitude'] = longitude
        return attrs


class SellerProfileSerializer(
    SellerLocationValidationMixin,
    ShopDescriptionMixin,
    ShopImageValidationMixin,
    VerificationDocumentValidationMixin,
    StoreOpenStatusMixin,
    SellerFollowMixin,
    PaidPlanMixin,
    SellerRatingMixin,
    DeliveryScheduleMixin,
    serializers.ModelSerializer,
):
    """
    Serializer for SellerProfile representation.
    """
    user = UserSummarySerializer(read_only=True)
    seller_type_display = serializers.CharField(source='get_seller_type_display', read_only=True)
    description = shop_description_field()
    average_rating = serializers.SerializerMethodField()
    review_count = serializers.SerializerMethodField()
    verified_sales_count = serializers.SerializerMethodField()
    rating_distribution = serializers.SerializerMethodField()
    followers_count = serializers.SerializerMethodField()
    is_following = serializers.SerializerMethodField()
    is_open = serializers.SerializerMethodField()
    is_verified = serializers.SerializerMethodField()
    following_count = serializers.SerializerMethodField()
    paid_plan = serializers.SerializerMethodField()
    # The owner always sees their stored banner, even while it is hidden
    # from buyers because the plan lapsed.
    banner_image = serializers.ImageField(required=False, allow_null=True)
    operating_days = serializers.JSONField(required=False)
    delivery_days = serializers.JSONField(required=False)
    delivery_schedule = serializers.SerializerMethodField()

    def get_is_verified(self, obj):
        return StoreTrustMixin.get_is_verified(self, obj)

    def validate_delivery_days(self, value):
        return validate_operating_days(value)

    def validate_delivery_days_note(self, value):
        return (value or '').strip()

    # Own-vehicle limits (owner 2026-12-09): the platform caps what a farmer may set.
    def validate_max_delivery_km(self, value):
        from market.models import MarketSettings

        cap = MarketSettings.get().farmer_max_km_cap
        if value is None or value <= 0 or value > cap:
            raise serializers.ValidationError(f'Between 1 and {cap:g} km.')
        return value

    def validate_handling_fee_per_kg(self, value):
        from market.models import MarketSettings

        cap = MarketSettings.get().farmer_handling_max_per_kg
        if value is None or value < 0 or value > cap:
            raise serializers.ValidationError(f'From P0 to P{cap:g} a kg.')
        return value

    def validate_handling_fee_max(self, value):
        from market.models import MarketSettings

        cap = MarketSettings.get().farmer_handling_max
        if value is None or value < 0 or value > cap:
            raise serializers.ValidationError(f'From P0 to P{cap:g} an order.')
        return value

    def validate_bring_to_group_km(self, value):
        if value is None or value < 0 or value > 40:
            raise serializers.ValidationError('From 0 (never) to 40 km.')
        return value

    def validate_banner_image(self, value):
        if value is None:
            return value
        return validate_image_upload(value, max_mb=5, field_label='Store banner')

    def validate_operating_days(self, value):
        return validate_operating_days(value)

    class Meta:
        model = SellerProfile
        fields = [
            'id',
            'user',
            'shop_name',
            'owner_name',
            'seller_type',
            'seller_type_display',
            'produce_type',
            'description',
            'phone',
            'address',
            'barangay',
            'latitude',
            'longitude',
            'opening_time',
            'closing_time',
            'is_open',
            'operating_days',
            'shop_image',
            'banner_image',
            'delivery_enabled',
            'delivery_max_orders_per_day',
            'delivery_notes',
            'delivery_days',
            'delivery_cutoff_time',
            'delivery_cutoff_day_before',
            'delivery_days_note',
            'max_delivery_km',
            'handling_fee_per_kg',
            'handling_fee_max',
            'bring_to_group_km',
            'delivery_schedule',
            'is_verified',
            'identity_verified',
            'average_rating',
            'review_count',
            'verified_sales_count',
            'rating_distribution',
            'followers_count',
            'is_following',
            'following_count',
            'paid_plan',
            'verification_doc_type',
            'id_or_permit_number',
            'verification_document',
            'status',
            'rejection_reason',
            'created_at',
            'updated_at',
        ]
        read_only_fields = [
            'id',
            'user',
            'identity_verified',
            'status',
            'rejection_reason',
            'created_at',
            'updated_at',
        ]


class SellerPublicSerializer(
    StoreTrustMixin, StoreOpenStatusMixin, SellerFollowMixin, PaidPlanMixin, SellerRatingMixin,
    DeliveryScheduleMixin, serializers.ModelSerializer,
):
    """
    Public shop serializer for viewing approved seller shops.
    """
    user = UserSummarySerializer(read_only=True)
    seller_type_display = serializers.CharField(source='get_seller_type_display', read_only=True)
    average_rating = serializers.SerializerMethodField()
    review_count = serializers.SerializerMethodField()
    verified_sales_count = serializers.SerializerMethodField()
    rating_distribution = serializers.SerializerMethodField()
    followers_count = serializers.SerializerMethodField()
    is_following = serializers.SerializerMethodField()
    is_open = serializers.SerializerMethodField()
    is_verified = serializers.SerializerMethodField()
    following_count = serializers.SerializerMethodField()
    paid_plan = serializers.SerializerMethodField()
    # The pickup point's barangay and town. The full text address is not
    # public (owner 2026-12-10): buyers with an order get it on the order.
    pickup_area = serializers.SerializerMethodField()
    banner_image = serializers.SerializerMethodField()
    delivery_schedule = serializers.SerializerMethodField()

    class Meta:
        model = SellerProfile
        fields = [
            'id',
            'user',
            'shop_name',
            'owner_name',
            'seller_type',
            'seller_type_display',
            'produce_type',
            'description',
            'phone',
            'pickup_area',
            'barangay',
            'latitude',
            'longitude',
            'opening_time',
            'closing_time',
            'is_open',
            'operating_days',
            'shop_image',
            'banner_image',
            'delivery_enabled',
            'delivery_max_orders_per_day',
            'delivery_notes',
            'delivery_days',
            'delivery_schedule',
            'is_verified',
            'identity_verified',
            'average_rating',
            'review_count',
            'verified_sales_count',
            'rating_distribution',
            'followers_count',
            'is_following',
            'following_count',
            'paid_plan',
            'created_at',
        ]

    def get_pickup_area(self, obj):
        return pickup_area(obj)

    def to_representation(self, instance):
        data = super().to_representation(instance)
        # The farmer's phone is not public (owner 2026-12-10): buyers chat in
        # the app until they order, and the order carries the number. The
        # account email is only for the farmer and staff.
        if not contact_visible(self.context, instance):
            data.pop('phone', None)
        if not owner_or_staff_view(self.context, instance) and isinstance(data.get('user'), dict):
            data['user'].pop('email', None)
        return data


class SellerRegistrationSerializer(
    SellerLocationValidationMixin,
    ShopDescriptionMixin,
    VerificationDocumentValidationMixin,
    serializers.ModelSerializer,
):
    """
    Serializer for BUYER submitting a seller registration application.
    Supports 2-tier verification: Farmer vs Business.
    """
    farm_name = serializers.CharField(source='shop_name', required=False)
    location = serializers.CharField(source='address', required=False)
    description = shop_description_field()

    class Meta:
        model = SellerProfile
        fields = [
            'id',
            'shop_name',
            'farm_name',
            'owner_name',
            'seller_type',
            'produce_type',
            'description',
            'phone',
            'address',
            'location',
            'latitude',
            'longitude',
            'verification_doc_type',
            'id_or_permit_number',
            'verification_document',
            'status',
            'created_at',
        ]
        read_only_fields = ['id', 'status', 'created_at']

    def validate_shop_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Farm or Shop name is required.")
        if len(value.strip()) < 2:
            raise serializers.ValidationError("Name must be at least 2 characters long.")
        return value.strip()

    def validate_owner_name(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Owner / Representative name is required.")
        return value.strip()

    def validate_produce_type(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Produce type is required.")
        return value.strip()

    def validate_address(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Farm location / store address is required.")
        return value.strip()

    def validate_id_or_permit_number(self, value):
        if not value or not value.strip():
            raise serializers.ValidationError("Verification document/permit number is required.")
        return value.strip()

    def validate_phone(self, value):
        if value:
            cleaned = re.sub(r'[\s\-()]', '', value)
            if not re.match(r'^(\+?63|0)9\d{9}$', cleaned) and not re.match(r'^\+?\d{10,15}$', cleaned):
                raise serializers.ValidationError(
                    "Invalid phone number format. Please provide a valid phone number."
                )
            return cleaned
        return value

    def validate(self, attrs):
        # Runs the shared coordinate range/pairing checks first.
        attrs = super().validate(attrs)

        request = self.context.get('request')
        if not request or not request.user or not request.user.is_authenticated:
            raise serializers.ValidationError("Authentication is required to register as a seller.")

        user = request.user

        # Prevent duplicate registration if already approved
        existing = SellerProfile.objects.filter(user=user).first()
        if existing and existing.status == SellerProfile.Status.APPROVED:
            raise serializers.ValidationError(
                "You are already an approved seller with an active seller profile."
            )
        # A pending application is being checked (by the town MAO or an admin);
        # it must not change underneath the reviewer. Reapply after a decision.
        if existing and existing.status == SellerProfile.Status.PENDING:
            raise serializers.ValidationError(
                "Your application is already being checked. You can apply again only if it is turned down."
            )

        return attrs

    def create(self, validated_data):
        user = self.context['request'].user
        if not validated_data.get('phone') and user.phone:
            validated_data['phone'] = user.phone

        # Handle updating existing profile (e.g. re-application or pending)
        existing = SellerProfile.objects.filter(user=user).first()
        if existing:
            for key, val in validated_data.items():
                setattr(existing, key, val)
            existing.status = SellerProfile.Status.PENDING
            existing.rejection_reason = None
            existing.save()
            return existing

        seller_profile = SellerProfile.objects.create(
            user=user,
            status=SellerProfile.Status.PENDING,
            **validated_data
        )
        return seller_profile


class SellerRejectionSerializer(serializers.Serializer):
    """
    Serializer for admin rejecting a seller application.
    """
    reason = serializers.CharField(
        required=False,
        allow_blank=True,
        max_length=1000,
        help_text="Optional reason for rejection."
    )


class SellerLocationSerializer(SellerLocationValidationMixin, serializers.ModelSerializer):
    """
    The pickup point only — used by ``GET|PUT /api/sellers/{id}/location/``.
    The full text address goes to the seller, staff and buyers with an order;
    everyone else gets the pin and the pickup area.

    Deliberately narrow: it exposes the shop name and the marketplace-level
    location a buyer needs to find the farm, and nothing else about the seller.
    """
    shop_name = serializers.CharField(read_only=True)
    has_map_location = serializers.BooleanField(read_only=True)

    class Meta:
        model = SellerProfile
        fields = [
            'id',
            'shop_name',
            'address',
            'latitude',
            'longitude',
            'has_map_location',
            'updated_at',
        ]
        read_only_fields = ['id', 'shop_name', 'has_map_location', 'updated_at']

    def validate_address(self, value):
        return (value or '').strip()

    def to_representation(self, instance):
        data = super().to_representation(instance)
        data['pickup_area'] = pickup_area(instance)
        request = self.context.get('request')
        if not can_see_full_address(getattr(request, 'user', None), instance):
            data['address'] = ''
        return data


class NearbyStoreSerializer(
    StoreTrustMixin, StoreOpenStatusMixin, SellerFollowMixin, SellerRatingMixin, DeliveryScheduleMixin,
    serializers.ModelSerializer
):
    """
    One shop on the buyers' Nearby Stores map.

    Public marketplace information only. A buyer's own delivery coordinates are
    never part of this payload — they live on the order and are readable only
    by that order's buyer, its sellers, and staff.
    """
    store_name = serializers.CharField(source='shop_name', read_only=True)
    seller_name = serializers.SerializerMethodField()
    category = serializers.CharField(source='produce_type', read_only=True)
    contact_number = serializers.CharField(source='phone', read_only=True)
    average_rating = serializers.SerializerMethodField()
    review_count = serializers.SerializerMethodField()
    rating_distribution = serializers.SerializerMethodField()
    followers_count = serializers.SerializerMethodField()
    is_following = serializers.SerializerMethodField()

    # Straight-line distance from the buyer, annotated by the view. Absent when
    # the buyer did not supply their own coordinates.
    distance_km = serializers.SerializerMethodField()

    # Open / closed right now, from the seller's saved hours. Null when unset.
    is_open = serializers.SerializerMethodField()

    # Names of the categories this shop currently sells in, taken from its
    # available products — the same catalogue the rest of the app shows.
    product_categories = serializers.SerializerMethodField()
    product_count = serializers.SerializerMethodField()
    # Barangay and town of the pickup point; the full address is not public.
    pickup_area = serializers.SerializerMethodField()
    is_verified = serializers.SerializerMethodField()
    banner_image = serializers.SerializerMethodField()
    delivery_schedule = serializers.SerializerMethodField()
    # Premium sellers' extra farms / pickup points, public while Premium is active.
    additional_locations = serializers.SerializerMethodField()
    # True for the viewer's own shop, so the buyer map can label it.
    is_own_store = serializers.SerializerMethodField()

    class Meta:
        model = SellerProfile
        fields = [
            'is_own_store',
            'is_verified',
            'banner_image',
            'operating_days',
            'delivery_notes',
            'delivery_days',
            'delivery_schedule',
            'additional_locations',
            'id',
            'store_name',
            'shop_name',
            'seller_name',
            'seller_type',
            'description',
            'category',
            'produce_type',
            'pickup_area',
            'barangay',
            'latitude',
            'longitude',
            'contact_number',
            'opening_time',
            'closing_time',
            'is_open',
            'shop_image',
            'delivery_enabled',
            'average_rating',
            'review_count',
            'rating_distribution',
            'followers_count',
            'is_following',
            'product_categories',
            'product_count',
            'distance_km',
        ]

    def get_seller_name(self, obj):
        """The owner's display name, as already shown on the shop page."""
        return obj.owner_name or obj.user.name

    def get_distance_km(self, obj):
        return getattr(obj, 'annotated_distance_km', None)

    def get_is_own_store(self, obj):
        request = self.context.get('request')
        user = getattr(request, 'user', None)
        return bool(user and user.is_authenticated and obj.user_id == user.pk)

    def _available_products(self, obj):
        # The view prefetches these into ``available_products``; fall back to a
        # query so the serializer still works on a bare instance.
        prefetched = getattr(obj, 'available_products', None)
        if prefetched is not None:
            return prefetched
        from products.services.visibility import browsable

        return list(browsable(obj.products.all()).select_related('category'))

    def get_product_categories(self, obj):
        names = []
        for product in self._available_products(obj):
            name = product.category.name if product.category_id else ''
            if name and name not in names:
                names.append(name)
        return sorted(names, key=str.lower)

    def get_product_count(self, obj):
        return len(self._available_products(obj))

    def get_additional_locations(self, obj):
        from subscriptions import plans
        from products.services.pricing import seller_has_paid_feature

        if not seller_has_paid_feature(obj, plans.MULTIPLE_LOCATIONS):
            return []
        rows = SellerExtraLocationPublicSerializer(obj.locations.all(), many=True).data
        if not contact_visible(self.context, obj):
            for row in rows:
                row.pop('contact_number', None)
        return rows

    def get_pickup_area(self, obj):
        return pickup_area(obj)

    def to_representation(self, instance):
        data = super().to_representation(instance)
        # Chat first; the number comes with an order (owner 2026-12-10).
        if not contact_visible(self.context, instance):
            data.pop('contact_number', None)
        return data


class SellerExtraLocationSerializer(SellerLocationValidationMixin, serializers.ModelSerializer):
    """
    A Premium seller's additional location (farm, pickup point, store,
    warehouse). Seller data only — buyer locations are separate models.
    """
    location_type_display = serializers.CharField(source='get_location_type_display', read_only=True)

    class Meta:
        model = SellerLocation
        fields = [
            'id', 'name', 'location_type', 'location_type_display', 'address', 'barangay',
            'latitude', 'longitude', 'contact_number', 'notes', 'created_at', 'updated_at',
        ]
        read_only_fields = ['id', 'location_type_display', 'created_at', 'updated_at']

    def validate_name(self, value):
        value = (value or '').strip()
        if not value:
            raise serializers.ValidationError('Give this location a name.')
        return value

    def validate(self, attrs):
        attrs = super().validate(attrs)
        if self.instance is None and ('latitude' not in attrs or 'longitude' not in attrs):
            raise serializers.ValidationError({'latitude': 'Pick this location on the map.'})
        return attrs


class SellerExtraLocationPublicSerializer(serializers.ModelSerializer):
    """An extra pickup point on the public map: the pin and barangay, no address."""
    location_type_display = serializers.CharField(source='get_location_type_display', read_only=True)

    class Meta:
        model = SellerLocation
        fields = [
            'id', 'name', 'location_type', 'location_type_display', 'barangay',
            'latitude', 'longitude', 'contact_number', 'notes',
        ]
        read_only_fields = fields

