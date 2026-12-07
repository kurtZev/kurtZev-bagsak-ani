"""
Buyer requirement matching inside the location-first newsfeed.

The buyer sits in Barotac Nuevo. Products are placed at three distances:
NEAR (0-2 km tier), MID (2-5 km tier) and FAR (5-10 km tier). Requirement
matching may reorder products inside one tier and must never move a product
across tiers or bring one into the feed.
"""

from datetime import timedelta
from decimal import Decimal

from django.db import connection
from django.test import TestCase
from django.test.utils import CaptureQueriesContext
from django.utils import timezone
from rest_framework.exceptions import ValidationError
from rest_framework.test import APITestCase

from accounts.models import User
from products.models import Category, Product, ProductBulkPrice, ProductInteraction, ProductVariant
from products.services.recommendation_engine import rank_newsfeed_products
from products.services.requirement_matching import (
    AVAILABILITY,
    CONFIRMED,
    DATE,
    FRESHNESS,
    ITEM,
    NO_MATCH,
    PARTIAL,
    PRICE,
    QUANTITY,
    UNIT,
    BuyerRequirements,
    evaluate,
)
from sellers.models import SellerProfile

BUYER = (10.8933, 122.7058)
NEAR = (Decimal('10.904000'), Decimal('122.715000'))   # ~1.6 km
NEAR_2 = (Decimal('10.900000'), Decimal('122.710000'))  # ~0.9 km
MID = (Decimal('10.870000'), Decimal('122.715000'))    # ~2.8 km
FAR = (Decimal('10.830000'), Decimal('122.705000'))    # ~7 km

_counter = iter(range(10_000))


def make_seller(name='Farm'):
    n = next(_counter)
    user = User.objects.create_user(
        email=f'rm_seller{n}@example.com', name=f'{name} {n}', password='StrongPassword123!',
        role=User.Role.SELLER, is_verified=True,
    )
    return SellerProfile.objects.create(
        user=user, shop_name=f'{name} {n}', status=SellerProfile.Status.APPROVED,
    )


def make_product(seller, category, name, at, price='50', quantity='100', **extra):
    return Product.objects.create(
        seller=seller, category=category, name=name,
        price=Decimal(price), quantity=Decimal(quantity), unit=extra.pop('unit', 'kg'),
        latitude=at[0], longitude=at[1], municipality=extra.pop('municipality', 'Barotac Nuevo'),
        **extra,
    )


def needs(**params):
    return BuyerRequirements.from_query_params(params)


def rank(products, requirements, buyer=None):
    return rank_newsfeed_products(
        products, buyer_lat=BUYER[0], buyer_lon=BUYER[1], buyer=buyer, requirements=requirements,
    )


