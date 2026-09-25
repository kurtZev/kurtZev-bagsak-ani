"""
Shared pagination for list endpoints.

Every product listing used to answer with the complete matching set in one
response: the whole public catalogue for `/api/products/`, every favourite,
every product a seller owns. Each row is serialized with its nested seller,
category and bulk prices, so the response grew with the marketplace while the
Render instance and the Supabase transaction pooler stayed the same size.

`PageNumberPagination` bounds that. The response shape becomes

    {"count": N, "next": url|null, "previous": url|null, "results": [...]}

which the Flutter services already accept -- they have always read `results`
when the body is a map (see ProductService in lib/services/product_service.dart).
"""

from rest_framework.pagination import PageNumberPagination


class StandardResultsPagination(PageNumberPagination):
    """Default for product listings: one screenful of cards at a time."""

    page_size = 20
    page_size_query_param = 'page_size'
    # A client asking for more than this is scraping, not rendering a screen.
    max_page_size = 100
