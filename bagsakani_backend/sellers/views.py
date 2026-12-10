from rest_framework import generics, status, permissions
from rest_framework.views import APIView
from rest_framework.response import Response
from rest_framework.parsers import MultiPartParser, FormParser, JSONParser
from django.shortcuts import get_object_or_404

from accounts.permissions import IsAdminRole
from config.geo import InvalidCoordinates, clean_coordinate_pair, straight_line_distance_km
from accounts import follows
from .models import SellerProfile
from .services import follower_count, is_following, with_follower_counts
from .serializers import (
    SellerProfileSerializer,
    SellerPublicSerializer,
    SellerRegistrationSerializer,
    SellerRejectionSerializer,
    SellerLocationSerializer,
    NearbyStoreSerializer,
)


class SellerRegisterView(generics.CreateAPIView):
    """
    POST /api/sellers/apply/ or /api/sellers/register/
    Allows an authenticated BUYER to apply for a seller account with 2-tier verification and photo upload.
    """
    serializer_class = SellerRegistrationSerializer
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser, JSONParser]
    throttle_scope = 'seller_application'

    def create(self, request, *args, **kwargs):
        serializer = self.get_serializer(data=request.data, context={'request': request})
        serializer.is_valid(raise_exception=True)
        seller_profile = serializer.save()
        user = request.user
        return Response(
            {
                "status": "success",
                "message": "Seller registration submitted successfully! Your application is pending verification by an administrator.",
                "is_seller": False,
                "current_mode": "buyer",
                "seller": SellerProfileSerializer(seller_profile, context={'request': request}).data,
                "user": {
                    "id": user.id,
                    "name": user.name,
                    "email": user.email,
                    "phone": user.phone or '',
                    "role": user.role,
                    "is_buyer": user.is_buyer,
                    "is_seller": user.is_seller,
                    "has_seller_profile": True,
                    "seller_status": seller_profile.status,
                }
            },
            status=status.HTTP_201_CREATED
        )


class SellerApplicationStatusView(APIView):
    """
    GET /api/sellers/application-status/
    Returns the current seller application status for the logged-in user.
    """
    permission_classes = [permissions.IsAuthenticated]

    def get(self, request):
        profile = SellerProfile.objects.filter(user=request.user).first()
        if not profile:
            return Response(
                {
                    "has_applied": False,
                    "status": "NONE",
                    "message": "No seller application found.",
                },
                status=status.HTTP_200_OK
            )

        return Response(
            {
                "has_applied": True,
                "status": profile.status,
                "is_approved": profile.is_approved,
                "is_pending": profile.is_pending,
                "is_rejected": profile.is_rejected,
                "rejection_reason": profile.rejection_reason,
                "seller_type": profile.seller_type,
                "seller_type_display": profile.get_seller_type_display(),
                "shop_name": profile.shop_name,
                "created_at": profile.created_at,
                "seller": SellerProfileSerializer(profile, context={'request': request}).data,
            },
            status=status.HTTP_200_OK
        )


class SellerListView(generics.ListAPIView):
    """
    GET /api/sellers/
    Public listing of all APPROVED seller shops.
    """
    serializer_class = SellerPublicSerializer
    permission_classes = [permissions.AllowAny]
    read_throttle_scope = 'browse'

    def get_queryset(self):
        # Follower counts are annotated in SQL so a list of shops never costs a
        # COUNT per shop.
        queryset = with_follower_counts(
            SellerProfile.objects
            .filter(status=SellerProfile.Status.APPROVED)
            .select_related('user', 'user__subscription')
        )
        search = self.request.query_params.get('search')
        if search:
            queryset = queryset.filter(shop_name__icontains=search.strip())
        return queryset

    def list(self, request, *args, **kwargs):
        # Ratings, verified sales and follower figures for the whole page in a
        # few grouped queries; each shop used to cost three more of its own.
        from products.services.listing import preload_seller_stats

        queryset = self.filter_queryset(self.get_queryset())
        page = self.paginate_queryset(queryset)
        shops = list(page if page is not None else queryset)
        context = self.get_serializer_context()
        preload_seller_stats(context, shops)
        serializer = self.get_serializer_class()(shops, many=True, context=context)
        if page is not None:
            return self.get_paginated_response(serializer.data)
        return Response(serializer.data)