class RequirementEvaluationTests(TestCase):
    """What counts as a confirmed match for one product."""

    def setUp(self):
        self.veg = Category.objects.create(name='Vegetables')
        self.seller = make_seller()
        # The restaurant example: 50 kg of tomatoes, at most P60/kg.
        self.restaurant = needs(need='tomatoes', need_quantity='50', need_unit='kg', need_max_price='60')

    def test_product_meeting_every_requirement_is_confirmed(self):
        tomato = make_product(self.seller, self.veg, 'Fresh Tomato', NEAR, price='55', quantity='80')
        self.assertEqual(evaluate(tomato, self.restaurant), (CONFIRMED, []))

    def test_a_different_product_is_not_a_match(self):
        eggplant = make_product(self.seller, self.veg, 'Eggplant', NEAR, price='40', quantity='500')
        self.assertEqual(evaluate(eggplant, self.restaurant), (NO_MATCH, [ITEM]))

    def test_category_name_counts_as_the_wanted_item(self):
        okra = make_product(self.seller, self.veg, 'Okra', NEAR)
        self.assertEqual(evaluate(okra, needs(need='vegetables'))[0], CONFIRMED)

    def test_not_enough_quantity_is_only_a_partial_match(self):
        tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, price='55', quantity='20')
        self.assertEqual(evaluate(tomato, self.restaurant), (PARTIAL, [QUANTITY]))

    def test_price_over_budget_is_only_a_partial_match(self):
        tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, price='75', quantity='80')
        self.assertEqual(evaluate(tomato, self.restaurant), (PARTIAL, [PRICE]))

    def test_sold_out_product_is_never_confirmed(self):
        tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, price='55', quantity='0')
        match, unmet = evaluate(tomato, needs(need='tomato'))
        self.assertEqual(match, PARTIAL)
        self.assertIn(AVAILABILITY, unmet)

    def test_unavailable_product_is_never_confirmed(self):
        tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, is_available=False)
        self.assertIn(AVAILABILITY, evaluate(tomato, needs(need='tomato'))[1])

    def test_a_different_unit_is_not_converted(self):
        tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, price='55', quantity='80', unit='sack')
        self.assertEqual(evaluate(tomato, self.restaurant), (PARTIAL, [UNIT]))

    def test_unit_spellings_are_the_same_unit(self):
        tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, price='55', quantity='80', unit='Kilos')
        self.assertEqual(evaluate(tomato, self.restaurant)[0], CONFIRMED)

    def test_budget_uses_the_price_the_buyer_would_be_charged(self):
        # P75 standard, but 50 kg reaches the P58 wholesale tier.
        bulk = make_product(self.seller, self.veg, 'Tomato', NEAR, price='75', quantity='80')
        ProductBulkPrice.objects.create(product=bulk, min_quantity=Decimal('50'), unit_price=Decimal('58'))
        self.assertEqual(evaluate(bulk, self.restaurant)[0], CONFIRMED)

        # P90 standard, on Bagsak Presyo at P45.
        bagsak = make_product(
            self.seller, self.veg, 'Tomato', NEAR, price='90', quantity='80',
            is_bagsak_presyo=True, bagsak_is_active=True, bagsak_price=Decimal('45'),
        )
        self.assertEqual(evaluate(bagsak, self.restaurant)[0], CONFIRMED)

    def test_quantity_and_budget_must_be_met_by_the_same_variant(self):
        tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, price='55', quantity='80')
        ProductVariant.objects.create(product=tomato, size='Small', stock=Decimal('60'), price=Decimal('70'))
        ProductVariant.objects.create(product=tomato, size='Large', stock=Decimal('10'), price=Decimal('50'))
        self.assertEqual(evaluate(tomato, self.restaurant), (PARTIAL, [PRICE]))

    def test_deadline_on_hand_stock_meets_it_and_late_harvest_does_not(self):
        in_three_days = (timezone.localdate() + timedelta(days=3)).isoformat()
        by = needs(need='tomato', need_by=in_three_days)

        on_hand = make_product(self.seller, self.veg, 'Tomato', NEAR)
        self.assertEqual(evaluate(on_hand, by)[0], CONFIRMED)

        late = make_product(
            self.seller, self.veg, 'Tomato', NEAR, is_preorder=True, preorder_quantity=Decimal('100'),
            expected_harvest_date=timezone.localdate() + timedelta(days=10),
        )
        self.assertEqual(evaluate(late, by), (PARTIAL, [DATE]))

        in_time = make_product(
            self.seller, self.veg, 'Tomato', NEAR, is_preorder=True, preorder_quantity=Decimal('100'),
            expected_harvest_date=timezone.localdate() + timedelta(days=2),
        )
        self.assertEqual(evaluate(in_time, by)[0], CONFIRMED)

    def test_unknown_product_data_is_not_a_match(self):
        # Pre-order with no harvest date: the deadline cannot be confirmed.
        undated = make_product(
            self.seller, self.veg, 'Tomato', NEAR, is_preorder=True, preorder_quantity=Decimal('100'),
        )
        by = needs(need='tomato', need_by=(timezone.localdate() + timedelta(days=3)).isoformat())
        self.assertEqual(evaluate(undated, by), (PARTIAL, [DATE]))

        # Never scanned: a freshness requirement cannot be confirmed.
        unscanned = make_product(self.seller, self.veg, 'Tomato', NEAR)
        fresh = needs(need='tomato', need_min_freshness='70')
        self.assertEqual(evaluate(unscanned, fresh), (PARTIAL, [FRESHNESS]))

    def test_freshness_requirement_uses_the_current_scan(self):
        fresh = needs(need='tomato', need_min_freshness='70')
        scanned = make_product(
            self.seller, self.veg, 'Tomato', NEAR, image='products/t.jpg',
            ai_image_reference='products/t.jpg', freshness_score=85, freshness_scanned_at=timezone.now(),
        )
        self.assertEqual(evaluate(scanned, fresh)[0], CONFIRMED)

        low = make_product(
            self.seller, self.veg, 'Tomato', NEAR, image='products/l.jpg',
            ai_image_reference='products/l.jpg', freshness_score=40, freshness_scanned_at=timezone.now(),
        )
        self.assertEqual(evaluate(low, fresh), (PARTIAL, [FRESHNESS]))

        expired = make_product(
            self.seller, self.veg, 'Tomato', NEAR, image='products/e.jpg',
            ai_image_reference='products/e.jpg', freshness_score=95,
            freshness_scanned_at=timezone.now() - timedelta(days=60),
        )
        self.assertEqual(evaluate(expired, fresh), (PARTIAL, [FRESHNESS]))

    def test_freshness_alone_never_confirms_a_quality_grade(self):
        """A high freshness score is not a grade; asking for a grade is refused."""
        scanned = make_product(
            self.seller, self.veg, 'Tomato', NEAR, image='products/q.jpg',
            ai_image_reference='products/q.jpg', freshness_score=99, freshness_scanned_at=timezone.now(),
        )
        with self.assertRaises(ValidationError):
            needs(need='tomato', need_quality='Grade A')
        # With no freshness requirement stated, the scan plays no part at all.
        unscanned = make_product(self.seller, self.veg, 'Tomato', NEAR)
        plain = needs(need='tomato')
        self.assertEqual(evaluate(scanned, plain), evaluate(unscanned, plain))

    def test_confirmed_needs_product_quantity_budget_and_deadline_together(self):
        full = needs(
            need='tomato', need_quantity='50', need_unit='kg', need_max_price='60',
            need_by=(timezone.localdate() + timedelta(days=3)).isoformat(),
        )
        good = dict(price='55', quantity='80')
        self.assertEqual(evaluate(make_product(self.seller, self.veg, 'Tomato', NEAR, **good), full)[0], CONFIRMED)
        failing = {
            ITEM: make_product(self.seller, self.veg, 'Eggplant', NEAR, **good),
            QUANTITY: make_product(self.seller, self.veg, 'Tomato', NEAR, price='55', quantity='49'),
            PRICE: make_product(self.seller, self.veg, 'Tomato', NEAR, price='61', quantity='80'),
            UNIT: make_product(self.seller, self.veg, 'Tomato', NEAR, unit='', **good),
            DATE: make_product(
                self.seller, self.veg, 'Tomato', NEAR, price='55', is_preorder=True,
                preorder_quantity=Decimal('80'), expected_harvest_date=timezone.localdate() + timedelta(days=4),
            ),
        }
        for code, product in failing.items():
            match, unmet = evaluate(product, full)
            self.assertNotEqual(match, CONFIRMED, code)
            self.assertEqual(unmet, [code], code)

    def test_incomplete_requirements_check_only_what_was_stated(self):
        tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, price='500', quantity='1')
        self.assertEqual(evaluate(tomato, needs(need='tomato'))[0], CONFIRMED)

        # A budget alone, with no wanted item: met or not, never "partial".
        self.assertEqual(evaluate(tomato, needs(need_max_price='60')), (NO_MATCH, [PRICE]))
        self.assertEqual(evaluate(tomato, needs(need_max_price='600'))[0], CONFIRMED)


