"""
Subscription refusals, answered with one consistent shape everywhere:

    HTTP 403
    {
        "error_code": "PRODUCT_LIMIT_REACHED",
        "detail": "<readable message>",
        "message": "<same>",
        ...context such as "limit", "used", "current_plan", "required_plan"
    }

Raise :class:`SubscriptionDenied` from any view, permission or serializer;
``config.exceptions.api_exception_handler`` renders it.
"""

from rest_framework import status
from rest_framework.exceptions import APIException

SUBSCRIPTION_REQUIRED = 'SUBSCRIPTION_REQUIRED'
SUBSCRIPTION_PENDING_APPROVAL = 'SUBSCRIPTION_PENDING_APPROVAL'
SUBSCRIPTION_EXPIRED = 'SUBSCRIPTION_EXPIRED'
FEATURE_NOT_AVAILABLE_ON_PLAN = 'FEATURE_NOT_AVAILABLE_ON_PLAN'
PRODUCT_LIMIT_REACHED = 'PRODUCT_LIMIT_REACHED'
AI_SCAN_LIMIT_REACHED = 'AI_SCAN_LIMIT_REACHED'
AI_SCAN_IN_PROGRESS = 'AI_SCAN_IN_PROGRESS'
LOCATION_LIMIT_REACHED = 'LOCATION_LIMIT_REACHED'
PROMOTION_LIMIT_REACHED = 'PROMOTION_LIMIT_REACHED'
FEATURED_LIMIT_REACHED = 'FEATURED_LIMIT_REACHED'
REPORT_DOWNLOAD_NOT_AVAILABLE = 'REPORT_DOWNLOAD_NOT_AVAILABLE'
SELLER_NOT_APPROVED = 'SELLER_NOT_APPROVED'

MESSAGES = {
    SUBSCRIPTION_REQUIRED: 'This feature needs a BagSakAni Pro or Premium subscription.',
    SUBSCRIPTION_PENDING_APPROVAL: 'Your subscription is awaiting admin approval.',
    SUBSCRIPTION_EXPIRED: 'Your subscription has expired. Renew it to use this feature again.',
    FEATURE_NOT_AVAILABLE_ON_PLAN: 'This feature is not included in your current plan.',
    PRODUCT_LIMIT_REACHED: 'You have reached the product limit of your plan.',
    AI_SCAN_LIMIT_REACHED: 'You have used all AI freshness scans included in your plan.',
    AI_SCAN_IN_PROGRESS: 'A freshness scan is still running. Please wait for it to finish.',
    LOCATION_LIMIT_REACHED: 'You have reached the maximum number of store locations.',
    PROMOTION_LIMIT_REACHED: 'You have used all product promotions for this period.',
    FEATURED_LIMIT_REACHED: 'You have used all featured placements for this period.',
    REPORT_DOWNLOAD_NOT_AVAILABLE: 'Downloadable sales reports are available on BagSakAni Premium.',
    SELLER_NOT_APPROVED: 'Only approved sellers can use this feature.',
}


class SubscriptionDenied(APIException):
    status_code = status.HTTP_403_FORBIDDEN
    default_code = SUBSCRIPTION_REQUIRED

    def __init__(self, error_code, message=None, http_status=None, **context):
        if http_status is not None:
            self.status_code = http_status
        self.error_code = error_code
        self.message = message or MESSAGES.get(error_code, MESSAGES[SUBSCRIPTION_REQUIRED])
        self.context = context
        super().__init__(detail=self.message, code=error_code)

    def payload(self):
        return {
            'error_code': self.error_code,
            'detail': self.message,
            'message': self.message,
            **self.context,
        }
