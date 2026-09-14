from decimal import Decimal
import logging
from django.conf import settings
from django.db.models import Q, F
from django.utils import timezone
from rest_framework import generics, status
from rest_framework.decorators import api_view, permission_classes as perm_classes
from rest_framework.permissions import IsAuthenticated, AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from ai_services.freshness_service import (
    FreshnessImageError,
    FreshnessMissingImageError,
    FreshnessServiceError,
)
from sellers.models import SellerProfile
from subscriptions.services import PREMIUM_REQUIRED_MESSAGE, user_has_active_premium_subscription
from .models import Category, Product, ProductInteraction
from .serializers import CategorySerializer, ProductSerializer, ProductInteractionSerializer
from .permissions import IsAdminOrReadOnly, IsAdminOrApprovedSellerCreateOrReadOnly, IsProductSellerOrAdminOrReadOnly
from products.services.recommendation_engine import (
    rank_newsfeed_products,
    trigger_product_notification_async,
    trigger_bagsak_presyo_notification_async,
)
from products.services.freshness_verification import (
    DISCLAIMER,
    MESSAGES,
    PhotoChangedDuringCheck,
    run_freshness_check,
    scan_photo,
)

logger = logging.getLogger(__name__)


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
    # Publishing notifies nearby buyers; the unpaginated (and feed-ranked)
    # listing is the main scraping target.
    throttle_scope = 'product_create'
    read_throttle_scope = 'browse'

    def get_queryset(self):
        queryset = Product.objects.select_related('seller', 'category', 'seller__user').filter(is_available=True)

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
                norm_mun = normalize_municipality_name(mun_str)
                queryset = queryset.filter(Q(municipality__iexact=norm_mun) | Q(city__iexact=norm_mun))

        # Ordering (?ordering=price, -price, created_at, -created_at)
        # Only applied in non-feed mode
        is_feed = self.request.query_params.get('feed', '').lower() in ('true', '1')
        is_near_me = self.request.query_params.get('near_me', '').lower() in ('true', '1')
        if not is_feed and not is_near_me:
            ordering = self.request.query_params.get('ordering')
            if ordering:
                valid_fields = ['price', '-price', 'created_at', '-created_at', 'name', '-name', 'quantity', '-quantity']
                if ordering in valid_fields:
                    queryset = queryset.order_by(ordering)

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

        serializer = self.get_serializer(annotated_products, many=True)
        return Response(serializer.data)

    def perform_create(self, serializer):
        product = serializer.save()
        # Trigger background notification processing after product is published
        # Non-blocking: product publishing remains fast
        try:
            trigger_product_notification_async(product.id)
        except Exception as e:
            logger.warning(f"Failed to trigger notification processing for product {product.id}: {e}")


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

    def retrieve(self, request, *args, **kwargs):
        """Track product view for interest scoring (authenticated buyers)."""
        instance = self.get_object()
        # Persist an elapsed freshness verification; the serializer already
        # reports it as EXPIRED either way.
        instance.expire_ai_verification_if_due()
        response = super().retrieve(request, *args, **kwargs)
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
    throttle_scope = 'product_create'

    def get_queryset(self):
        user = self.request.user
        if not hasattr(user, 'seller_profile'):
            return Product.objects.none()
        return Product.objects.filter(seller=user.seller_profile).select_related('category').order_by('-created_at')

    def perform_create(self, serializer):
        product = serializer.save()
        try:
            trigger_product_notification_async(product.id)
        except Exception as e:
            logger.warning(f"Failed to trigger notification processing for seller product {product.id}: {e}")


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

    def get_queryset(self):
        fav_product_ids = ProductInteraction.objects.filter(
            user=self.request.user,
            interaction_type=ProductInteraction.InteractionType.FAVORITE,
            product__isnull=False,
        ).values_list('product_id', flat=True)
        return Product.objects.filter(id__in=fav_product_ids, is_available=True).select_related('seller', 'category')
 
 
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

def _freshness_access_denied(user):
    """
    Response refusing the assessment, or None when ``user`` may run it: an
    approved seller with an admin-approved, active Premium plan. Pending,
    rejected, expired and Pro-only plans are refused before any (paid) Gemini
    call is made.
    """
    seller_profile = getattr(user, 'seller_profile', None)
    if seller_profile is None or seller_profile.status != SellerProfile.Status.APPROVED:
        return Response(
            {'detail': 'Only approved sellers can request a freshness assessment.'},
            status=status.HTTP_403_FORBIDDEN,
        )
    if not user_has_active_premium_subscription(user):
        return Response(
            {
                'success': False,
                'error_code': 'PREMIUM_REQUIRED',
                'detail': PREMIUM_REQUIRED_MESSAGE,
                'message': PREMIUM_REQUIRED_MESSAGE,
            },
            status=status.HTTP_403_FORBIDDEN,
        )
    return None


def _freshness_error_status(exc):
    if isinstance(exc, FreshnessImageError):
        return status.HTTP_400_BAD_REQUEST
    return {
        'AI_RATE_LIMITED': status.HTTP_429_TOO_MANY_REQUESTS,
        'AI_TIMEOUT': status.HTTP_504_GATEWAY_TIMEOUT,
        'AI_INVALID_RESPONSE': status.HTTP_502_BAD_GATEWAY,
    }.get(exc.code, status.HTTP_503_SERVICE_UNAVAILABLE)


