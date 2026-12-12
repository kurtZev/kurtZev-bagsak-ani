from decimal import Decimal
import logging
import re
from django.conf import settings
from django.db.models import Q, F
from django.utils import timezone
from rest_framework import generics, status
from rest_framework.decorators import api_view, permission_classes as perm_classes
from rest_framework.permissions import IsAuthenticated, AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from config.pagination import StandardResultsPagination

from ai_services.freshness_service import (
    FreshnessImageError,
    FreshnessMissingImageError,
    FreshnessProductUndetectedError,
    FreshnessServiceError,
)
from sellers.models import SellerProfile
from subscriptions import plans as plan_matrix
from subscriptions.entitlements import (
    ai_scan_usage,
    complete_ai_scan,
    get_entitlement,
    release_ai_scan,
    require_approved_seller,
    require_feature,
    reserve_ai_scan,
)
from subscriptions.models import AIScanUsage
from .models import Category, Product, ProductInteraction
from .serializers import CategorySerializer, ProductSerializer, ProductInteractionSerializer
from .services.listing import with_card_relations
from .services.promotions import with_placement_flags, with_placement_rank
from .services.visibility import browsable, is_publicly_listed, publicly_listed
from .permissions import IsAdminOrReadOnly, IsAdminOrApprovedSellerCreateOrReadOnly, IsProductSellerOrAdminOrReadOnly
from products.services.recommendation_engine import (
    rank_newsfeed_products,
    trigger_product_notification_async,
    trigger_bagsak_presyo_notification_async,
)
from products.services.freshness_verification import (
    DISCLAIMER,
    PhotoChangedDuringCheck,
    photo_fingerprint,
    result_payload,
    run_freshness_check,
    scan_photo,
    undetected_payload,
)

logger = logging.getLogger(__name__)
# Step-by-step scanner diagnostics; configured in settings.LOGGING.
scan_logger = logging.getLogger('products.freshness')


class CategoryListCreateView(generics.ListCreateAPIView):
    """
    GET /api/categories/ - List all active categories (or all categories if Admin).
    POST /api/categories/ - Create a new category (Admin, or an approved Seller
    adding a category while creating/editing a product).

    Always the complete list — including categories with no products yet — so
    it is never paginated.
    """
    serializer_class = CategorySerializer
    permission_classes = [IsAdminOrApprovedSellerCreateOrReadOnly]
    pagination_class = None
    throttle_scope = 'category_create'

    def get_queryset(self):
        user = self.request.user
        if user.is_authenticated and (user.is_staff or user.is_superuser or getattr(user, 'is_admin_user', False)):
            return Category.objects.all()
        return Category.objects.filter(is_active=True)


class CategoryDetailView(generics.RetrieveUpdateDestroyAPIView):
    """
    GET /api/categories/{id}/ - Retrieve a category.
    PUT /api/categories/{id}/ - Update a category (Admin only).
    PATCH /api/categories/{id}/ - Partial update a category (Admin only).
    DELETE /api/categories/{id}/ - Delete a category (Admin only).
    """
    queryset = Category.objects.all()
    serializer_class = CategorySerializer
    permission_classes = [IsAdminOrReadOnly]
    lookup_field = 'id'