class RequirementParsingTests(TestCase):
    def test_no_requirements_is_none(self):
        self.assertIsNone(needs())
        self.assertIsNone(needs(need='  ', need_only='true'))

    def test_unreadable_values_are_refused_not_ignored(self):
        for bad in (
            {'need_quantity': 'lots', 'need_unit': 'kg'}, {'need_quantity': '0', 'need_unit': 'kg'},
            {'need_quantity': '50'}, {'need_max_price': '-5'},
            {'need_quality': 'A'}, {'need_grade': 'premium'},
            {'need_max_price': 'NaN'}, {'need_by': 'friday'}, {'need_by': '2026-02-31'},
            {'need_by': '2020-01-01'}, {'need_min_freshness': '150'}, {'need_min_freshness': 'high'},
        ):
            with self.assertRaises(ValidationError, msg=bad):
                needs(need='tomato', **bad)


class RequirementRankingTests(TestCase):
    """Requirements rank inside a distance tier and never across tiers."""

    def setUp(self):
        self.veg = Category.objects.create(name='Vegetables')
        self.seller_a = make_seller('Farm A')
        self.seller_b = make_seller('Farm B')
        self.need = needs(need='tomato', need_quantity='50', need_unit='kg', need_max_price='60')

    def names(self, ranked):
        return [r['product'].name for r in ranked]

    def test_without_requirements_the_order_is_unchanged(self):
        products = [
            make_product(self.seller_a, self.veg, 'Eggplant', NEAR),
            make_product(self.seller_a, self.veg, 'Tomato', NEAR_2),
            make_product(self.seller_b, self.veg, 'Tomato far', FAR),
            make_product(self.seller_b, self.veg, 'Okra mid', MID),
        ]
        plain = rank(products, None)
        for item in plain:
            self.assertEqual(item['requirement_match'], '')
            self.assertEqual(item['unmet_requirements'], [])
            # The requirement level is the same for every product...
            self.assertEqual(item['sort_key'][1], 0)
        # ...so the order is the one the other keys alone produce.
        without_level = sorted(plain, key=lambda r: r['sort_key'][:1] + r['sort_key'][2:])
        self.assertEqual(self.names(plain), self.names(without_level))

    def test_far_match_never_outranks_a_near_product(self):
        near_other = make_product(self.seller_a, self.veg, 'Eggplant', NEAR)
        mid_partial = make_product(self.seller_a, self.veg, 'Tomato small lot', MID, quantity='5')
        far_match = make_product(self.seller_b, self.veg, 'Tomato', FAR, price='40', quantity='500')
        ranked = rank([far_match, mid_partial, near_other], self.need)
        self.assertEqual(self.names(ranked), ['Eggplant', 'Tomato small lot', 'Tomato'])
        self.assertEqual(ranked[2]['requirement_match'], CONFIRMED)
        # Distance figures are the ones the location algorithm computed.
        self.assertEqual([r['distance_tier'] for r in ranked], ['0–2 km', '2–5 km', '5–10 km'])
        tiers = [r['sort_key'][0] for r in ranked]
        self.assertEqual(tiers, sorted(tiers))

    def test_inside_a_tier_confirmed_then_partial_then_others(self):
        other = make_product(self.seller_a, self.veg, 'Eggplant', NEAR_2)
        partial = make_product(self.seller_a, self.veg, 'Tomato pricey', NEAR_2, price='90')
        confirmed = make_product(self.seller_b, self.veg, 'Tomato', NEAR, price='55')
        ranked = rank([other, partial, confirmed], self.need)
        self.assertEqual(self.names(ranked), ['Tomato', 'Tomato pricey', 'Eggplant'])
        self.assertEqual(
            [r['requirement_match'] for r in ranked], [CONFIRMED, PARTIAL, NO_MATCH],
        )
        self.assertEqual(ranked[1]['unmet_requirements'], [PRICE])

    def test_mixed_distances_and_matches(self):
        products = [
            make_product(self.seller_a, self.veg, 'far tomato', FAR, price='50'),
            make_product(self.seller_a, self.veg, 'far eggplant', FAR),
            make_product(self.seller_b, self.veg, 'mid eggplant', MID),
            make_product(self.seller_b, self.veg, 'mid tomato', MID, price='50'),
            make_product(self.seller_a, self.veg, 'near eggplant', NEAR),
            make_product(self.seller_b, self.veg, 'near tomato', NEAR, price='50'),
        ]
        self.assertEqual(self.names(rank(products, self.need)), [
            'near tomato', 'near eggplant', 'mid tomato', 'mid eggplant', 'far tomato', 'far eggplant',
        ])

    def test_several_farmers_qualify_and_keep_the_existing_tie_breakers(self):
        buyer = User.objects.create_user(email='rm_buyer@example.com', name='Buyer', password='x')
        first = make_product(self.seller_a, self.veg, 'Tomato A', NEAR, price='55')
        second = make_product(self.seller_b, self.veg, 'Tomato B', NEAR, price='55')
        mid = make_product(self.seller_b, self.veg, 'Tomato C', MID, price='55')
        # Both near products are confirmed; the buyer's own interest decides.
        ProductInteraction.objects.create(
            user=buyer, product=second, interaction_type=ProductInteraction.InteractionType.FAVORITE,
        )
        ranked = rank([first, mid, second], self.need, buyer=buyer)
        self.assertEqual([r['requirement_match'] for r in ranked], [CONFIRMED] * 3)
        self.assertEqual(self.names(ranked), ['Tomato B', 'Tomato A', 'Tomato C'])

    def test_no_farmer_qualifies(self):
        products = [
            make_product(self.seller_a, self.veg, 'Tomato', NEAR, quantity='10'),
            make_product(self.seller_b, self.veg, 'Eggplant', MID),
        ]
        ranked = rank(products, self.need)
        self.assertEqual(len(ranked), 2)
        self.assertNotIn(CONFIRMED, [r['requirement_match'] for r in ranked])


