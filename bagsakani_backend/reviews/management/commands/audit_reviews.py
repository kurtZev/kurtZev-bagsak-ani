"""
Read-only integrity report for buyer reviews.

    python manage.py audit_reviews            # human-readable report
    python manage.py audit_reviews --json     # machine-readable

Nothing is changed or deleted: every finding comes with a suggested safe
correction for a person to apply.
"""
import json

from django.core.management.base import BaseCommand
from django.db.models import Count

from orders.models import Order, OrderItem
from reviews.models import Review
from reviews.services import products_from_seller_in_order


def collect_findings():
    findings = []

    def add(kind, review_id, detail, suggestion):
        findings.append({
            'kind': kind, 'review_id': review_id,
            'detail': detail, 'suggestion': suggestion,
        })

    reviews = Review.objects.select_related('order', 'product').order_by('id')
    seller_ids_by_order = {}
    for item in OrderItem.objects.filter(
        order_id__in=reviews.values('order_id'), seller__isnull=False
    ).values('order_id', 'seller_id'):
        seller_ids_by_order.setdefault(item['order_id'], set()).add(item['seller_id'])

    for review in reviews:
        if review.product_id and review.product and review.product.seller_id != review.seller_id:
            add('product_seller_mismatch', review.id,
                f'product #{review.product_id} is owned by seller #{review.product.seller_id}, '
                f'review is recorded for seller #{review.seller_id}',
                'Clear review.product (keep the seller review); do not move it to the other seller.')

        if review.seller_id not in seller_ids_by_order.get(review.order_id, set()):
            add('seller_not_in_order', review.id,
                f'seller #{review.seller_id} sold nothing in order #{review.order_id}',
                'Check the order history manually before deciding whether to hide the review.')

        if review.buyer_id != review.order.user_id:
            add('buyer_not_order_owner', review.id,
                f'buyer #{review.buyer_id} did not place order #{review.order_id} '
                f'(placed by #{review.order.user_id})',
                'Hide pending investigation; the review was not written by the purchaser.')

        if review.order.status != Order.Status.COMPLETED:
            add('order_not_completed', review.id,
                f'order #{review.order_id} has status {review.order.status!r}',
                'Usually a later status change (e.g. refund); review manually.')

        if review.product_id is None:
            candidates = products_from_seller_in_order(review.order, review.seller_id)
            if len(candidates) == 1:
                add('product_link_missing', review.id,
                    f'order bought exactly one product (#{candidates[0]}) from this seller',
                    f'Safe to set review.product_id = {candidates[0]}.')
            else:
                add('shop_level_review', review.id,
                    f'{len(candidates)} candidate products from this seller in the order',
                    'Leave as a shop-level review (shown on the seller profile only).')

    duplicates = (
        Review.objects.values('order_id', 'seller_id')
        .annotate(n=Count('id')).filter(n__gt=1)
    )
    for row in duplicates:
        add('duplicate_review', None,
            f"order #{row['order_id']} / seller #{row['seller_id']} has {row['n']} reviews",
            'Keep the newest; confirm with the buyer before removing any.')

    return findings


class Command(BaseCommand):
    help = 'Report review records with broken or ambiguous product/seller/buyer links (read-only).'

    def add_arguments(self, parser):
        parser.add_argument('--json', action='store_true', help='Print the findings as JSON.')

    def handle(self, *args, **options):
        findings = collect_findings()
        total = Review.objects.count()
        if options['json']:
            self.stdout.write(json.dumps({'reviews_checked': total, 'findings': findings}, indent=2))
            return

        self.stdout.write(f'Reviews checked: {total}')
        if not findings:
            self.stdout.write(self.style.SUCCESS('No inconsistencies found.'))
            return
        by_kind = {}
        for f in findings:
            by_kind.setdefault(f['kind'], []).append(f)
        for kind, rows in by_kind.items():
            self.stdout.write(self.style.WARNING(f'\n{kind}: {len(rows)}'))
            for f in rows:
                self.stdout.write(f"  review #{f['review_id']}: {f['detail']}\n    -> {f['suggestion']}")