class ProductListCreateView(generics.ListCreateAPIView):
    """
    GET /api/products/ - List products with search and filtering.
    POST /api/products/ - Create a product (Approved SELLER or ADMIN).

    Newsfeed mode: add ?feed=true&lat=<lat>&lon=<lon> for location-first ranked feed.
    Buyer coordinates must be provided by the Flutter app.
    """
    serializer_class = ProductSerializer
    permission_classes = [IsProductSellerOrAdminOrReadOnly]
    # Publishing notifies nearby buyers; the feed-ranked listing is the main
    # scraping target, so it is paginated and capped at max_page_size.
    pagination_class = StandardResultsPagination
    throttle_scope = 'product_create'
    read_throttle_scope = 'browse'

    def get_queryset(self):
        # Only listings within each seller's plan limit are public; over-limit
        # products are kept and restored automatically on upgrade.
        # Sold-out posts are not shown in any list (owner 2026-12-10); back when restocked.
        queryset = with_placement_flags(browsable(with_card_relations(Product.objects.all())))

        # Search parameter (?search=tomato)
        search = self.request.query_params.get('search')
        if search:
            search_term = search.strip()
            queryset = queryset.filter(
                Q(name__icontains=search_term) |
                Q(description__icontains=search_term) |
                Q(category__name__icontains=search_term) |
                Q(seller__shop_name__icontains=search_term)
            )

        # Filter by category (?category=1 or ?category_id=1)
        category_id = self.request.query_params.get('category') or self.request.query_params.get('category_id')
        if category_id:
            queryset = queryset.filter(category_id=category_id)

        # Filter by seller (?seller=1 or ?seller_id=1)
        seller_id = self.request.query_params.get('seller') or self.request.query_params.get('seller_id')
        if seller_id:
            queryset = queryset.filter(seller_id=seller_id)

        # Price filtering (?min_price=10&max_price=100)
        min_price = self.request.query_params.get('min_price')
        if min_price:
            try:
                queryset = queryset.filter(price__gte=Decimal(min_price))
            except Exception:
                pass

        max_price = self.request.query_params.get('max_price')
        if max_price:
            try:
                queryset = queryset.filter(price__lte=Decimal(max_price))
            except Exception:
                pass

        # Availability filter (?is_available=true/false)
        is_available = self.request.query_params.get('is_available')
        if is_available is not None:
            val = is_available.lower() in ('true', '1', 't')
            queryset = queryset.filter(is_available=val)

        # Municipality filter (?municipality=Barotac Nuevo or ?municipality=Passi City)
        municipality = self.request.query_params.get('municipality')
        if municipality:
            mun_str = municipality.strip()
            if mun_str.lower() not in ('all', 'all 4th district', ''):
                from config.district4_boundaries import normalize_municipality_name
                norm_mun = normalize_municipality_name(mun_str) or mun_str
                queryset = queryset.filter(Q(municipality__iexact=norm_mun) | Q(city__iexact=norm_mun))

        # Ordering (?ordering=price, -price, created_at, -created_at)
        # Only applied in non-feed mode
        is_feed = self.request.query_params.get('feed', '').lower() in ('true', '1')
        is_near_me = self.request.query_params.get('near_me', '').lower() in ('true', '1')
        if not is_feed and not is_near_me:
            ordering = self.request.query_params.get('ordering')
            valid_fields = ['price', '-price', 'created_at', '-created_at', 'name', '-name', 'quantity', '-quantity']
            if ordering in valid_fields:
                queryset = queryset.order_by(ordering)
            else:
                # Priority listing: featured, then promoted, then Pro/Premium
                # sellers, each newest first. An explicit sort always wins.
                queryset = with_placement_rank(queryset).order_by('placement_rank', '-created_at', '-id')

        return queryset

    def list(self, request, *args, **kwargs):
        """
        Override list to apply location-first newsfeed ranking when ?feed=true or ?near_me=true is requested.
        Buyer passes their lat/lon query params; backend never exposes these coordinates externally.
        """
        is_feed = request.query_params.get('feed', '').lower() in ('true', '1') or request.query_params.get('near_me', '').lower() in ('true', '1')

        if not is_feed:
            return super().list(request, *args, **kwargs)

        # Location-first smart feed mode
        buyer_lat = request.query_params.get('lat')
        buyer_lon = request.query_params.get('lon')

        try:
            b_lat = float(buyer_lat) if buyer_lat else None
            b_lon = float(buyer_lon) if buyer_lon else None
        except (ValueError, TypeError):
            b_lat = None
            b_lon = None

        queryset = self.get_queryset()
        products_list = list(queryset)

        # Run the two-stage ranking engine (Stage 1: Distance, Stage 2: Interest)
        buyer = request.user if request.user.is_authenticated else None
        ranked_results = rank_newsfeed_products(
            products_list=products_list,
            buyer_lat=b_lat,
            buyer_lon=b_lon,
            buyer=buyer,
        )

        # Annotate product instances with computed feed data for serializer
        annotated_products = []
        for item in ranked_results:
            prod = item['product']
            prod.annotated_distance_km = item['distance_km']
            prod.annotated_distance_tier = item['distance_tier']
            prod.annotated_relevance_label = item['relevance_label']
            annotated_products.append(prod)

        # Ranking is a Python pass over the whole match set -- distance tiers
        # and interest scores are not expressible as SQL ordering -- so the
        # rows are already in memory by this point. Paginating the ranked list
        # still bounds the expensive half: serializing each product with its
        # nested seller, category and bulk prices. `paginate_queryset` accepts
        # any sliceable sequence, so the ordering the engine produced is kept.
        page = self.paginate_queryset(annotated_products)
        if page is not None:
            serializer = self.get_serializer(page, many=True)
            return self.get_paginated_response(serializer.data)

        serializer = self.get_serializer(annotated_products, many=True)
        return Response(serializer.data)

    def perform_create(self, serializer):
        product = serializer.save()
        _announce_new_product(product)


def _announce_new_product(product):
    """
    Non-blocking buyer notifications after publishing. A listing marked as a
    new harvest sends the New Harvest Alert (with push) instead of the
    generic recommendation, so buyers are never told twice.
    """
    try:
        if product.is_new_harvest:
            trigger_new_harvest_alert_async(product.id)
        else:
            trigger_product_notification_async(product.id)
    except Exception as e:
        logger.warning(f"Failed to trigger notification processing for product {product.id}: {e}")


def trigger_new_harvest_alert_async(product_id):
    import sys
    import threading
    from django.db import connection
    from products.services.alerts import notify_new_harvest

    def _run():
        product = Product.objects.select_related('seller__user', 'category').get(pk=product_id)
        return notify_new_harvest(product)

    if 'test' in sys.argv:
        return _run()

    def _worker():
        try:
            _run()
        except Exception as e:
            logger.warning(f"New harvest alert failed for product {product_id}: {e}")
        finally:
            connection.close()

    threading.Thread(target=_worker, daemon=True, name=f'NewHarvestAlert-{product_id}').start()


class ProductDetailView(generics.RetrieveUpdateDestroyAPIView):
    """
    GET /api/products/{id}/ - Retrieve a product.
    PUT /api/products/{id}/ - Replace a product (Seller owner or Admin).
    PATCH /api/products/{id}/ - Partial update a product (Seller owner or Admin).
    DELETE /api/products/{id}/ - Delete a product (Seller owner or Admin).
    """
    queryset = Product.objects.select_related('seller', 'category', 'seller__user').all()
    serializer_class = ProductSerializer
    permission_classes = [IsProductSellerOrAdminOrReadOnly]
    lookup_field = 'id'
    throttle_scope = 'product_modify'

    def get_queryset(self):
        # Reads load every relation the card needs up front; writes keep the
        # plain queryset so the update path never sees a stale prefetch.
        if self.request.method in ('GET', 'HEAD'):
            return with_placement_flags(with_card_relations(Product.objects.all()))
        return super().get_queryset()

    def retrieve(self, request, *args, **kwargs):
        """Track product view for interest scoring (authenticated buyers)."""
        instance = self.get_object()
        user = request.user
        is_owner_or_admin = user.is_authenticated and (
            getattr(user, 'is_admin_user', False) or user == getattr(instance.seller, 'user', None)
        )
        if instance.is_available and not is_owner_or_admin and not is_publicly_listed(instance):
            # Hidden by the seller's plan limit: not public, but never deleted.
            return Response({'detail': 'Product not found.'}, status=status.HTTP_404_NOT_FOUND)
        # Persist an elapsed freshness verification; the serializer already
        # reports it as EXPIRED either way.
        instance.expire_ai_verification_if_due()
        # Serialize the product loaded above; super().retrieve() loaded it, and
        # its five related lists, a second time (six more round trips).
        response = Response(self.get_serializer(instance).data)
        # Record view interaction asynchronously if buyer is authenticated
        if request.user.is_authenticated and request.user != getattr(instance.seller, 'user', None):
            _log_interaction_async(
                user=request.user,
                interaction_type=ProductInteraction.InteractionType.VIEW,
                product=instance,
                category=instance.category,
                seller=instance.seller,
            )
            # Increment view count
            Product.objects.filter(pk=instance.pk).update(view_count=F('view_count') + 1)
        return response


