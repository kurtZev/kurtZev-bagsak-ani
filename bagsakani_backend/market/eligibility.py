"""Who may be matched / sell. One place, so switching to the producer gate is one line."""
from sellers.models import SellerProfile


def seller_can_be_matched(seller):
    # The producer verification (RSBSA/FishR via the MAO, or provisional)
    # drives SellerProfile.status, so APPROVED already means "may sell".
    return seller is not None and seller.status == SellerProfile.Status.APPROVED