class SellerDetailView(generics.RetrieveAPIView):
    """
    GET /api/sellers/{id}/
    Public view of a specific APPROVED seller shop.
    """
    queryset = SellerProfile.objects.all()
    serializer_class = SellerPublicSerializer
    permission_classes = [permissions.AllowAny]
    lookup_field = 'id'

    def get_queryset(self):
        user = self.request.user
        base = with_follower_counts(SellerProfile.objects.select_related('user'))
        if user.is_authenticated and (user.is_staff or user.is_superuser or getattr(user, 'is_admin_user', False)):
            return base
        if user.is_authenticated:
            return base.filter(models_q_filter(user))
        return base.filter(status=SellerProfile.Status.APPROVED)


def models_q_filter(user):
    from django.db.models import Q
    return Q(status=SellerProfile.Status.APPROVED) | Q(user=user)


class SellerProductsView(APIView):
    """
    GET /api/sellers/{id}/products/
    Returns products for a given seller shop.
    """
    permission_classes = [permissions.AllowAny]

    def get(self, request, id):
        from products.serializers import ProductSerializer
        seller = get_object_or_404(
            with_follower_counts(SellerProfile.objects.select_related('user')),
            id=id,
            status=SellerProfile.Status.APPROVED,
        )
        from products.services.listing import with_card_relations
        from products.services.promotions import with_placement_flags
        from products.services.visibility import browsable

        # Listings beyond the seller's current plan limit stay hidden (not deleted);
        # sold-out posts too, until restocked.
        products = list(with_placement_flags(browsable(with_card_relations(seller.products.all()))))
        serializer = ProductSerializer(products, many=True, context={'request': request})
        return Response(
            {
                "seller_id": seller.id,
                "shop_name": seller.shop_name,
                "products": serializer.data,
                "count": len(products),
            },
            status=status.HTTP_200_OK
        )