class SellerMyProductsView(generics.ListCreateAPIView):
    """
    GET /api/products/mine/ - Returns only products owned by the authenticated seller.
    POST /api/products/mine/ - Creates a new product for the authenticated seller.

    Unlike the public product list, "mine" is never anonymous-accessible: GET
    must also require authentication (IsProductSellerOrAdminOrReadOnly alone
    treats GET as a public safe method, which would silently return an empty
    list -- instead of a 401 the client can react to -- for a seller whose
    access token merely expired).
    """
    serializer_class = ProductSerializer
    permission_classes = [IsAuthenticated, IsProductSellerOrAdminOrReadOnly]
    pagination_class = StandardResultsPagination
    throttle_scope = 'product_create'

    def get_queryset(self):
        user = self.request.user
        if not hasattr(user, 'seller_profile'):
            return Product.objects.none()
        return with_placement_flags(
            with_card_relations(Product.objects.filter(seller=user.seller_profile))
        ).order_by('-created_at')

    def perform_create(self, serializer):
        product = serializer.save()
        _announce_new_product(product)


class ProductSearchLogView(APIView):
    """
    POST /api/products/search-log/
    Records buyer search query for interest scoring.
    Body: { "query": "string", "category_id": optional int }
    """
    permission_classes = [IsAuthenticated]

    def post(self, request):
        query = request.data.get('query', '').strip()
        category_id = request.data.get('category_id')
        if not query:
            return Response({'detail': 'Query is required.'}, status=status.HTTP_400_BAD_REQUEST)
        category = None
        if category_id:
            try:
                category = Category.objects.get(id=category_id)
            except Category.DoesNotExist:
                pass
        ProductInteraction.objects.create(
            user=request.user,
            interaction_type=ProductInteraction.InteractionType.SEARCH,
            category=category,
            search_query=query,
        )
        return Response({'status': 'ok'})


class ProductFavoriteView(APIView):
    """
    POST /api/products/{id}/favorite/ - Toggle favorite/unfavorite for a product.
    """
    permission_classes = [IsAuthenticated]

    def post(self, request, id):
        try:
            product = Product.objects.get(id=id)
        except Product.DoesNotExist:
            return Response({'detail': 'Product not found.'}, status=status.HTTP_404_NOT_FOUND)

        existing = ProductInteraction.objects.filter(
            user=request.user,
            product=product,
            interaction_type=ProductInteraction.InteractionType.FAVORITE,
        ).first()

        if existing:
            existing.delete()
            return Response({'status': 'unfavorited', 'is_favorite': False})
        else:
            ProductInteraction.objects.create(
                user=request.user,
                product=product,
                category=product.category,
                seller=product.seller,
                interaction_type=ProductInteraction.InteractionType.FAVORITE,
            )
            return Response({'status': 'favorited', 'is_favorite': True})


class ProductFavoriteListView(generics.ListAPIView):
    """
    GET /api/products/favorites/ - List buyer's favorited products.
    """
    serializer_class = ProductSerializer
    permission_classes = [IsAuthenticated]
    pagination_class = StandardResultsPagination

    def get_queryset(self):
        fav_product_ids = ProductInteraction.objects.filter(
            user=self.request.user,
            interaction_type=ProductInteraction.InteractionType.FAVORITE,
            product__isnull=False,
        ).values_list('product_id', flat=True)
        return with_placement_flags(publicly_listed(
            with_card_relations(Product.objects.filter(id__in=fav_product_ids))
        ))
 
 
class ServiceAreaListView(APIView):
    """
    GET /api/products/service-area/
    Returns official 4th Congressional District of Iloilo municipalities,
    centers, and bounding boxes for frontend location pickers and filters.
    """
    permission_classes = [AllowAny]

    def get(self, request):
        from config.district4_boundaries import get_supported_municipalities, ILOILO_4TH_DISTRICT_NAMES
        return Response({
            'district': '4th Congressional District of Iloilo',
            'province': 'Iloilo',
            'supported_municipalities': ILOILO_4TH_DISTRICT_NAMES,
            'details': get_supported_municipalities(),
        })


# ==============================================================================
# Private helper
# ==============================================================================

def _log_interaction_async(user, interaction_type, product=None, category=None, seller=None, search_query=''):
    """Non-blocking interaction log via daemon thread."""
    import threading

    def _do_log():
        try:
            ProductInteraction.objects.create(
                user=user,
                product=product,
                category=category,
                seller=seller,
                interaction_type=interaction_type,
                search_query=search_query,
            )
        except Exception as e:
            logger.warning(f"ProductInteraction log failed: {e}")
        finally:
            # Hand the thread's connection back to the pool (settings DB_POOL);
            # a finished thread never returns it on its own.
            from django.db import connection
            connection.close()

    threading.Thread(target=_do_log, daemon=True).start()


# ==============================================================================
# Bagsak Presyo Views
# ==============================================================================

