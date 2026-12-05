from django.db import IntegrityError, transaction
from rest_framework import serializers

from config.upload_validation import validate_image_upload
from orders.models import Order
from .models import (
    MAX_PHOTO_BYTES,
    MAX_PHOTOS_PER_REVIEW,
    MAX_REVIEW_TEXT_LENGTH,
    Review,
    ReviewPhoto,
)
from .services import eligibility_error, resolve_review_product


def _absolute(request, image):
    if not image:
        return ''
    url = image.url
    return request.build_absolute_uri(url) if request else url


def validate_photo_file(uploaded):
    """Format and size gate applied to every uploaded review photo."""
    return validate_image_upload(
        uploaded, max_mb=MAX_PHOTO_BYTES // (1024 * 1024), field_label='Photo'
    )


class ReviewPhotoSerializer(serializers.ModelSerializer):
    image_url = serializers.SerializerMethodField()

    class Meta:
        model = ReviewPhoto
        fields = ['id', 'image_url', 'created_at']
        read_only_fields = fields

    def get_image_url(self, obj):
        return _absolute(self.context.get('request'), obj.image)


class ReviewBuyerSerializer(serializers.Serializer):
    """
    Deliberately narrow buyer projection: reviews are public, so only the
    display name and avatar are exposed - never email, phone or address.
    """
    id = serializers.IntegerField(read_only=True)
    name = serializers.SerializerMethodField()
    profile_image = serializers.SerializerMethodField()

    def get_name(self, obj):
        return obj.name or 'BagSakAni Buyer'

    def get_profile_image(self, obj):
        return _absolute(self.context.get('request'), obj.profile_image)


class ReviewSerializer(serializers.ModelSerializer):
    buyer = ReviewBuyerSerializer(read_only=True)
    photos = ReviewPhotoSerializer(many=True, read_only=True)
    seller_id = serializers.IntegerField(read_only=True)
    seller_name = serializers.CharField(source='seller.shop_name', read_only=True)
    order_id = serializers.IntegerField(read_only=True)
    product_id = serializers.IntegerField(read_only=True, allow_null=True)
    product_name = serializers.SerializerMethodField()
    order_number = serializers.CharField(source='order.order_number', read_only=True)
    rating_label = serializers.CharField(read_only=True)
    is_editable = serializers.BooleanField(read_only=True)

    class Meta:
        model = Review
        fields = [
            'id',
            'order_id',
            'order_number',
            'buyer',
            'seller_id',
            'seller_name',
            'product_id',
            'product_name',
            'rating',
            'rating_label',
            'review_text',
            'photos',
            'is_editable',
            'created_at',
            'updated_at',
        ]
        read_only_fields = fields

    def get_product_name(self, obj):
        # The live listing name; '' once the product has been removed.
        return obj.product.name if obj.product_id and obj.product else ''


