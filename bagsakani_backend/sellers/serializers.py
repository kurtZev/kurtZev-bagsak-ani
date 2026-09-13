import re
from rest_framework import serializers
from accounts.serializers import UserSummarySerializer
from config.geo import InvalidCoordinates, clean_coordinate_pair
from config.upload_validation import validate_image_upload, validate_verification_upload
from .models import MAX_SHOP_DESCRIPTION_LENGTH, SellerProfile
from .services import followed_seller_ids, follower_count, is_store_open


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


class StoreOpenStatusMixin:
    """
    ``is_open``: whether the store is open right now by its saved hours, or
    null when the seller has not set them. Serializers declare the field.
    """

    def get_is_open(self, obj):
        return is_store_open(obj.opening_time, obj.closing_time)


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
    SellerRatingMixin,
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
    rating_distribution = serializers.SerializerMethodField()
    followers_count = serializers.SerializerMethodField()
    is_following = serializers.SerializerMethodField()
    is_open = serializers.SerializerMethodField()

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
            'shop_image',
            'delivery_enabled',
            'average_rating',
            'review_count',
            'rating_distribution',
            'followers_count',
            'is_following',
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
            'status',
            'rejection_reason',
            'created_at',
            'updated_at',
        ]


class SellerPublicSerializer(
    StoreOpenStatusMixin, SellerFollowMixin, SellerRatingMixin, serializers.ModelSerializer
):
    """
    Public shop serializer for viewing approved seller shops.
    """
    user = UserSummarySerializer(read_only=True)
    seller_type_display = serializers.CharField(source='get_seller_type_display', read_only=True)
    average_rating = serializers.SerializerMethodField()
    review_count = serializers.SerializerMethodField()
    rating_distribution = serializers.SerializerMethodField()
    followers_count = serializers.SerializerMethodField()
    is_following = serializers.SerializerMethodField()
    is_open = serializers.SerializerMethodField()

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
            'shop_image',
            'delivery_enabled',
            'average_rating',
            'review_count',
            'rating_distribution',
            'followers_count',
            'is_following',
            'created_at',
        ]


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
    Farm / business location only — used by
    ``GET|PUT /api/sellers/{id}/location/``.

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


class NearbyStoreSerializer(
    StoreOpenStatusMixin, SellerFollowMixin, SellerRatingMixin, serializers.ModelSerializer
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

    class Meta:
        model = SellerProfile
        fields = [
            'id',
            'store_name',
            'shop_name',
            'seller_name',
            'seller_type',
            'description',
            'category',
            'produce_type',
            'address',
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

    def _available_products(self, obj):
        # The view prefetches these into ``available_products``; fall back to a
        # query so the serializer still works on a bare instance.
        prefetched = getattr(obj, 'available_products', None)
        if prefetched is not None:
            return prefetched
        return list(obj.products.filter(is_available=True).select_related('category'))

    def get_product_categories(self, obj):
        names = []
        for product in self._available_products(obj):
            name = product.category.name if product.category_id else ''
            if name and name not in names:
                names.append(name)
        return sorted(names, key=str.lower)

    def get_product_count(self, obj):
        return len(self._available_products(obj))