class ActivateBagsakPresyoView(APIView):
    """
    POST /api/products/{id}/activate-bagsak-presyo/

    Activates the Bagsak Presyo offer for a product owned by the requesting seller.

    Body (all optional if already saved on product, required on first activation):
      - bagsak_price      (Decimal, required)  — discounted offer price
      - original_price    (Decimal, optional)  — defaults to product.price
      - bagsak_quantity   (Decimal, optional)  — surplus quantity available
      - bagsak_reason     (str, optional)      — reason text (default: Overflowing Supply)
      - bagsak_expires_at (ISO datetime, opt.) — auto-expiry datetime (UTC)

    On activation:
    - Sets is_bagsak_presyo = True, bagsak_is_active = True
    - Auto-calculates bagsak_discount_percentage
    - Records bagsak_started_at = now
    - Triggers progressive async Bagsak Presyo notifications to nearby buyers
    """
    permission_classes = [IsAuthenticated]
    # Every activation can push a notification to nearby buyers.
    throttle_scope = 'bagsak_presyo'

    def post(self, request, id):
        from agreements.services import require_seller_agreement
        require_seller_agreement(request.user)
        try:
            product = Product.objects.select_related('seller').get(id=id)
        except Product.DoesNotExist:
            return Response({'detail': 'Product not found.'}, status=status.HTTP_404_NOT_FOUND)

        # Only the owning seller may activate
        if not (hasattr(request.user, 'seller_profile') and product.seller == request.user.seller_profile):
            return Response(
                {'detail': 'You do not own this product.'},
                status=status.HTTP_403_FORBIDDEN
            )

        data = request.data
        bagsak_price_raw = data.get('bagsak_price')
        original_price_raw = data.get('original_price')
        bagsak_quantity_raw = data.get('bagsak_quantity')
        bagsak_reason = data.get('bagsak_reason', product.bagsak_reason or 'Overflowing Supply')
        bagsak_expires_at = data.get('bagsak_expires_at', None)

        if bagsak_price_raw is None:
            return Response(
                {'bagsak_price': 'Bagsak Presyo price is required.'},
                status=status.HTTP_400_BAD_REQUEST
            )

        try:
            bagsak_price = Decimal(str(bagsak_price_raw))
        except Exception:
            return Response({'bagsak_price': 'Invalid price value.'}, status=status.HTTP_400_BAD_REQUEST)

        orig_price = product.price
        if original_price_raw is not None:
            try:
                orig_price = Decimal(str(original_price_raw))
            except Exception:
                return Response({'original_price': 'Invalid original price value.'}, status=status.HTTP_400_BAD_REQUEST)

        if bagsak_price <= Decimal('0'):
            return Response(
                {'bagsak_price': 'Bagsak Presyo price must be greater than zero.'},
                status=status.HTTP_400_BAD_REQUEST
            )
        if bagsak_price >= orig_price:
            return Response(
                {'bagsak_price': f'Bagsak Presyo price must be lower than the original price (₱{orig_price}).'},
                status=status.HTTP_400_BAD_REQUEST
            )

        from prices.areas import for_product
        from prices.services import check_listing_price

        ceiling = (check_listing_price(product.commodity, bagsak_price, product.unit, area=for_product(product))
                   if product.commodity_id else {})
        if ceiling.get('ceiling_exceeded'):
            return Response({'bagsak_price': ceiling['ceiling_message']}, status=status.HTTP_400_BAD_REQUEST)

        from .price_history import record as record_prices, snapshot as price_snapshot

        prices_before = price_snapshot(product)
        discount_pct = round(((orig_price - bagsak_price) / orig_price) * Decimal('100'), 2)

        # Update product fields
        product.is_bagsak_presyo = True
        product.bagsak_is_active = True
        product.original_price = orig_price
        product.bagsak_price = bagsak_price
        product.bagsak_discount_percentage = discount_pct
        product.bagsak_reason = bagsak_reason
        product.bagsak_started_at = timezone.now()

        if bagsak_quantity_raw is not None:
            try:
                product.bagsak_quantity = Decimal(str(bagsak_quantity_raw))
            except Exception:
                return Response({'bagsak_quantity': 'Invalid quantity value.'}, status=status.HTTP_400_BAD_REQUEST)

        if bagsak_expires_at:
            from django.utils.dateparse import parse_datetime
            expires_dt = parse_datetime(str(bagsak_expires_at))
            if expires_dt is None:
                return Response(
                    {'bagsak_expires_at': 'Invalid datetime format. Use ISO 8601 (e.g. 2026-09-06T14:00:00Z).'},
                    status=status.HTTP_400_BAD_REQUEST
                )
            if expires_dt <= timezone.now():
                return Response(
                    {'bagsak_expires_at': 'Offer expiration must be a future datetime.'},
                    status=status.HTTP_400_BAD_REQUEST
                )
            product.bagsak_expires_at = expires_dt

        product.save()
        record_prices(product, prices_before, price_snapshot(product), user=request.user)

        # Trigger progressive buyer notifications async (non-blocking)
        re_notify = bool(data.get('re_notify', False))
        try:
            trigger_bagsak_presyo_notification_async(product.id, re_notify=re_notify)
        except Exception as e:
            logger.warning(f"Bagsak Presyo notification trigger failed for product {product.id}: {e}")

        return Response(
            ProductSerializer(product, context={'request': request}).data,
            status=status.HTTP_200_OK
        )


class EndBagsakPresyoView(APIView):
    """
    POST /api/products/{id}/end-bagsak-presyo/

    Deactivates the Bagsak Presyo offer for a product owned by the requesting seller.
    Clears bagsak_is_active and resets the offer fields.
    The product continues to be available at its original price.
    """
    permission_classes = [IsAuthenticated]
    throttle_scope = 'product_modify'

    def post(self, request, id):
        try:
            product = Product.objects.select_related('seller').get(id=id)
        except Product.DoesNotExist:
            return Response({'detail': 'Product not found.'}, status=status.HTTP_404_NOT_FOUND)

        if not (hasattr(request.user, 'seller_profile') and product.seller == request.user.seller_profile):
            return Response(
                {'detail': 'You do not own this product.'},
                status=status.HTTP_403_FORBIDDEN
            )

        if not product.bagsak_is_active:
            return Response(
                {'detail': 'No active Bagsak Presyo offer to end.'},
                status=status.HTTP_400_BAD_REQUEST
            )

        product.bagsak_is_active = False
        product.bagsak_expires_at = timezone.now()  # Mark as ended now
        product.save(update_fields=['bagsak_is_active', 'bagsak_expires_at'])

        logger.info(f"Seller {request.user.id} ended Bagsak Presyo for product {product.id}.")

        return Response(
            ProductSerializer(product, context={'request': request}).data,
            status=status.HTTP_200_OK
        )