class NearbyStoresView(APIView):
    """
    GET /api/sellers/nearby/?latitude=&longitude=&radius=&search=&category=&limit=

    Stores and farms near the buyer, nearest first.

    Only approved shops that have actually pinned a location are returned, so a
    seller who has not added a store simply does not appear — their products
    and orders keep working exactly as before.

    Filtering happens server-side: with coordinates the buyer only ever
    downloads shops inside `radius` km, never the whole seller table.

    Open to every signed-in buyer, and every approved seller's pinned shop is
    listed whatever their plan — a seller's primary shop location is a basic
    marketplace feature, not a paid one. (Premium's *additional* locations stay
    gated; see NearbyStoreSerializer.get_additional_locations.)
    """
    permission_classes = [permissions.IsAuthenticated]
    # Loads every listed shop and its products, then measures distances in
    # Python -- the most expensive read in the API.
    read_throttle_scope = 'nearby_stores'

    # Buyers pick from 1 / 5 / 10 / 25 km, or "All"; 10 km is the default so a
    # single radius is never baked into the rest of the app.
    DEFAULT_RADIUS_KM = 10.0
    MAX_RADIUS_KM = 500.0
    DEFAULT_LIMIT = 100
    MAX_LIMIT = 300

    def get(self, request):
        params = request.query_params

        try:
            latitude, longitude = clean_coordinate_pair(
                params.get('latitude'), params.get('longitude')
            )
        except InvalidCoordinates as error:
            return Response(
                {'detail': str(error)},
                status=status.HTTP_400_BAD_REQUEST,
            )

        radius_km, radius_error = self._parse_radius(params.get('radius'))
        if radius_error:
            return Response({'detail': radius_error}, status=status.HTTP_400_BAD_REQUEST)

        limit = self._parse_limit(params.get('limit'))

        # Only approved shops with a valid saved pin — a seller without a shop
        # location never gets a marker. Done in SQL to avoid a query per shop;
        # the subscription is joined for the per-shop Pro/Premium extras.
        queryset = with_follower_counts(
            SellerProfile.objects.filter(
                status=SellerProfile.Status.APPROVED,
                # A deactivated (banned / closed) account is never public.
                user__is_active=True,
                latitude__isnull=False,
                longitude__isnull=False,
            ).select_related('user', 'user__subscription')
        )

        from django.db.models import Prefetch, Q
        from products.models import Product

        # An account that is also a seller still sees its own shop here, so a
        # pin saved in Seller Mode is visibly live on the buyer map. The
        # serializer flags it (`is_own_store`); it is managed from Seller Mode.

        from products.services.visibility import browsable

        available_products = browsable(Product.objects.all())

        search = (params.get('search') or '').strip()
        if search:
            # Product matches go through a subquery rather than a join, so a
            # shop with many matching products is still returned once and its
            # follower count is not multiplied.
            matching_product_sellers = available_products.filter(
                Q(name__icontains=search) | Q(category__name__icontains=search)
            ).values('seller_id')
            queryset = queryset.filter(
                Q(shop_name__icontains=search)
                | Q(owner_name__icontains=search)
                | Q(user__name__icontains=search)
                | Q(produce_type__icontains=search)
                | Q(description__icontains=search)
                | Q(address__icontains=search)
                | Q(barangay__icontains=search)
                | Q(id__in=matching_product_sellers)
            )

        category = (params.get('category') or '').strip()
        if category:
            category_sellers = available_products.filter(
                category__name__iexact=category
            ).values('seller_id')
            queryset = queryset.filter(
                Q(produce_type__iexact=category) | Q(id__in=category_sellers)
            )

        # One query for every listed shop's products, used for the category
        # chips and product counts on the map.
        queryset = queryset.prefetch_related(
            Prefetch(
                'products',
                queryset=available_products.select_related('category'),
                to_attr='available_products',
            )
        )

        stores = list(queryset)

        if latitude is not None and longitude is not None:
            stores = self._annotate_and_filter_by_distance(
                stores, latitude, longitude, radius_km
            )
        else:
            # Without buyer coordinates there is nothing to measure from, so
            # the map simply shows shops alphabetically.
            stores.sort(key=lambda store: store.shop_name.lower())

        truncated = len(stores) > limit
        stores = stores[:limit]

        from reviews.services import rating_summaries

        # One grouped query for every listed shop's rating, filling the cache
        # SellerRatingMixin reads — otherwise each shop costs its own query.
        serializer = NearbyStoreSerializer(
            stores,
            many=True,
            context={
                'request': request,
                '_seller_rating_cache': rating_summaries(s.pk for s in stores),
            },
        )
        return Response(
            {
                'count': len(stores),
                'radius_km': radius_km,
                'has_buyer_location': latitude is not None,
                'truncated': truncated,
                'results': serializer.data,
            },
            status=status.HTTP_200_OK,
        )

    def _parse_radius(self, raw):
        """Returns (radius_km or None for "All", error message or None)."""
        if raw is None or str(raw).strip() == '':
            return self.DEFAULT_RADIUS_KM, None

        value = str(raw).strip().lower()
        if value in ('all', 'any', '0'):
            return None, None

        try:
            radius = float(value)
        except (TypeError, ValueError):
            return None, 'radius must be a number of kilometres, or "all".'

        if radius <= 0:
            return None, None
        return min(radius, self.MAX_RADIUS_KM), None

    def _parse_limit(self, raw):
        try:
            limit = int(raw)
        except (TypeError, ValueError):
            return self.DEFAULT_LIMIT
        return max(1, min(limit, self.MAX_LIMIT))

    @staticmethod
    def _annotate_and_filter_by_distance(stores, latitude, longitude, radius_km):
        """Attaches a straight-line distance and drops anything out of range."""
        nearby = []
        for store in stores:
            distance = straight_line_distance_km(
                latitude, longitude, store.latitude, store.longitude
            )
            if distance is None:
                continue
            if radius_km is not None and distance > radius_km:
                continue
            store.annotated_distance_km = distance
            nearby.append(store)

        nearby.sort(key=lambda store: store.annotated_distance_km)
        return nearby