class RequirementFeedAPITests(APITestCase):
    """The feed endpoint the Flutter home screen calls."""

    FEED = '/api/products/?feed=true&lat=10.8933&lon=122.7058'

    def setUp(self):
        self.veg = Category.objects.create(name='Vegetables')
        self.seller = make_seller()
        self.near_tomato = make_product(self.seller, self.veg, 'Tomato', NEAR, price='55')
        self.near_eggplant = make_product(self.seller, self.veg, 'Eggplant', NEAR_2)
        self.far_tomato = make_product(
            self.seller, self.veg, 'Tomato Dumangas', FAR, price='40', municipality='Dumangas',
        )

    def cards(self, query=''):
        response = self.client.get(self.FEED + query)
        self.assertEqual(response.status_code, 200, response.data)
        return response.data['results']

    def test_feed_without_requirements_reports_no_match_state(self):
        cards = self.cards()
        self.assertEqual(len(cards), 3)
        for card in cards:
            self.assertEqual(card['requirement_match'], '')
            self.assertEqual(card['unmet_requirements'], [])

    def test_requirements_reorder_the_feed_inside_the_tier(self):
        self.assertEqual([c['name'] for c in self.cards()][:2], ['Eggplant', 'Tomato'])
        cards = self.cards('&need=tomato&need_quantity=50&need_unit=kg&need_max_price=60')
        self.assertEqual([c['name'] for c in cards], ['Tomato', 'Eggplant', 'Tomato Dumangas'])
        self.assertEqual(cards[0]['requirement_match'], CONFIRMED)
        self.assertEqual(cards[1]['requirement_match'], '')
        self.assertEqual(cards[2]['requirement_match'], CONFIRMED)

    def test_location_filter_still_excludes_a_matching_product(self):
        cards = self.cards('&municipality=Barotac Nuevo&need=tomato&need_max_price=60')
        self.assertEqual([c['name'] for c in cards], ['Tomato', 'Eggplant'])

    def test_need_only_returns_confirmed_matches_or_nothing(self):
        cards = self.cards('&need=tomato&need_only=true')
        self.assertEqual([c['name'] for c in cards], ['Tomato', 'Tomato Dumangas'])

        response = self.client.get(self.FEED + '&need=tomato&need_quantity=5000&need_unit=kg&need_only=true')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data['count'], 0)
        self.assertEqual(response.data['results'], [])

    def test_partial_matches_are_labelled_and_not_dropped(self):
        cards = self.cards('&need=tomato&need_quantity=5000&need_unit=kg')
        self.assertEqual(len(cards), 3)
        tomato = next(c for c in cards if c['name'] == 'Tomato')
        self.assertEqual(tomato['requirement_match'], PARTIAL)
        self.assertEqual(tomato['unmet_requirements'], [QUANTITY])

    def test_unreadable_requirement_is_a_400(self):
        response = self.client.get(self.FEED + '&need=tomato&need_quantity=many&need_unit=kg')
        self.assertEqual(response.status_code, 400)
        self.assertIn('need_quantity', response.data)

    def test_quality_grade_request_is_refused_as_unsupported(self):
        response = self.client.get(self.FEED + '&need=tomato&need_quality=A')
        self.assertEqual(response.status_code, 400)
        self.assertIn('not supported', str(response.data['need_quality']))

    def test_requirements_are_ignored_outside_the_feed(self):
        response = self.client.get('/api/products/?need=tomato&need_only=true')
        self.assertEqual(response.status_code, 200)
        self.assertEqual(len(response.data['results']), 3)
        self.assertEqual(response.data['results'][0]['requirement_match'], '')

    def test_requirements_are_not_stored_or_shown_to_the_seller(self):
        buyer = User.objects.create_user(email='rm_api_buyer@example.com', name='Buyer', password='x')
        self.client.force_authenticate(buyer)
        self.cards('&need=tomato&need_quantity=50&need_unit=kg&need_max_price=60')
        self.assertFalse(ProductInteraction.objects.filter(user=buyer).exists())

        self.client.force_authenticate(self.seller.user)
        mine = self.client.get('/api/products/mine/')
        self.assertEqual(mine.status_code, 200)
        for card in mine.data['results']:
            self.assertEqual(card['requirement_match'], '')
            self.assertEqual(card['unmet_requirements'], [])

    def test_matching_adds_no_queries_as_the_catalog_grows(self):
        url = self.FEED + '&need=tomato&need_quantity=50&need_unit=kg&need_max_price=60&need_min_freshness=50'

        def count():
            with CaptureQueriesContext(connection) as ctx:
                self.assertEqual(self.client.get(url).status_code, 200)
            return len(ctx.captured_queries)

        plain = CaptureQueriesContext(connection)
        with plain:
            self.client.get(self.FEED)
        before = count()
        self.assertEqual(before, len(plain.captured_queries))

        for i in range(3):
            seller = make_seller()
            for j in range(2):
                product = make_product(seller, self.veg, f'Tomato {i}-{j}', MID, price='50')
                ProductBulkPrice.objects.create(product=product, min_quantity=10, unit_price=Decimal('45'))
                ProductVariant.objects.create(product=product, size='S', stock=Decimal('80'), price=Decimal('48'))
        self.assertEqual(count(), before)