# ==============================================================================
# AI Visual Freshness Assessment
# ==============================================================================

def _scan_allowance(user):
    """What the app shows next to the scanner, e.g. "AI Freshness Scan: 0 remaining"."""
    ent = get_entitlement(user)
    usage = ai_scan_usage(user, ent)
    return {
        'plan': ent.plan_id,
        'limit': usage['limit'],
        'used': usage['used'],
        'remaining': usage['remaining'],
        'bonus': usage['bonus'],
        'period': usage['period'],
        'period_label': usage['period_label'],
        'period_end': usage['period_end'].isoformat() if usage['period_end'] else None,
    }


_SCAN_KEY_RE = re.compile(r'^[A-Za-z0-9_-]{8,64}$')


def _scan_request_key(request):
    """
    The client's idempotency key for this scan (``Idempotency-Key`` header or
    ``scan_request_id`` field). A retry with the same key never charges twice.
    Anything malformed is ignored, as for older apps that send none.
    """
    key = request.headers.get('Idempotency-Key') or request.data.get('scan_request_id') or ''
    key = str(key).strip()
    return key if _SCAN_KEY_RE.match(key) else ''


def _replayed_scan(request, usage):
    """The stored response of a scan already completed under this key, or None."""
    if usage.status != AIScanUsage.Status.COMPLETED or not usage.response_payload:
        return None
    scan_logger.info('Freshness scan replayed: user=%s usage=%s (not charged again).', request.user.id, usage.id)
    return Response(
        {**usage.response_payload, 'replayed': True, 'scan_allowance': _scan_allowance(request.user)},
        status=status.HTTP_200_OK,
    )


def _assessment_extras(assessment):
    """Extra AI observations. Harvest timing is only ever labelled an AI estimate."""
    estimated = getattr(assessment, 'estimated_harvest', '') or ''
    return {
        'quality_concerns': list(getattr(assessment, 'quality_concerns', []) or []),
        'ai_estimated_harvest': estimated or None,
        'ai_estimated_harvest_label': 'AI Estimated' if estimated else None,
    }


def _freshness_error_status(exc):
    return getattr(exc, 'http_status', status.HTTP_503_SERVICE_UNAVAILABLE)


def _freshness_error_body(exc):
    """Safe structured failure. Product undetected carries the empty AI result."""
    body = {'success': False, 'error_code': exc.code, 'message': exc.user_message}
    if exc.details:
        body['details'] = exc.details
    if isinstance(exc, FreshnessProductUndetectedError):
        body.update(undetected_payload())
    return body


def _log_scan_failure(kind, user, exc, usage=None):
    expected = isinstance(exc, (FreshnessImageError, FreshnessProductUndetectedError))
    log = scan_logger.info if expected else scan_logger.warning
    log('Freshness %s not completed: user=%s code=%s http=%s usage=%s (not charged).',
        kind, user.id, exc.code, _freshness_error_status(exc), getattr(usage, 'id', None))


def _ai_freshness_off():
    """Owner 2026-12-09: the AI freshness check is switched off (settings.AI_FRESHNESS_ENABLED)."""
    from django.conf import settings as dj

    if getattr(dj, 'AI_FRESHNESS_ENABLED', False):
        return None
    return Response({'code': 'AI_FRESHNESS_OFF',
                     'detail': 'The photo freshness check is turned off for now. '
                               'Add the harvest date so buyers know how fresh it is.'},
                    status=status.HTTP_503_SERVICE_UNAVAILABLE)


