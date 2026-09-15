import logging
from typing import Optional, Dict, Any, List
from django.contrib.auth import get_user_model
from django.utils import timezone
from .models import Notification, NotificationPreference, DeviceToken
from .fcm_service import send_push_multicast

logger = logging.getLogger(__name__)
User = get_user_model()


class NotificationService:
    """
    Centralized service for generating notifications and dispatching FCM push alerts.
    Validates preferences, enforces deduplication/idempotency, stores database records,
    and pushes to all active registered devices for the recipient.
    """

    @classmethod
    def should_notify(cls, user, notification_type: str) -> bool:
        """
        Determines whether notification of a given category is enabled by user preference.
        Critical order/account notifications are always enabled.
        """
        pref, _ = NotificationPreference.objects.get_or_create(user=user)

        # Mapping of notification types to preference toggles
        if notification_type in (
            Notification.NotificationType.ORDER_CONFIRMED,
            Notification.NotificationType.ORDER_HARVESTED,
            Notification.NotificationType.ORDER_SHIPPED,
            Notification.NotificationType.ORDER_OUT_FOR_DELIVERY,
            Notification.NotificationType.ORDER_DELIVERED,
            Notification.NotificationType.ORDER_CANCELLED,
            Notification.NotificationType.ORDER_UPDATE,
        ):
            return pref.order_updates_enabled

        if notification_type == Notification.NotificationType.NEW_ORDER:
            return pref.new_orders_enabled

        # Reviews are shop feedback, so they follow the seller's order toggle.
        if notification_type == Notification.NotificationType.NEW_REVIEW:
            return pref.new_orders_enabled

        if notification_type == Notification.NotificationType.NEW_CHAT_MESSAGE:
            return pref.new_messages_enabled

        if notification_type == Notification.NotificationType.BAGSAK_PRESYO:
            return pref.bagsak_presyo_enabled

        if notification_type in (
            Notification.NotificationType.PRODUCT_RECOMMENDATION,
            Notification.NotificationType.NEW_HARVEST,
        ):
            return pref.product_notifications_enabled

        if notification_type == Notification.NotificationType.PREORDER_AVAILABLE:
            return pref.order_updates_enabled

        if notification_type in (
            Notification.NotificationType.SUBSCRIPTION_RENEWAL_REMINDER,
            Notification.NotificationType.SUBSCRIPTION_RENEWED,
            Notification.NotificationType.SUBSCRIPTION_EXPIRED,
        ):
            return pref.subscription_reminders_enabled

        return True

    @classmethod
    def send_notification(
        cls,
        recipient,
        title: str,
        message: str,
        notification_type: str = Notification.NotificationType.SYSTEM,
        data: Optional[Dict[str, Any]] = None,
        product=None,
        related_order=None,
        related_message=None,
        event_id: Optional[str] = None,
        distance_km=None,
        interest_score=None,
        ranking_score=None,
        distance_tier: str = '',
        skip_push: bool = False,
    ) -> Optional[Notification]:
        """
        Core notification pipeline:
        1. Check idempotency (event_id).
        2. Check user preference for category.
        3. Save in-app notification record.
        4. Deliver FCM push to all recipient active devices.
        """
        if not recipient or not recipient.is_authenticated:
            logger.warning('Attempted to send notification to invalid/unauthenticated recipient.')
            return None

        # 1. Idempotency check
        if event_id:
            existing = Notification.objects.filter(recipient=recipient, event_id=event_id).first()
            if existing:
                logger.info(f'Notification with event_id="{event_id}" already exists for {recipient.email}. Skipping.')
                return existing

        # 2. Preference check
        if not cls.should_notify(recipient, notification_type):
            logger.info(f'User {recipient.email} opted out of {notification_type}. Notification skipped.')
            return None

        payload_data = dict(data) if data else {}
        payload_data.setdefault('notification_type', str(notification_type))
        if related_order:
            payload_data.setdefault('order_id', str(related_order.id))
            payload_data.setdefault('order_number', str(related_order.order_number))
        if product:
            payload_data.setdefault('product_id', str(product.id))
        if related_message:
            payload_data.setdefault('conversation_id', str(related_message.conversation_id))
            payload_data.setdefault('message_id', str(related_message.id))

        # 3. Create persistent Notification record in DB
        notif = Notification.objects.create(
            recipient=recipient,
            title=title,
            message=message,
            notification_type=notification_type,
            data=payload_data,
            product=product,
            related_order=related_order,
            related_message=related_message,
            event_id=event_id,
            push_status=Notification.PushStatus.PENDING,
            distance_km=distance_km,
            interest_score=interest_score,
            ranking_score=ranking_score,
            distance_tier=distance_tier,
        )

        if skip_push:
            notif.push_status = Notification.PushStatus.SKIPPED
            notif.save(update_fields=['push_status'])
            return notif

        # 4. Find active device tokens and deliver push
        tokens = list(
            DeviceToken.objects.filter(
                user=recipient,
                is_active=True
            ).values_list('token', flat=True)
        )

        if not tokens:
            notif.push_status = Notification.PushStatus.SKIPPED
            notif.save(update_fields=['push_status'])
            return notif

        try:
            push_result = send_push_multicast(
                tokens=tokens,
                title=title,
                body=message,
                data=payload_data,
                notification_type=notification_type,
            )
            if push_result.get('success_count', 0) > 0:
                notif.push_status = Notification.PushStatus.SENT
            else:
                notif.push_status = Notification.PushStatus.FAILED
            notif.save(update_fields=['push_status'])
        except Exception as e:
            logger.error(f'Failed to dispatch push for notification {notif.id}: {e}')
            notif.push_status = Notification.PushStatus.FAILED
            notif.save(update_fields=['push_status'])

        return notif

    # ============================================================
    # HELPER BUSINESS TRIGGERS
    # ============================================================

    @classmethod
    def notify_order_placed(cls, order):
        """
        Notifies seller(s) that a new order was placed.
        Handles multi-seller orders by notifying each distinct seller.
        """
        # Determine sellers from order items
        sellers = set()
        items_by_seller = {}
        for item in order.items.select_related('seller__user').all():
            if item.seller and item.seller.user:
                sellers.add(item.seller.user)
                items_by_seller.setdefault(item.seller.user, []).append(item)

        for seller_user in sellers:
            items = items_by_seller.get(seller_user, [])
            item_desc = f"{items[0].quantity:.0f}{items[0].unit} {items[0].product_name}" if items else "Produce"
            if len(items) > 1:
                item_desc += f" and {len(items)-1} more items"

            title = "New Order Received! 🌾"
            body = f"New order #{order.order_number} received for {item_desc}."
            event_id = f"order_{order.id}_placed_{seller_user.id}"

            cls.send_notification(
                recipient=seller_user,
                title=title,
                message=body,
                notification_type=Notification.NotificationType.NEW_ORDER,
                data={
                    'screen': 'seller_order_detail',
                    'order_id': order.id,
                    'order_number': order.order_number,
                },
                related_order=order,
                event_id=event_id,
            )

    @classmethod
    def notify_order_status_updated(cls, order, new_status: str):
        """
        Notifies buyer when farmer/seller updates order fulfillment status.
        """
        buyer = order.user
        first_item = order.items.first()
        prod_name = first_item.product_name if first_item else 'produce'

        status_mapping = {
            'PREORDER': (
                Notification.NotificationType.ORDER_UPDATE,
                "Pre-order Placed 🌱",
                f"Your pre-order #{order.order_number} for {prod_name} is reserved. We'll let you know when it is harvested."
            ),
            'TO_PAY': (
                Notification.NotificationType.ORDER_UPDATE,
                "Order Awaiting Payment",
                f"Your order #{order.order_number} is awaiting payment."
            ),
            'TO_SHIP': (
                Notification.NotificationType.ORDER_CONFIRMED,
                "Order Confirmed! 🛒",
                f"Farmer has confirmed your order #{order.order_number} for {prod_name}!"
            ),
            'HARVESTED': (
                Notification.NotificationType.ORDER_HARVESTED,
                "Produce Harvested! 🌾",
                f"Your fresh {prod_name} has been harvested!"
            ),
            'TO_RECEIVE': (
                Notification.NotificationType.ORDER_SHIPPED,
                "Order Shipped! 🚚",
                f"Your fresh {prod_name} from order #{order.order_number} has been shipped and is on the way!"
            ),
            'COMPLETED': (
                Notification.NotificationType.ORDER_DELIVERED,
                "Order Delivered! 📦",
                f"Your order #{order.order_number} has been delivered. Thank you for supporting local farmers!"
            ),
            'CANCELLED': (
                Notification.NotificationType.ORDER_CANCELLED,
                "Order Cancelled",
                f"Order #{order.order_number} has been cancelled."
            ),
        }

        config = status_mapping.get(new_status.upper())
        if not config:
            return None

        notif_type, title, body = config
        event_id = f"order_{order.id}_status_{new_status.upper()}"

        return cls.send_notification(
            recipient=buyer,
            title=title,
            message=body,
            notification_type=notif_type,
            data={
                'screen': 'order_details',
                'order_id': order.id,
                'order_number': order.order_number,
            },
            related_order=order,
            event_id=event_id,
        )

    @classmethod
    def notify_chat_message(cls, message, recipient, is_recipient_in_chat: bool = False):
        """
        Notifies recipient of a new chat message if they are not actively viewing the conversation.
        """
        if is_recipient_in_chat:
            logger.info(f'Recipient {recipient.email} is actively viewing chat. Push skipped.')
            return None

        sender = message.sender
        sender_name = sender.name or sender.email
        content_snippet = message.content[:60] if message.content else 'Sent an attachment'

        title = f"{sender_name}"
        body = f"New message: {content_snippet}"
        event_id = f"chat_msg_{message.id}"

        return cls.send_notification(
            recipient=recipient,
            title=title,
            message=body,
            notification_type=Notification.NotificationType.NEW_CHAT_MESSAGE,
            data={
                'screen': 'chat',
                'conversation_id': message.conversation_id,
                'message_id': message.id,
                'sender_id': sender.id,
                'sender_name': sender_name,
            },
            related_message=message,
            event_id=event_id,
        )

    @classmethod
    def notify_subscription_renewal(cls, subscription, days_left: int):
        """
        Sends subscription renewal reminder to seller.
        """
        user = subscription.user
        plan_name = subscription.plan_name or 'Pro Seller'

        if days_left == 1:
            title = "Subscription Renews Tomorrow! ⏳"
            body = f"Your {plan_name} subscription renews tomorrow."
        else:
            title = f"Subscription Renews in {days_left} Days"
            body = f"Your {plan_name} subscription renews in {days_left} days."

        date_str = subscription.end_date.strftime('%Y%m%d') if subscription.end_date else timezone.now().strftime('%Y%m%d')
        event_id = f"sub_renew_{subscription.id}_{days_left}d_{date_str}"

        return cls.send_notification(
            recipient=user,
            title=title,
            message=body,
            notification_type=Notification.NotificationType.SUBSCRIPTION_RENEWAL_REMINDER,
            data={
                'screen': 'subscription',
                'plan_id': subscription.plan_id,
            },
            event_id=event_id,
        )

    @classmethod
    def notify_subscription_expired(cls, subscription):
        """
        Sends subscription expiration notification.
        """
        user = subscription.user
        title = "Subscription Expired"
        body = f"Your {subscription.plan_name} subscription has expired. Upgrade to keep premium seller benefits."

        date_str = timezone.now().strftime('%Y%m%d')
        event_id = f"sub_expired_{subscription.id}_{date_str}"

        return cls.send_notification(
            recipient=user,
            title=title,
            message=body,
            notification_type=Notification.NotificationType.SUBSCRIPTION_EXPIRED,
            data={
                'screen': 'subscription',
                'plan_id': subscription.plan_id,
            },
            event_id=event_id,
        )


    @classmethod
    def notify_new_review(cls, review):
        """
        Notifies a seller that a buyer left a review for one of their orders.
        """
        seller_user = getattr(review.seller, 'user', None)
        if seller_user is None:
            return None

        stars = '⭐' * review.rating
        title = "New Buyer Review"
        body = f"You received a {review.rating}-star review from a buyer. {stars}"

        return cls.send_notification(
            recipient=seller_user,
            title=title,
            message=body,
            notification_type=Notification.NotificationType.NEW_REVIEW,
            data={
                'screen': 'seller_reviews',
                'review_id': review.id,
                'seller_id': review.seller_id,
                'order_id': review.order_id,
                'rating': review.rating,
            },
            related_order=review.order,
            event_id=f"review_{review.id}_created",
        )
