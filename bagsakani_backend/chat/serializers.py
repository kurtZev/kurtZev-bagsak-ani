from django.contrib.auth import get_user_model
from rest_framework import serializers
from sellers.models import SellerProfile
from products.models import Product
from config.upload_validation import validate_image_upload
from .models import MAX_MESSAGE_CHARS, Conversation, Message

User = get_user_model()


def validate_chat_image(image_file, max_size_mb=5):
    """Validate chat attachment image type, integrity, and size."""
    return validate_image_upload(image_file, max_mb=max_size_mb, field_label='Image')


class ParticipantUserSerializer(serializers.ModelSerializer):
    """The other side of a chat as the app shows it: never their email or phone."""
    shop_name = serializers.SerializerMethodField()

    class Meta:
        model = User
        fields = ['id', 'name', 'role', 'profile_image', 'shop_name']

    def get_shop_name(self, obj):
        if hasattr(obj, 'seller_profile') and obj.seller_profile:
            return obj.seller_profile.shop_name
        return None


class ChatProductSerializer(serializers.ModelSerializer):
    class Meta:
        model = Product
        fields = ['id', 'name', 'price', 'unit', 'image']


class MessageSerializer(serializers.ModelSerializer):
    sender_name = serializers.CharField(source='sender.name', read_only=True)
    sender_role = serializers.CharField(source='sender.role', read_only=True)
    sender_image = serializers.SerializerMethodField()
    is_mine = serializers.SerializerMethodField()

    class Meta:
        model = Message
        fields = [
            'id',
            'conversation_id',
            'sender_id',
            'sender_name',
            'sender_role',
            'sender_image',
            'message_type',
            'content',
            'image',
            'is_read',
            'read_at',
            'created_at',
            'is_mine',
        ]
        read_only_fields = [
            'id',
            'conversation_id',
            'sender_id',
            'sender_name',
            'sender_role',
            'sender_image',
            'is_read',
            'read_at',
            'created_at',
            'is_mine',
        ]

    def get_sender_image(self, obj):
        request = self.context.get('request')
        if obj.sender.profile_image:
            if request:
                return request.build_absolute_uri(obj.sender.profile_image.url)
            return obj.sender.profile_image.url
        return None

    def get_is_mine(self, obj):
        request = self.context.get('request')
        if request and request.user.is_authenticated:
            return obj.sender_id == request.user.id
        return False

    def to_representation(self, instance):
        from .contact_mask import shown_text

        data = super().to_representation(instance)
        request = self.context.get('request')
        viewer = request.user if request and request.user.is_authenticated else None
        if data.get('content'):
            data['content'] = shown_text(instance, viewer, self.context.setdefault('_contacts_cache', {}))
        return data


class MessageCreateSerializer(serializers.ModelSerializer):
    # `message` is an accepted alias for `content`, so a client may post either
    # {"content": "Hi"} or {"message": "Hi"} without a 400.
    message = serializers.CharField(write_only=True, required=False, allow_blank=True)

    class Meta:
        model = Message
        fields = ['message_type', 'content', 'image', 'message']

    def validate_image(self, value):
        return validate_chat_image(value)

    def validate(self, attrs):
        alias = attrs.pop('message', None)
        if alias is not None and not attrs.get('content'):
            attrs['content'] = alias

        msg_type = attrs.get('message_type', Message.MessageType.TEXT)
        content = attrs.get('content', '').strip()
        image = attrs.get('image')

        # An image attachment posted without an explicit message_type is still
        # an image message.
        if image and 'message_type' not in attrs:
            msg_type = Message.MessageType.IMAGE
            attrs['message_type'] = msg_type

        if msg_type == Message.MessageType.TEXT and not content:
            raise serializers.ValidationError({'content': 'Text message cannot be empty.'})

        if len(content) > MAX_MESSAGE_CHARS:
            raise serializers.ValidationError(
                {'content': f'Messages can be at most {MAX_MESSAGE_CHARS} characters.'}
            )

        if msg_type == Message.MessageType.IMAGE and not image:
            raise serializers.ValidationError({'image': 'Image file is required for image messages.'})

        return attrs


class ConversationSerializer(serializers.ModelSerializer):
    buyer = ParticipantUserSerializer(read_only=True)
    farmer = ParticipantUserSerializer(read_only=True)
    product = ChatProductSerializer(read_only=True)
    other_participant = serializers.SerializerMethodField()
    latest_message = serializers.SerializerMethodField()
    unread_count = serializers.SerializerMethodField()
    # False until the two have a paid order together; phone numbers and
    # emails in messages are hidden until then (chat.contact_mask).
    contacts_visible = serializers.SerializerMethodField()

    class Meta:
        model = Conversation
        fields = [
            'id',
            'buyer',
            'farmer',
            'product',
            'other_participant',
            'latest_message',
            'unread_count',
            'contacts_visible',
            'created_at',
            'updated_at',
        ]
        read_only_fields = fields

    def get_other_participant(self, obj):
        request = self.context.get('request')
        if request and request.user.is_authenticated:
            other = obj.get_other_participant(request.user)
            return ParticipantUserSerializer(other, context=self.context).data
        return None

    def get_latest_message(self, obj):
        msg = obj.latest_message
        if msg:
            return MessageSerializer(msg, context=self.context).data
        return None

    def get_unread_count(self, obj):
        request = self.context.get('request')
        if request and request.user.is_authenticated:
            return obj.unread_count_for(request.user)
        return 0

    def get_contacts_visible(self, obj):
        from .contact_mask import contacts_visible

        return contacts_visible(obj, self.context.setdefault('_contacts_cache', {}))