class ProductFreshnessScanView(APIView):
    """
    POST /api/products/freshness-scan/   (multipart: image)

    Scans the photo a seller has selected on Add Product, before the product
    exists. Same Gemini service, same Django rules and the same plan
    allowance as the saved-product check; the product itself is not changed.

    Every analysis is charged to the account's AI scan allowance (Free 5 a
    month, Trial 30, Pro 30 a month, Premium 150 per 3-month term) *before*
    Gemini is called; a request that fails without a result, or a photo the AI
    finds unusable, is not charged. A retry with the same idempotency key
    gets the first result back without a second charge.

    A FRESH result returns a signed ``scan_token`` bound to this seller and to
    these exact photo bytes. Sending it as ``freshness_scan_token`` when
    creating the product with the same cover photo applies the verification.
    """
    permission_classes = [IsAuthenticated]
    # Shares the per-seller budget of the saved-product check: both are paid Gemini calls.
    throttle_scope = 'freshness_check'

    def post(self, request):
        off = _ai_freshness_off()
        if off is not None:
            return off

        def failure(exc, usage=None):
            _log_scan_failure('scan', request.user, exc, usage)
            return Response(
                {**_freshness_error_body(exc), 'scan_allowance': _scan_allowance(request.user)},
                status=_freshness_error_status(exc),
            )

        upload = request.FILES.get('image')
        scan_logger.info('Freshness scan request: user=%s upload_bytes=%s',
                         request.user.id, getattr(upload, 'size', None))

        # Plan checks first, so a refused seller learns why before anything else.
        require_approved_seller(request.user)
        require_feature(request.user, plan_matrix.AI_FRESHNESS)

        if upload is None:
            return failure(FreshnessMissingImageError(
                'Please add a product photo first before scanning freshness.'))

        max_bytes = settings.FRESHNESS_MAX_IMAGE_MB * 1024 * 1024
        if upload.size and upload.size > max_bytes:
            return failure(FreshnessImageError(
                f'The product photo is too large. Please use a photo under {settings.FRESHNESS_MAX_IMAGE_MB}MB.'))

        image_bytes = upload.read(max_bytes + 1)
        request_key = _scan_request_key(request)
        if request_key:
            # Bound to these photo bytes, so a reused key never replays the
            # result of a different photo.
            request_key = f'{request_key[:40]}:{photo_fingerprint(image_bytes)[:16]}'

        # Charges one scan, or refuses with AI_SCAN_LIMIT_REACHED.
        usage = reserve_ai_scan(request.user, AIScanUsage.Kind.PHOTO_SCAN, request_key=request_key)
        replay = _replayed_scan(request, usage)
        if replay is not None:
            return replay
        scan_logger.info('Scan reserved: user=%s usage=%s', request.user.id, usage.id)
        try:
            assessment, decision, token = scan_photo(image_bytes, request.user)
        except FreshnessServiceError as exc:
            # Invalid photo, product undetected or an AI failure: not a
            # completed assessment, so it is not charged.
            release_ai_scan(usage)
            return failure(exc, usage)
        except Exception:
            release_ai_scan(usage)
            scan_logger.exception('Freshness scan crashed: user=%s usage=%s', request.user.id, usage.id)
            raise

        is_invalid = decision.status == Product.FreshnessStatus.INVALID_IMAGE
        body = {
            'success': not is_invalid,
            'freshness_status': decision.status,
            # Nothing is verified until the product is published with this photo.
            'ai_verified': False,
            'ai_verification_active': False,
            'freshness_score': None if is_invalid else assessment.freshness_score,
            'ai_confidence': None if is_invalid else assessment.confidence,
            'detected_product': assessment.detected_product,
            'visible_indicators': assessment.visible_indicators,
            'image_quality': assessment.image_quality.value,
            **_assessment_extras(assessment),
            **result_payload(assessment, decision),
            'disclaimer': DISCLAIMER,
            'scan_token': token,
            'scan_id': usage.id,
            'charged': not is_invalid,
        }
        complete_ai_scan(usage, assessment, decision.status, response=body)
        body['scan_allowance'] = _scan_allowance(request.user)
        scan_logger.info(
            'Freshness scan completed: user=%s usage=%s product="%s" AI=%s score=%s conf=%s -> %s (%s)',
            request.user.id, usage.id, assessment.detected_product, assessment.status.value,
            assessment.freshness_score, assessment.confidence, decision.status, body['freshness_result'],
        )
        return Response(body, status=status.HTTP_200_OK)


class ProductFreshnessCheckView(APIView):
    """
    POST /api/products/{id}/freshness-check/

    Runs the AI visual freshness assessment on the product's *saved* cover
    photo. Only the owning, approved seller may request it, and each analysis
    is charged to their plan's AI scan allowance before Gemini is called.

    The request body is ignored: the photo is read from storage server-side
    and every verification value (status, verified flag, score, confidence,
    timestamps) is computed and stored by Django. A client cannot submit or
    override any of them.
    """
    permission_classes = [IsAuthenticated]
    # Each request is a paid Gemini call.
    throttle_scope = 'freshness_check'

    def post(self, request, id):
        off = _ai_freshness_off()
        if off is not None:
            return off
        try:
            product = Product.objects.select_related('seller', 'category').get(id=id)
        except Product.DoesNotExist:
            return Response({'detail': 'Product not found.'}, status=status.HTTP_404_NOT_FOUND)

        seller_profile = getattr(request.user, 'seller_profile', None)
        if seller_profile is None or product.seller_id != seller_profile.id:
            return Response({'detail': 'You do not own this product.'}, status=status.HTTP_403_FORBIDDEN)
        require_approved_seller(request.user)
        require_feature(request.user, plan_matrix.AI_FRESHNESS)

        product.expire_ai_verification_if_due()

        def failure(body, http_status):
            # The product's stored state is untouched by a failed check.
            return Response({
                **body,
                'freshness_status': product.effective_freshness_status,
                'ai_verified': product.is_ai_verification_active,
                'ai_verification_active': product.is_ai_verification_active,
                'scan_allowance': _scan_allowance(request.user),
            }, status=http_status)

        def service_failure(exc, usage=None):
            _log_scan_failure('check', request.user, exc, usage)
            return failure(_freshness_error_body(exc), _freshness_error_status(exc))

        scan_logger.info('Freshness check request: user=%s product=%s', request.user.id, product.id)

        # A product with no photo is refused before anything is charged.
        if not product.current_ai_image_reference():
            return service_failure(FreshnessMissingImageError())

        request_key = _scan_request_key(request)
        if request_key:
            request_key = f'{request_key[:40]}:p{product.id}'
        usage = reserve_ai_scan(
            request.user, AIScanUsage.Kind.PRODUCT_CHECK, product=product, request_key=request_key,
        )
        replay = _replayed_scan(request, usage)
        if replay is not None:
            return replay
        scan_logger.info('Scan reserved: user=%s usage=%s', request.user.id, usage.id)
        try:
            saved, assessment, decision = run_freshness_check(product)
        except PhotoChangedDuringCheck:
            release_ai_scan(usage)
            scan_logger.info('Freshness check for product %s abandoned: photo changed.', product.id)
            return failure({
                'success': False,
                'error_code': 'PHOTO_CHANGED',
                'message': 'The product photo changed during the assessment. Please try again.',
            }, status.HTTP_409_CONFLICT)
        except FreshnessServiceError as exc:
            # Nothing was saved to the product, and nothing is charged.
            release_ai_scan(usage)
            return service_failure(exc, usage)
        except Exception:
            release_ai_scan(usage)
            scan_logger.exception('Freshness check crashed: user=%s usage=%s', request.user.id, usage.id)
            raise
        scan_logger.info(
            'Freshness check completed: product=%s user=%s usage=%s detected="%s" AI=%s score=%s conf=%s -> %s',
            saved.id, request.user.id, usage.id, assessment.detected_product, assessment.status.value,
            assessment.freshness_score, assessment.confidence, decision.status,
        )

        is_invalid = decision.status == Product.FreshnessStatus.INVALID_IMAGE
        body = {
            'success': not is_invalid,
            'freshness_status': saved.effective_freshness_status,
            'ai_verified': saved.is_ai_verification_active,
            'ai_verification_active': saved.is_ai_verification_active,
            'freshness_score': saved.freshness_score,
            'ai_confidence': saved.ai_confidence,
            'ai_verified_at': saved.ai_verified_at,
            'ai_verification_expires_at': saved.ai_verification_expires_at,
            'detected_product': assessment.detected_product,
            'visible_indicators': assessment.visible_indicators,
            'image_quality': assessment.image_quality.value,
            **_assessment_extras(assessment),
            **result_payload(assessment, decision),
            'disclaimer': DISCLAIMER,
            'scan_id': usage.id,
            'charged': not is_invalid,
            'product': ProductSerializer(saved, context={'request': request}).data,
        }
        if is_invalid:
            for key in ('freshness_score', 'ai_confidence', 'ai_verified_at', 'ai_verification_expires_at'):
                body.pop(key)
        complete_ai_scan(usage, assessment, decision.status, response=body)
        body['scan_allowance'] = _scan_allowance(request.user)
        return Response(body, status=status.HTTP_200_OK)