class SellerLocationView(APIView):
    """
    GET /api/sellers/{id}/location/
        Public farm location for an approved shop, so buyers can view it on a
        map from the product / shop screen. Only the shop name, address and
        coordinates are returned — never the seller's private details.

    PUT /api/sellers/{id}/location/
        Lets the owning seller (or an administrator) save the farm pin, on any
        plan. Nobody else may write another shop's location.
    """
    permission_classes = [permissions.AllowAny]
    throttle_scope = 'store_location'

    def _visible_seller(self, request, id):
        """An approved shop, or the requester's own profile at any status."""
        seller = get_object_or_404(SellerProfile, id=id)
        if seller.status == SellerProfile.Status.APPROVED:
            return seller

        user = request.user
        if user.is_authenticated and (
            seller.user_id == user.id or getattr(user, 'is_admin_user', False)
        ):
            return seller

        return None

    def get(self, request, id):
        seller = self._visible_seller(request, id)
        if seller is None:
            return Response(
                {"detail": "Shop location not found."},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(
            SellerLocationSerializer(seller, context={'request': request}).data,
            status=status.HTTP_200_OK,
        )

    def put(self, request, id):
        if not request.user.is_authenticated:
            return Response(
                {"detail": "Authentication credentials were not provided."},
                status=status.HTTP_401_UNAUTHORIZED,
            )

        seller = get_object_or_404(SellerProfile, id=id)
        is_admin = getattr(request.user, 'is_admin_user', False)
        if seller.user_id != request.user.id and not is_admin:
            return Response(
                {"detail": "You can only update your own farm location."},
                status=status.HTTP_403_FORBIDDEN,
            )

        serializer = SellerLocationSerializer(
            seller,
            data=request.data,
            partial=True,
            context={'request': request},
        )
        serializer.is_valid(raise_exception=True)
        serializer.save()

        return Response(
            {
                "message": "Farm location saved.",
                "location": serializer.data,
            },
            status=status.HTTP_200_OK,
        )


class MySellerProfileView(generics.RetrieveUpdateAPIView):
    """
    GET /api/sellers/me/
    PATCH /api/sellers/me/
    Allows an authenticated seller to view/update their own seller profile.

    This is also the "My Store" save endpoint: store name, description,
    address, coordinates, category, contact number, opening hours and the shop
    photo all live on the seller profile, so no separate store record exists.
    """
    serializer_class = SellerProfileSerializer
    permission_classes = [permissions.IsAuthenticated]
    parser_classes = [MultiPartParser, FormParser, JSONParser]
    throttle_scope = 'profile_update'

    # Pro store customization: banner, opening hours / days and delivery
    # capacity. Everything else on the profile — shop name, bio, phone, photo,
    # address, the shop map pin and the basic delivery on/off switch — stays
    # editable on every plan.
    STORE_CUSTOMIZATION_FIELDS = (
        'banner_image', 'opening_time', 'closing_time', 'operating_days',
        'delivery_max_orders_per_day', 'delivery_notes',
    )

    def get_object(self):
        return get_object_or_404(
            with_follower_counts(SellerProfile.objects.select_related('user')),
            user=self.request.user,
        )

    def update(self, request, *args, **kwargs):
        """
        Refuses Pro-only writes on the server for sellers without the store
        customization feature, while the rest of the profile stays editable.
        """
        from subscriptions import plans
        from subscriptions.entitlements import require_feature

        if not getattr(request.user, 'is_admin_user', False):
            if any(field in request.data for field in self.STORE_CUSTOMIZATION_FIELDS):
                require_feature(request.user, plans.STORE_CUSTOMIZATION)

        return super().update(request, *args, **kwargs)


class SellerFollowView(APIView):
    """
    POST   /api/sellers/{id}/follow/   — follow this shop
    DELETE /api/sellers/{id}/follow/   — unfollow this shop

    Following a shop is following the account that owns it, through the same
    accounts.follows service as /api/users/{id}/follow/ — one relationship,
    one notification. Both verbs answer with the shop's authoritative figures,
    so the app can reconcile its optimistic update against the server:

        {"seller_id": 12, "user_id": 40, "followers_count": 3, "is_following": true}

    Following is idempotent: a repeated POST leaves the count unchanged, and
    unfollowing a shop the viewer never followed is not an error. A seller can
    never follow their own shop.
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'follow'

    def _followable_seller(self, id):
        """Only approved shops of active accounts can be followed — the same
        shops buyers browse."""
        return get_object_or_404(
            SellerProfile.objects.select_related('user'),
            id=id,
            status=SellerProfile.Status.APPROVED,
            user__is_active=True,
        )

    def _state(self, seller, request):
        return {
            "seller_id": seller.id,
            "user_id": seller.user_id,
            "followers_count": follower_count(seller),
            "is_following": is_following(request.user, seller),
        }

    def post(self, request, id):
        seller = self._followable_seller(id)

        if seller.user_id == request.user.id:
            return Response(
                {"detail": "You cannot follow your own shop.", "error_code": "CANNOT_FOLLOW_SELF"},
                status=status.HTTP_403_FORBIDDEN,
            )

        follows.follow(request.user, seller.user)
        return Response(self._state(seller, request), status=status.HTTP_200_OK)

    def delete(self, request, id):
        seller = self._followable_seller(id)
        follows.unfollow(request.user, seller.user)
        return Response(self._state(seller, request), status=status.HTTP_200_OK)


# ==========================================
# ADMIN SELLER MANAGEMENT ENDPOINTS
# ==========================================

class AdminSellerApplicationsListView(generics.ListAPIView):
    """
    GET /api/sellers/applications/ or /api/admin/sellers/applications/
    Allows administrators to view seller applications.
    """
    serializer_class = SellerProfileSerializer
    permission_classes = [IsAdminRole]

    def get_queryset(self):
        queryset = SellerProfile.objects.all().select_related('user')
        status_param = self.request.query_params.get('status')
        if status_param:
            queryset = queryset.filter(status=status_param.upper())
        return queryset


class AdminApproveSellerView(APIView):
    """
    POST /api/sellers/{id}/approve/ or /api/admin/sellers/{id}/approve/
    Allows an administrator to approve a seller application.
    Promotes user role to SELLER and sets SellerProfile status to APPROVED.
    """
    permission_classes = [IsAdminRole]

    def post(self, request, id):
        seller_profile = get_object_or_404(SellerProfile, id=id)

        if seller_profile.status == SellerProfile.Status.APPROVED:
            return Response(
                {"message": "Seller is already approved.", "seller": SellerProfileSerializer(seller_profile).data},
                status=status.HTTP_200_OK
            )

        # For a farmer this is the admin acting as the backup producer
        # reviewer; it is recorded in the producer verification history.
        from producers.services import record_admin_seller_approval
        record_admin_seller_approval(seller_profile, request.user)
        seller_profile.approve()

        return Response(
            {
                "message": "Seller application approved successfully. User upgraded to SELLER role.",
                "seller": SellerProfileSerializer(seller_profile).data
            },
            status=status.HTTP_200_OK
        )


class AdminRejectSellerView(APIView):
    """
    POST /api/sellers/{id}/reject/ or /api/admin/sellers/{id}/reject/
    Allows an administrator to reject a seller application.
    """
    permission_classes = [IsAdminRole]

    def post(self, request, id):
        seller_profile = get_object_or_404(SellerProfile, id=id)

        serializer = SellerRejectionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        reason = serializer.validated_data.get('reason', '')

        from producers.services import record_admin_seller_rejection
        record_admin_seller_rejection(seller_profile, request.user, reason)
        seller_profile.reject(reason=reason)

        return Response(
            {
                "message": "Seller application rejected.",
                "seller": SellerProfileSerializer(seller_profile).data
            },
            status=status.HTTP_200_OK
        )


# ==========================================
# PREMIUM: MULTIPLE STORE LOCATIONS
# ==========================================

class MySellerLocationsView(APIView):
    """
    GET  /api/sellers/me/locations/   the seller's additional locations (any plan
                                      may read — data is kept after a downgrade)
    POST /api/sellers/me/locations/   add one (Premium, at most 10)
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'store_location'

    def get(self, request):
        from subscriptions.entitlements import get_entitlement
        from .serializers import SellerExtraLocationSerializer

        profile = get_object_or_404(SellerProfile, user=request.user)
        ent = get_entitlement(request.user)
        return Response({
            'limit': ent.config['max_locations'],
            'used': profile.locations.count(),
            'can_manage': ent.has('multiple_locations'),
            'results': SellerExtraLocationSerializer(profile.locations.all(), many=True).data,
        })

    def post(self, request):
        from subscriptions.entitlements import check_location_limit, require_approved_seller
        from django.db import transaction
        from subscriptions.models import SellerSubscription
        from .serializers import SellerExtraLocationSerializer

        profile = require_approved_seller(request.user)
        with transaction.atomic():
            # Serialise adds so two parallel requests cannot both take slot 10.
            SellerSubscription.objects.select_for_update().filter(user=request.user).first()
            check_location_limit(request.user, profile)
            serializer = SellerExtraLocationSerializer(data=request.data)
            serializer.is_valid(raise_exception=True)
            location = serializer.save(seller=profile)
        return Response(SellerExtraLocationSerializer(location).data, status=status.HTTP_201_CREATED)