class ReviewCreateSerializer(serializers.Serializer):
    """
    Accepts a review for a completed order. The buyer is always taken from the
    authenticated request; the seller must genuinely belong to the order.
    """
    order_id = serializers.IntegerField()
    seller_id = serializers.IntegerField(required=False)
    # Optional: the exact listing. Validated against the order's own items;
    # when omitted the server derives it from the order.
    product_id = serializers.IntegerField(required=False, allow_null=True)
    rating = serializers.IntegerField(min_value=1, max_value=5)
    review_text = serializers.CharField(
        required=False,
        allow_blank=True,
        max_length=MAX_REVIEW_TEXT_LENGTH,
        trim_whitespace=True,
    )
    photos = serializers.ListField(
        child=serializers.ImageField(),
        required=False,
        allow_empty=True,
        max_length=MAX_PHOTOS_PER_REVIEW,
    )

    def validate_photos(self, value):
        if len(value) > MAX_PHOTOS_PER_REVIEW:
            raise serializers.ValidationError(
                f'You can attach up to {MAX_PHOTOS_PER_REVIEW} photos.'
            )
        # The cleaned copies (EXIF/GPS removed) are the ones saved.
        return [validate_photo_file(uploaded) for uploaded in value]

    def validate(self, attrs):
        user = self.context['request'].user

        order = Order.objects.filter(id=attrs['order_id']).first()
        if order is None:
            raise serializers.ValidationError({'order_id': 'That order could not be found.'})

        # The seller is resolved against the line items of the order itself, so
        # a tampered seller_id can never attach a review to an unrelated shop.
        seller_id = attrs.get('seller_id')
        if seller_id is None:
            first_item = order.items.filter(seller__isnull=False).first()
            if first_item is None:
                raise serializers.ValidationError(
                    {'seller_id': 'This order has no seller to review.'}
                )
            seller_id = first_item.seller_id

        error = eligibility_error(order, user, seller_id)
        if error:
            raise serializers.ValidationError({'detail': error})

        product_id, product_error = resolve_review_product(
            order, seller_id, attrs.get('product_id')
        )
        if product_error:
            raise serializers.ValidationError({'product_id': product_error})

        attrs['order'] = order
        attrs['seller_id'] = seller_id
        attrs['product_id'] = product_id
        return attrs

    @transaction.atomic
    def create(self, validated_data):
        request = self.context['request']
        photos = validated_data.get('photos') or []

        try:
            review = Review.objects.create(
                order=validated_data['order'],
                buyer=request.user,
                seller_id=validated_data['seller_id'],
                product_id=validated_data['product_id'],
                rating=validated_data['rating'],
                review_text=(validated_data.get('review_text') or '').strip(),
            )
        except IntegrityError:
            # Lost a race against a duplicate submission of the same review.
            raise serializers.ValidationError(
                {'detail': 'You have already reviewed this seller for this order.'}
            )

        for uploaded in photos:
            ReviewPhoto.objects.create(review=review, image=uploaded)

        return review


class ReviewUpdateSerializer(serializers.Serializer):
    """
    Lets the buyer correct their own review inside the edit window. Photos can
    be added, and previously uploaded ones removed by id.
    """
    rating = serializers.IntegerField(min_value=1, max_value=5, required=False)
    review_text = serializers.CharField(
        required=False,
        allow_blank=True,
        max_length=MAX_REVIEW_TEXT_LENGTH,
        trim_whitespace=True,
    )
    photos = serializers.ListField(
        child=serializers.ImageField(),
        required=False,
        allow_empty=True,
        max_length=MAX_PHOTOS_PER_REVIEW,
    )
    remove_photo_ids = serializers.ListField(
        child=serializers.IntegerField(),
        required=False,
        allow_empty=True,
    )

    def validate_photos(self, value):
        # The cleaned copies (EXIF/GPS removed) are the ones saved.
        return [validate_photo_file(uploaded) for uploaded in value]

    def validate(self, attrs):
        review = self.instance
        if not review.is_editable:
            raise serializers.ValidationError(
                {'detail': 'This review can no longer be edited.'}
            )

        keeping = review.photos.exclude(id__in=attrs.get('remove_photo_ids') or []).count()
        if keeping + len(attrs.get('photos') or []) > MAX_PHOTOS_PER_REVIEW:
            raise serializers.ValidationError(
                {'photos': f'A review can have at most {MAX_PHOTOS_PER_REVIEW} photos.'}
            )
        return attrs

    @transaction.atomic
    def update(self, instance, validated_data):
        if 'rating' in validated_data:
            instance.rating = validated_data['rating']
        if 'review_text' in validated_data:
            instance.review_text = (validated_data['review_text'] or '').strip()
        instance.save(update_fields=['rating', 'review_text', 'updated_at'])

        remove_ids = validated_data.get('remove_photo_ids') or []
        if remove_ids:
            for photo in instance.photos.filter(id__in=remove_ids):
                photo.image.delete(save=False)
                photo.delete()

        for uploaded in validated_data.get('photos') or []:
            ReviewPhoto.objects.create(review=instance, image=uploaded)

        return instance