class BagsakPresyoListView(generics.ListAPIView):
    """
    GET /api/products/bagsak-presyo/

    Returns all currently active Bagsak Presyo products within the 4th District of Iloilo,
    sorted by distance from the requesting buyer (NEAREST FIRST).

    Expiry and sold-out checking is done per product.
    """
    serializer_class = ProductSerializer
    permission_classes = [AllowAny]
    read_throttle_scope = 'browse'

    def get_queryset(self):
        from django.utils import timezone as tz
        now = tz.now()
        qs = with_placement_flags(browsable(Product.objects.filter(
            is_bagsak_presyo=True,
            bagsak_is_active=True,
        )).exclude(
            bagsak_expires_at__lte=now
        )).order_by('-bagsak_started_at')

        # Check and auto-deactivate expired/sold-out products on read
        live_ids = []
        for p in qs:
            if p.is_bagsak_currently_active:
                live_ids.append(p.id)
            else:
                p.check_and_update_bagsak_status()

        return with_card_relations(qs.filter(id__in=live_ids))

    def list(self, request, *args, **kwargs):
        queryset = self.get_queryset()
        from products.services.recommendation_engine import rank_newsfeed_products
        buyer = request.user if request.user.is_authenticated else None
        ranked = rank_newsfeed_products(list(queryset), buyer=buyer)

        # Annotate queryset items with distance/tier from ranking
        annotated = []
        for item in ranked:
            prod = item['product']
            prod.annotated_distance_km = item['distance_km']
            prod.annotated_distance_tier = item['distance_tier']
            prod.annotated_relevance_label = item['relevance_label']
            annotated.append(prod)

        serializer = self.get_serializer(annotated, many=True)
        return Response(serializer.data)


# ==============================================================================
# Pro placements: Promote & Feature
# ==============================================================================

class _OwnedProductMixin:
    def owned_product(self, request, id):
        from django.shortcuts import get_object_or_404

        product = get_object_or_404(Product.objects.select_related('seller__user'), id=id)
        profile = getattr(request.user, 'seller_profile', None)
        if profile is None or product.seller_id != profile.id:
            from rest_framework.exceptions import PermissionDenied
            raise PermissionDenied('You do not own this product.')
        return product


class ProductPlacementView(_OwnedProductMixin, APIView):
    """
    POST   /api/products/{id}/promote/   start a 7-day promotion (Pro/Premium)
    DELETE /api/products/{id}/promote/   end it early
    POST   /api/products/{id}/feature/   start a 7-day featured placement
    DELETE /api/products/{id}/feature/   end it early

    Credits per 30-day cycle: Pro 1 promotion + 1 featured, Premium 3 + 3.
    Refused with SUBSCRIPTION_REQUIRED / SUBSCRIPTION_PENDING_APPROVAL /
    SUBSCRIPTION_EXPIRED, or PROMOTION_LIMIT_REACHED / FEATURED_LIMIT_REACHED.
    """
    permission_classes = [IsAuthenticated]
    throttle_scope = 'subscription_credit'
    kind = None

    def _response(self, request, product, placement=None, created=False):
        from subscriptions.entitlements import credit_usage

        product = with_placement_flags(Product.objects.filter(pk=product.pk)).first()
        return Response({
            'product_id': product.id,
            'kind': self.kind,
            'started': created,
            'starts_at': placement.starts_at if placement else None,
            'ends_at': placement.ends_at if placement else None,
            'credits': credit_usage(request.user, self.kind),
            'product': ProductSerializer(product, context={'request': request}).data,
        }, status=status.HTTP_201_CREATED if created else status.HTTP_200_OK)

    def post(self, request, id):
        from agreements.services import require_seller_agreement
        from products.services.promotions import start_placement

        require_seller_agreement(request.user)
        product = self.owned_product(request, id)
        placement, created = start_placement(request.user, product, self.kind)
        return self._response(request, product, placement, created)

    def delete(self, request, id):
        from products.services.promotions import stop_placement

        product = self.owned_product(request, id)
        stop_placement(request.user, product, self.kind)
        return self._response(request, product)


