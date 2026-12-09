"""Who may be matched / sell. One place, so switching to the producer gate is one line."""
from sellers.models import SellerProfile


def seller_can_be_matched(seller):
    # TODO(producers merge): return producers.services.can_sell(seller)
    return seller is not None and seller.status == SellerProfile.Status.APPROVED