class ProductFreshnessScanView(APIView):
    """
    POST /api/products/freshness-scan/   (multipart: image)

    Scans the photo a seller has selected on Add Product, before the product
    exists. Same Gemini service, same Django rules and the same Premium gate as
    the saved-product check, but nothing is stored and nothing is verified.

    A FRESH result returns a signed ``scan_token`` bound to this seller and to
    these exact photo bytes. Sending it as ``freshness_scan_token`` when
    creating the product with the same cover photo applies the verification.
    """
    permission_classes = [IsAuthenticated]
    # Shares the per-seller budget of the saved-product check: both are paid Gemini calls.
    throttle_scope = 'freshness_check'

    def post(self, request):
        denied = _freshness_access_denied(request.user)
        if denied is not None:
            return denied

        def failure(exc):
            return Response(
                {'success': False, 'error_code': exc.code, 'message': exc.user_message},
                status=_freshness_error_status(exc),
            )

        upload = request.FILES.get('image')
        if upload is None:
            return failure(FreshnessMissingImageError(
                'Please add a product photo first before scanning freshness.'))

        max_bytes = settings.FRESHNESS_MAX_IMAGE_MB * 1024 * 1024
        if upload.size and upload.size > max_bytes:
            return failure(FreshnessImageError(
                f'The product photo is too large. Please use a photo under {settings.FRESHNESS_MAX_IMAGE_MB}MB.'))

        try:
            image_bytes = upload.read(max_bytes + 1)
            assessment, decision, token = scan_photo(image_bytes, request.user)
        except FreshnessServiceError as exc:
            return failure(exc)

        logger.info(
            'Freshness scan (unsaved photo) by user %s: AI=%s score=%s conf=%s -> %s',
            request.user.id, assessment.status.value, assessment.freshness_score,
            assessment.confidence, decision.status,
        )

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
            'message': MESSAGES[decision.status],
            'disclaimer': DISCLAIMER,
            'scan_token': token,
        }
        return Response(body, status=status.HTTP_200_OK)


class ProductFreshnessCheckView(APIView):
    """
    POST /api/products/{id}/freshness-check/

    Runs the AI visual freshness assessment on the product's *saved* cover
    photo. Only the owning, approved seller holding an admin-approved, active
    Premium subscription may request it.

    The request body is ignored: the photo is read from storage server-side
    and every verification value (status, verified flag, score, confidence,
    timestamps) is computed and stored by Django. A client cannot submit or
    override any of them.
    """
    permission_classes = [IsAuthenticated]
    # Each request is a paid Gemini call.
    throttle_scope = 'freshness_check'

    def post(self, request, id):
        try:
            product = Product.objects.select_related('seller', 'category').get(id=id)
        except Product.DoesNotExist:
            return Response({'detail': 'Product not found.'}, status=status.HTTP_404_NOT_FOUND)

        seller_profile = getattr(request.user, 'seller_profile', None)
        if seller_profile is None or product.seller_id != seller_profile.id:
            return Response({'detail': 'You do not own this product.'}, status=status.HTTP_403_FORBIDDEN)
        denied = _freshness_access_denied(request.user)
        if denied is not None:
            return denied

        product.expire_ai_verification_if_due()

        def failure(error_code, message, http_status):
            return Response({
                'success': False,
                'error_code': error_code,
                'freshness_status': product.effective_freshness_status,
                'ai_verified': product.is_ai_verification_active,
                'ai_verification_active': product.is_ai_verification_active,
                'message': message,
            }, status=http_status)

        try:
            saved, assessment, decision = run_freshness_check(product)
        except PhotoChangedDuringCheck:
            return failure(
                'PHOTO_CHANGED',
                'The product photo changed during the assessment. Please try again.',
                status.HTTP_409_CONFLICT,
            )
        except FreshnessServiceError as exc:
            return failure(exc.code, exc.user_message, _freshness_error_status(exc))

        logger.info(
            'Freshness check for product %s by user %s: AI=%s score=%s conf=%s -> %s',
            saved.id, request.user.id, assessment.status.value, assessment.freshness_score,
            assessment.confidence, decision.status,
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
            'message': MESSAGES[decision.status],
            'disclaimer': DISCLAIMER,
            'product': ProductSerializer(saved, context={'request': request}).data,
        }
        if is_invalid:
            for key in ('freshness_score', 'ai_confidence', 'ai_verified_at', 'ai_verification_expires_at'):
                body.pop(key)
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
        qs = Product.objects.filter(
            is_available=True,
            is_bagsak_presyo=True,
            bagsak_is_active=True,
        ).exclude(
            bagsak_expires_at__lte=now
        ).select_related('seller', 'category').order_by('-bagsak_started_at')

        # Check and auto-deactivate expired/sold-out products on read
        live_ids = []
        for p in qs:
            if p.is_bagsak_currently_active:
                live_ids.append(p.id)
            else:
                p.check_and_update_bagsak_status()

        return qs.filter(id__in=live_ids)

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