class ConversationCreateSerializer(serializers.Serializer):
    """
    Resolves the *other* participant of a conversation and returns the single
    conversation shared with the requesting user, creating it only if needed.

    Each accepted field names exactly one ID space, because SellerProfile IDs and
    User IDs overlap. Resolving one field against both tables (the previous
    behaviour) silently pointed a chat at whoever happened to own the matching
    SellerProfile row:

        participant_id -> User.id      (preferred, unambiguous, either role)
        farmer_id      -> User.id
        seller_id      -> SellerProfile.id, falling back to User.id only for
                          backwards compatibility with older clients
        product_id     -> the User owning the product's SellerProfile
    """
    participant_id = serializers.IntegerField(required=False, allow_null=True)
    farmer_id = serializers.IntegerField(required=False, allow_null=True)
    seller_id = serializers.IntegerField(required=False, allow_null=True)
    product_id = serializers.IntegerField(required=False, allow_null=True)

    def validate(self, attrs):
        participant_id = attrs.get('participant_id')
        farmer_id = attrs.get('farmer_id')
        seller_id = attrs.get('seller_id')
        product_id = attrs.get('product_id')

        if not any([participant_id, farmer_id, seller_id, product_id]):
            raise serializers.ValidationError(
                'Specify the other participant via participant_id, farmer_id, '
                'seller_id, or product_id.'
            )

        product = None
        target = None

        # product_id is the most specific signal: it names a seller outright.
        if product_id:
            product = Product.objects.select_related('seller__user').filter(id=product_id).first()
            if not product:
                raise serializers.ValidationError({'product_id': 'Product not found.'})
            target = product.seller.user

        # participant_id and farmer_id are always User IDs. No SellerProfile lookup.
        if target is None and participant_id:
            target = User.objects.filter(id=participant_id).first()
            if not target:
                raise serializers.ValidationError({'participant_id': 'User not found.'})

        if target is None and farmer_id:
            target = User.objects.filter(id=farmer_id).first()
            if not target:
                raise serializers.ValidationError({'farmer_id': 'User not found.'})

        # seller_id is a SellerProfile ID. The User fallback is kept only so
        # older clients keep working, and is never consulted when the ID matches
        # a real SellerProfile.
        if target is None and seller_id:
            seller_prof = SellerProfile.objects.select_related('user').filter(id=seller_id).first()
            if seller_prof:
                target = seller_prof.user
            else:
                target = User.objects.filter(id=seller_id).first()
            if not target:
                raise serializers.ValidationError({'seller_id': 'Seller not found.'})

        request = self.context.get('request')
        if request and request.user.id == target.id:
            raise serializers.ValidationError(
                'You cannot start a conversation with yourself.'
            )

        attrs['resolved_target'] = target
        attrs['resolved_product'] = product
        return attrs

    @staticmethod
    def _assign_roles(initiator, target):
        """
        Decide which participant occupies the buyer column and which the farmer
        column. The conversation is the same thread either way, so the roles have
        to come out identical no matter who opened it first - otherwise a seller
        messaging a buyer would create a second, mirrored conversation.

        The participant who owns a seller profile is the farmer.
        """
        target_is_seller = SellerProfile.objects.filter(user=target).exists()
        if target_is_seller:
            return initiator, target

        initiator_is_seller = SellerProfile.objects.filter(user=initiator).exists()
        if initiator_is_seller:
            return target, initiator

        # Neither party sells: keep the initiator as the buyer.
        return initiator, target

    def create(self, validated_data):
        from django.db import IntegrityError, transaction
        from django.db.models import Q

        request = self.context['request']
        initiator = request.user
        target = validated_data['resolved_target']
        product = validated_data.get('resolved_product')

        buyer, farmer = self._assign_roles(initiator, target)

        def _existing():
            # Matched in both directions so a conversation is found regardless of
            # which side created it or how roles were assigned at the time.
            return Conversation.objects.filter(
                Q(buyer=buyer, farmer=farmer) | Q(buyer=farmer, farmer=buyer)
            ).order_by('id').first()

        with transaction.atomic():
            conv = _existing()
            if conv is None:
                try:
                    with transaction.atomic():
                        conv = Conversation.objects.create(
                            buyer=buyer, farmer=farmer, product=product
                        )
                    self.context['created'] = True
                except IntegrityError:
                    # A concurrent request won the race against the uniqueness
                    # constraint; adopt the conversation it created.
                    conv = _existing()
                    if conv is None:
                        raise

            if product and conv.product_id != product.id:
                conv.product = product
                conv.save(update_fields=['product', 'updated_at'])

        return conv
