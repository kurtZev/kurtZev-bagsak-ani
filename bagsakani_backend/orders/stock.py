"""Giving an order's stock back to the farmer when it will not be sold."""
from decimal import Decimal

from django.db import transaction


def restock(order):
    """
    Returns every line to the pool it was taken from (option stock, pre-order
    quantity or stock). Once per order (Order.stock_returned). Call inside a
    transaction with the order row locked. Returns the products touched.
    """
    from farmtools.models import StockChange
    from farmtools.stock import log as stock_log
    from products.models import Product, ProductVariant

    from .models import Order

    if order.stock_returned:
        return []
    touched = []
    for item in order.items.all():
        if item.product_id is None:
            continue
        product = Product.objects.select_for_update().filter(pk=item.product_id).first()
        if product is None:
            continue
        if item.variant_id:
            variant = ProductVariant.objects.select_for_update().filter(pk=item.variant_id).first()
            if variant is not None:
                variant.stock = variant.stock + item.quantity
                variant.save(update_fields=['stock', 'updated_at'])
                stock_log(product, variant, item.quantity, StockChange.Reason.RETURNED, order=order)
        elif item.is_preorder and product.is_preorder:
            product.preorder_quantity = (product.preorder_quantity or Decimal('0')) + item.quantity
            product.save(update_fields=['preorder_quantity', 'updated_at'])
        else:
            product.quantity = product.quantity + item.quantity
            product.save(update_fields=['quantity', 'updated_at'])
            stock_log(product, None, item.quantity, StockChange.Reason.RETURNED, order=order)
        touched.append(product)
    Order.objects.filter(pk=order.pk).update(stock_returned=True)
    order.stock_returned = True
    return touched


def cancel(order, by, give_back=True):
    """Cancels an order (already locked by the caller) and gives the stock back."""
    from .models import Order

    with transaction.atomic():
        order.status = Order.Status.CANCELLED
        order.cancelled_by = by
        order.save(update_fields=['status', 'cancelled_by', 'updated_at'])
        if give_back:
            restock(order)
        from delivery_link import flow

        flow.log(order, 'cancelled', f'Order cancelled ({order.get_cancelled_by_display() or by}).')
        order_pk = order.pk
        # Its waiting deliveries end too (confirm first: nothing was riding yet).
        transaction.on_commit(lambda: flow.cancel_order_jobs(order_pk))
    return order