class MySellerLocationDetailView(APIView):
    """
    PATCH  /api/sellers/me/locations/{id}/   edit (Premium)
    DELETE /api/sellers/me/locations/{id}/   remove (always allowed — it is the seller's own data)
    """
    permission_classes = [permissions.IsAuthenticated]
    throttle_scope = 'store_location'

    def _location(self, request, id):
        from .models import SellerLocation

        return get_object_or_404(SellerLocation, id=id, seller__user=request.user)

    def patch(self, request, id):
        from subscriptions.entitlements import require_feature
        from .serializers import SellerExtraLocationSerializer

        location = self._location(request, id)
        require_feature(request.user, 'multiple_locations')
        serializer = SellerExtraLocationSerializer(location, data=request.data, partial=True)
        serializer.is_valid(raise_exception=True)
        serializer.save()
        return Response(serializer.data)

    def delete(self, request, id):
        self._location(request, id).delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class SellerPublicLocationsView(APIView):
    """GET /api/sellers/{id}/locations/ — public while the seller holds Premium."""
    permission_classes = [permissions.AllowAny]

    def get(self, request, id):
        from products.services.pricing import seller_has_paid_feature
        from .pickup import contact_visible
        from .serializers import SellerExtraLocationPublicSerializer

        seller = get_object_or_404(SellerProfile.objects.select_related('user'), id=id, status=SellerProfile.Status.APPROVED)
        if not seller_has_paid_feature(seller, 'multiple_locations'):
            return Response({'results': []})
        # Public: pin, barangay and name only. The full address and the
        # contact number were on this list for anyone (owner 2026-12-10); the
        # number now needs an order, the address is on the order itself.
        rows = SellerExtraLocationPublicSerializer(seller.locations.all(), many=True).data
        if not contact_visible({'request': request}, seller):
            for row in rows:
                row.pop('contact_number', None)
        return Response({'results': rows})