class FeaturedProductListView(generics.ListAPIView):
    """
    GET /api/products/featured/?lat=&lon=
    The home screen's Featured section: products with a running featured
    placement whose seller still holds an active Pro/Premium plan, nearest
    first when the buyer's location is known.
    """
    serializer_class = ProductSerializer
    permission_classes = [AllowAny]
    pagination_class = None
    read_throttle_scope = 'browse'

    def list(self, request, *args, **kwargs):
        from products.models import ProductPromotion

        now = timezone.now()
        featured_ids = ProductPromotion.objects.filter(
            kind=ProductPromotion.Kind.FEATURED, cancelled_at__isnull=True,
            starts_at__lte=now, ends_at__gt=now,
        ).values('product_id')
        queryset = with_placement_flags(browsable(
            with_card_relations(Product.objects.filter(id__in=featured_ids))
        )).filter(is_priority_seller=True, has_featured_window=True)

        try:
            lat = float(request.query_params.get('lat')) if request.query_params.get('lat') else None
            lon = float(request.query_params.get('lon')) if request.query_params.get('lon') else None
        except (TypeError, ValueError):
            lat = lon = None
        buyer = request.user if request.user.is_authenticated else None
        ranked = rank_newsfeed_products(list(queryset[:50]), buyer_lat=lat, buyer_lon=lon, buyer=buyer)
        products = []
        for item in ranked:
            prod = item['product']
            prod.annotated_distance_km = item['distance_km']
            prod.annotated_distance_tier = item['distance_tier']
            prod.annotated_relevance_label = item['relevance_label']
            products.append(prod)
        return Response(self.get_serializer(products, many=True).data)


# ==============================================================================
# Pro: Scheduled Bagsak Presyo sale
# ==============================================================================

class ScheduledSaleListCreateView(APIView):
    """
    GET  /api/products/scheduled-sales/      the seller's sales (any plan may read)
    POST /api/products/scheduled-sales/      schedule a sale (Pro/Premium)
         {"product_ids": [1, 2], "sale_price": "80.00" | "discount_percent": 20,
          "starts_at": ISO, "ends_at": ISO}
    """
    permission_classes = [IsAuthenticated]
    throttle_scope = 'bagsak_presyo'

    def get(self, request):
        from products.models import ScheduledSale
        from products.serializers import ScheduledSaleSerializer

        profile = getattr(request.user, 'seller_profile', None)
        sales = ScheduledSale.objects.none() if profile is None else (
            ScheduledSale.objects.filter(seller=profile).select_related('product').order_by('-starts_at')
        )
        return Response(ScheduledSaleSerializer(sales, many=True).data)

    def post(self, request):
        from products.serializers import ScheduledSaleCreateSerializer, ScheduledSaleSerializer
        from products.services.alerts import notify_sale_scheduled

        seller = require_approved_seller(request.user)
        from agreements.services import require_seller_agreement
        require_seller_agreement(request.user)
        require_feature(request.user, plan_matrix.SCHEDULED_SALE)

        serializer = ScheduledSaleCreateSerializer(data=request.data, context={'request': request, 'seller': seller})
        serializer.is_valid(raise_exception=True)
        sales = serializer.save()
        for sale in sales:
            try:
                notify_sale_scheduled(sale)
            except Exception as e:  # pragma: no cover - never block scheduling
                logger.warning(f'Scheduled sale notification failed for sale {sale.id}: {e}')
        return Response(ScheduledSaleSerializer(sales, many=True).data, status=status.HTTP_201_CREATED)


class ScheduledSaleCancelView(APIView):
    """DELETE /api/products/scheduled-sales/{id}/ — cancels a sale (kept for history)."""
    permission_classes = [IsAuthenticated]
    throttle_scope = 'product_modify'

    def delete(self, request, id):
        from django.shortcuts import get_object_or_404
        from products.models import ScheduledSale
        from products.serializers import ScheduledSaleSerializer

        sale = get_object_or_404(ScheduledSale, id=id, seller__user=request.user)
        if sale.status != ScheduledSale.Status.CANCELLED:
            sale.status = ScheduledSale.Status.CANCELLED
            sale.save(update_fields=['status'])
        return Response(ScheduledSaleSerializer(sale).data)


# ==============================================================================
# AI freshness scan history and allowance
# ==============================================================================

class FreshnessScanHistoryView(APIView):
    """
    GET /api/products/freshness-scans/
    The account's AI scan allowance and its saved analyses. Results are kept
    whatever the current plan is.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request):
        scans = AIScanUsage.objects.filter(
            user=request.user, status=AIScanUsage.Status.COMPLETED,
        ).select_related('product')[:100]
        return Response({
            'scan_allowance': _scan_allowance(request.user),
            'results': [
                {
                    'id': scan.id,
                    'kind': scan.kind,
                    'plan': scan.plan_id,
                    'product_id': scan.product_id,
                    'product_name': scan.product.name if scan.product else None,
                    'freshness_status': scan.freshness_status,
                    'freshness_score': scan.freshness_score,
                    'confidence': scan.confidence,
                    'detected_product': scan.detected_product,
                    'visible_indicators': scan.visible_indicators,
                    'quality_concerns': scan.quality_concerns,
                    'ai_estimated_harvest': scan.ai_estimated_harvest or None,
                    'ai_estimated_harvest_label': 'AI Estimated' if scan.ai_estimated_harvest else None,
                    'created_at': scan.created_at,
                }
                for scan in scans
            ],
        })


class ProductPriceHistoryView(APIView):
    """GET /api/products/<id>/price-history/ : every price change (the farmer who owns it, or staff)."""
    permission_classes = [IsAuthenticated]

    def get(self, request, id):
        from .price_history import rows_json

        product = Product.objects.select_related('seller').filter(id=id).first()
        own = product is not None and getattr(request.user, 'seller_profile', None) == product.seller
        if product is None or not (own or request.user.is_staff):
            return Response({'detail': 'Not found.'}, status=status.HTTP_404_NOT_FOUND)
        return Response({'product_id': product.pk, 'changes': rows_json(product)})
