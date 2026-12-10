"""
Moving an existing account to Firebase keeps it the same account.

An existing user owns a row in *every* table that references accounts.User
(found at runtime, so a table added later is covered or fails loudly). Then
the account is migrated through POST /api/auth/firebase/ and every row must
still point at the same User.id -- and the migration may write to no table
but accounts_user.

Firebase is never contacted (the token verifier is patched); runs on the
in-memory SQLite test DB.
"""
import re
from datetime import date, timedelta
from decimal import Decimal
from unittest import mock

from django.apps import apps
from django.contrib.admin.models import ADDITION, LogEntry
from django.db import connection
from django.test.utils import CaptureQueriesContext
from django.utils import timezone
from rest_framework import status
from rest_framework.test import APITestCase
from rest_framework_simplejwt.tokens import RefreshToken

from accounts.models import BuyerLocation, User, Follow
from accounts.tests_firebase_auth import PASSWORD, URL, claims
from addresses.models import Address
from cart.models import Cart
from chat.models import ContactShareAttempt, Conversation, Message
from notifications.models import DeviceToken, Notification, NotificationPreference
from farmtools.models import Expense, StockChange, WalkInSale
from managed.models import (ManagedAccess, ManagedAction, ManagedApproval, ManagedStore, ManagedSubmission)
from orders.models import MeetupLocation, Order, OrderEvent, OrderItem
from payments.models import PaymentMethod
from catalog.models import Commodity
from prices.models import Level, PriceCeiling, PriceObservation, Source
from products.models import FreshnessCheck, Product, ProductInteraction
from reviews.models import Review
from seller_verification.models import SellerVerification, SellerVerificationEvent
from sellers.models import SellerProfile
from subscriptions.models import (
    AIScanUsage,
    BuyerPlan,
    BuyerSubscription,
    BuyerSubscriptionRequest,
    SellerSubscription,
    SubscriptionPaymentAccount,
    SubscriptionRequest,
    TrialRedemption,
)

WRITE_SQL = re.compile(r'^\s*(INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+"?(\w+)"?', re.IGNORECASE)


def first_choice(model, field):
    return model._meta.get_field(field).choices[0][0]


def user_relations():
    """Every (model, field) whose foreign key / one-to-one targets accounts.User."""
    return [
        (model, field)
        for model in apps.get_models()
        for field in model._meta.concrete_fields
        if field.is_relation and field.related_model is User
    ]


class ExistingAccountMigrationTests(APITestCase):

    def setUp(self):
        patcher = mock.patch('accounts.firebase_auth.verify_firebase_id_token')
        self.verify = patcher.start()
        self.addCleanup(patcher.stop)
        self.verify.return_value = claims()

        # Juan: an existing seller who also buys, with a verified email. He is
        # not in Firebase yet. (Unverified accounts: tests_email_ownership.)
        self.user = User.objects.create_user(
            email='juan@example.com', name='Juan Dela Cruz', password=PASSWORD, is_verified=True,
        )
        self.original_id = self.user.id
        self.other = User.objects.create_user(
            email='maria@example.com', name='Maria Santos', password=PASSWORD, is_verified=True,
        )
        self._give_juan_a_row_everywhere()
        self.before = self.ownership()

    def _give_juan_a_row_everywhere(self):
        juan, maria = self.user, self.other
        now = timezone.now()

        shop = SellerProfile.objects.create(
            user=juan, shop_name='Juan Farm', status=SellerProfile.Status.APPROVED,
        )
        maria_shop = SellerProfile.objects.create(
            user=maria, shop_name='Maria Farm', status=SellerProfile.Status.APPROVED,
        )
        product = Product.objects.create(
            seller=shop, name='Eggs', price=Decimal('8.00'), quantity=Decimal('50.00'), unit='piece',
        )
        maria_product = Product.objects.create(
            seller=maria_shop, name='Rice', price=Decimal('50.00'), quantity=Decimal('9.00'), unit='kg',
        )

        BuyerLocation.objects.create(user=juan, latitude=Decimal('10.894'), longitude=Decimal('122.703'))
        Follow.objects.create(follower=juan, following=maria_shop.user)
        Follow.objects.create(follower=maria, following=juan)
        ProductInteraction.objects.create(
            user=juan, product=maria_product,
            interaction_type=first_choice(ProductInteraction, 'interaction_type'),
        )
        Cart.objects.create(user=juan)
        Address.objects.create(
            user=juan, full_name='Juan Dela Cruz', phone='09123456789', street='1 Rizal St',
            barangay='Poblacion', city='Passi City', province='Iloilo', postal_code='5037',
        )
        PaymentMethod.objects.create(
            user=juan, provider='gcash', display_name='GCash',
        )

        # Juan bought from Maria and reviewed it.
        order = Order.objects.create(
            user=juan, subtotal=Decimal('50.00'), shipping_fee=Decimal('0.00'), total_amount=Decimal('50.00'),
        )
        juan_item = OrderItem.objects.create(
            order=order, product=maria_product, seller=maria_shop, product_name='Rice',
            quantity=Decimal('1.00'), price=Decimal('50.00'), unit='kg',
        )
        Review.objects.create(order=order, buyer=juan, seller=maria_shop, rating=5)
        MeetupLocation.objects.create(order=order, buyer=juan)
        # A step Juan did on his order (order history).
        OrderEvent.objects.create(order=order, kind='placed', text='Order placed.', by_user=juan)
        # Juan's own farm tools: a walk-in sale, its stock change, an expense.
        sale = WalkInSale.objects.create(seller=shop, number='W261210-TEST', total=Decimal('8.00'), by_user=juan)
        StockChange.objects.create(seller=shop, product=product, product_name='Eggs', change=Decimal('-1'),
                                   after=Decimal('49'), reason=StockChange.Reason.WALK_IN, walk_in=sale, by_user=juan)
        Expense.objects.create(seller=shop, category='seeds', amount=Decimal('20.00'),
                               spent_on=date(2026, 12, 1), by_user=juan)
        # Managed by SmartPath rows that name a staff user (Juan stands in for the staff member).
        ManagedStore.objects.create(seller=shop, plan='post', consent_on=True, manager=juan, backup_manager=juan)
        ManagedAction.objects.create(seller=shop, actor=juan, actor_name='Juan', kind='stock', method='POST',
                                     route='farm-stock', path='/api/farm/stock/1/')
        ManagedAccess.objects.create(seller=shop, actor=juan, actor_name='Juan', day=date(2026, 12, 1),
                                     first_at=timezone.now(), last_at=timezone.now())
        ManagedApproval.objects.create(seller=shop, actor=juan, actor_name='Juan', kind='price_change',
                                       method='PATCH', path='/api/products/1/')
        ManagedSubmission.objects.create(seller=shop, note='okra', handled_by=juan)
        # Maria bought from Juan: an order item on Juan's shop.
        maria_order = Order.objects.create(
            user=maria, subtotal=Decimal('8.00'), shipping_fee=Decimal('0.00'), total_amount=Decimal('8.00'),
        )
        OrderItem.objects.create(
            order=maria_order, product=product, seller=shop, product_name='Eggs',
            quantity=Decimal('1.00'), price=Decimal('8.00'), unit='piece',
        )

        plan = first_choice(SubscriptionRequest, 'plan_id')
        SellerSubscription.objects.get_or_create(user=juan)
        SubscriptionRequest.objects.create(user=juan, plan_id=plan, reviewed_by=juan)
        TrialRedemption.objects.create(
            user=juan, email=juan.email, started_at=now, ends_at=now + timedelta(days=7),
        )
        AIScanUsage.objects.create(user=juan, plan_id=plan, kind=first_choice(AIScanUsage, 'kind'))

        # Juan as staff reviewed a slaughterhouse proof, answered "Was it fresh?"
        # and resolved it, typed a market price as an agriculture officer, and set a price ceiling.
        Product.objects.filter(pk=product.pk).update(accreditation_reviewed_by=juan)
        FreshnessCheck.objects.create(
            order_item=juan_item, buyer=juan, seller=maria_shop, product=maria_product, is_fresh=True,
            resolved_by=juan,
        )
        tomato = Commodity.objects.get(code='tomato')
        PriceObservation.objects.create(
            commodity=tomato, raw_name='tomato (retail)', date=now.date(), source=Source.LOCAL_MAO,
            feed='mao:0603016000', level=Level.MUNICIPALITY, market='Dingle', prevailing=Decimal('80.00'),
            entered_by=juan,
        )
        PriceCeiling.objects.create(
            commodity=tomato, kind=PriceCeiling.Kind.SRP, max_price=Decimal('100.00'), valid_from=now.date(),
            source_note='Test', created_by=juan,
        )
        buyer_plan = BuyerPlan.objects.create(code='test-buyer-plan', name='Buyer Plan', price=Decimal('49.00'))
        BuyerSubscription.objects.create(user=juan, plan=buyer_plan, end_date=now + timedelta(days=30))
        BuyerSubscriptionRequest.objects.create(
            user=juan, plan=buyer_plan, plan_name='Buyer Plan', price=Decimal('49.00'), duration_days=30,
            receipt='subscription_receipts/buyer/receipt.jpg', reviewed_by=juan,
        )
        SubscriptionPaymentAccount.objects.create(
            account_name='BagSakAni', account_number='09171234567', updated_by=juan,
        )

        DeviceToken.objects.create(user=juan, token='fcm-device-token-juan')
        Notification.objects.create(recipient=juan, title='Order shipped', message='Your rice is on the way.')
        NotificationPreference.objects.get_or_create(user=juan)

        as_buyer = Conversation.objects.create(buyer=juan, farmer=maria)
        as_farmer = Conversation.objects.create(buyer=maria, farmer=juan)
        Message.objects.create(conversation=as_buyer, sender=juan, content='Is the rice fresh?')
        Message.objects.create(conversation=as_farmer, sender=maria, content='How many eggs left?')
        ContactShareAttempt.objects.create(user=juan, conversation=as_buyer, kind='phone')

        import datetime

        from producers.models import AssistedStore, Municipality
        from statements.models import SalesRecord

        SalesRecord.objects.create(code='BA-TEST-TEST-TEST', period_kind='MONTH', period_start=datetime.date(2026, 11, 1),
                                   period_end=datetime.date(2026, 11, 30), as_of=timezone.now(), farm_name='Juan Farm',
                                   created_by=juan)
        town = Municipality.objects.create(name='Dingle', province='Iloilo')
        AssistedStore.objects.create(code='TESTCODE', municipality=town, created_by=juan, confirmed_by=juan,
                                     farmer_name='Juan', shop_name='Juan Farm')

        from assistant.models import AIConversation
        AIConversation.objects.create(user=juan, title='Who sells rice?')

        LogEntry.objects.create(user=juan, object_repr='Juan Farm', action_flag=ADDITION)

        # Seller Agreement and weekly statements.
        from agreements import services as agreement_services
        from agreements.models import SellerAgreement
        from statements.models import (
            FinancialAdjustment, FinancialAuditLog, FinancialSettings, SellerStatement, StatementGenerationRun,
        )
        agreement = SellerAgreement.objects.create(
            version='test-juan', content='Text', effective_date=now.date(), created_by=juan,
        )
        agreement_services.accept(shop, juan, agreement)
        FinancialSettings.objects.update_or_create(pk=1, defaults={'updated_by': juan})
        statement = SellerStatement.objects.create(
            statement_number='SOA-TEST-JUAN', seller=shop, seller_name='Juan Farm', seller_account_id=juan.pk,
            period_start=now.date(), period_end=now.date(), period_start_at=now, period_end_at=now,
            generated_at=now, status=SellerStatement.Status.PAID, paid_by=juan, paid_at=now,
        )
        FinancialAdjustment.objects.create(
            seller=shop, kind=FinancialAdjustment.Kind.CORRECTION, gross_amount=Decimal('1.00'), reason='Test',
            effective_at=now, created_by=juan,
        )
        FinancialAuditLog.objects.create(action=FinancialAuditLog.Action.MARKED_PAID, actor=juan, statement=statement)
        StatementGenerationRun.objects.create(
            period_start=now.date(), trigger=StatementGenerationRun.Trigger.MANUAL, triggered_by=juan,
        )

        identity = SellerVerification.objects.create(
            user=juan, seller=shop, status=SellerVerification.Status.APPROVED, reviewed_by=juan,
        )
        SellerVerificationEvent.objects.create(
            verification=identity, actor=juan, action=SellerVerificationEvent.Action.APPROVED,
        )

        from producers.models import (
            LocalPriceReport, Municipality, OfficeStaff, ProducerSettings, ProducerVerification,
            ProducerVerificationEvent, RegistryImport,
        )
        town = Municipality.objects.create(name='Dingle', province='Iloilo', is_active=True)
        OfficeStaff.objects.create(user=juan, municipality=town, invited_by=juan)
        rice = Commodity.objects.create(code='fixture-rice', sector='CROPS', group='grains', name_en='Rice')
        LocalPriceReport.objects.create(
            municipality=town, commodity=rice, market_name='Public market', observed_on=now.date(),
            price_prevailing=Decimal('50.00'), reported_by=juan,
        )
        RegistryImport.objects.create(municipality=town, registry_type='RSBSA', source='MAO_UPLOAD', uploaded_by=juan)
        ProducerSettings.objects.create(pk=1, updated_by=juan)
        producer_case = ProducerVerification.objects.create(
            user=juan, seller=shop, sectors=['CROPS'], id_type='RSBSA', full_name='Juan', municipality=town,
            barangay='Poblacion', status='VERIFIED', decided_by=juan,
        )
        ProducerVerificationEvent.objects.create(verification=producer_case, actor=juan, actor_role='MAO', action='VERIFY')
        # Market: buyer type, a need, a hold, a pre-order deposit and a ledger row.
        from market.models import BuyerProfile, SellerBalanceEntry
        from matching.models import Need
        from reservations.models import Hold, PreOrder

        BuyerProfile.objects.create(user=juan)
        rice = Commodity.objects.create(code='test-rice', sector='CROPS', group='grains', name_en='Rice')
        Need.objects.create(buyer=juan, commodity=rice, quantity=Decimal('5'), unit='kg', needed_by=now.date())
        Hold.objects.create(buyer=juan, product=maria_product, quantity=Decimal('1'), hold_until=now)
        PreOrder.objects.create(
            buyer=juan, product=maria_product, quantity=Decimal('1'), unit_price=Decimal('50'), total=Decimal('50'),
            deposit_percent=Decimal('20'), deposit_amount=Decimal('10'), expected_harvest_date=now.date(),
            deposit_verified_by=juan,
        )
        SellerBalanceEntry.objects.create(seller=shop, kind='ADJUSTMENT', amount=Decimal('1'),
                                          idempotency_key='test-juan', created_by=juan)
        # Trust, abuse signals and held money.
        from django.core.files.uploadedfile import SimpleUploadedFile

        from escrow.models import Dispute, Payment, Refund
        from market.models import AbuseSignal, DeviceSighting, NoShowEvent, SellerPause

        NoShowEvent.objects.create(buyer=juan, kind='PICKUP_NO_SHOW', key='fixture-noshow')
        SellerPause.objects.create(seller=shop, reason='fixture', reviewed_by=juan)
        DeviceSighting.objects.create(device_hash='f' * 64, user=juan)
        AbuseSignal.objects.create(kind='NO_SHOW', user=juan, key='fixture-signal', reviewed_by=juan)
        pay = Payment.objects.create(purpose='ORDER', buyer=juan, amount=Decimal('10'), reference='BA-FIXTURE',
                                     confirmed_by=juan)
        Refund.objects.create(buyer=juan, payment=pay, amount=Decimal('1'), reason='fixture', status='SUCCEEDED',
                              key='fixture-refund', done_by=juan)
        juan_order = Order.objects.filter(user=juan).first() or Order.objects.first()
        Dispute.objects.create(order=juan_order, buyer=juan, reason='OTHER', resolved_by=juan, status='REJECTED',
                               photo=SimpleUploadedFile('p.jpg', b'x', content_type='image/jpeg'))
        from market.models import WoWFundEntry
        from products.models import ProductPriceChange
        ProductPriceChange.objects.create(product=Product.objects.first(), kind='PRICE', old_price=Decimal('1'),
                                          new_price=Decimal('2'), changed_by=juan)
        WoWFundEntry.objects.create(area_name='Fixture', order=juan_order, buyer=juan, goods_amount=Decimal('100'),
                                    share_percent=Decimal('2'), amount=Decimal('2'), idempotency_key='fixture-wow')
        import datetime as _dt

        from smartpath_income.models import SmartPathPayment, SmartPathPaymentAccount
        SmartPathPayment.objects.create(month='2027-01', amount=Decimal('1'), paid_on=_dt.date(2027, 2, 1),
                                        reference='fixture', recorded_by=juan, voided_by=juan)
        SmartPathPaymentAccount.objects.create(account_name='Fixture', account_number='09170000009', updated_by=juan)

    def ownership(self):
        """{'app.Model.field': sorted pks of rows pointing at Juan} for every relation."""
        return {
            f'{model._meta.label}.{field.name}': sorted(
                model.objects.filter(**{field.attname: self.original_id}).values_list('pk', flat=True)
            )
            for model, field in user_relations()
        }

    def post(self, django_user=None, password=None):
        self.client.credentials()
        if django_user is not None:
            access = RefreshToken.for_user(django_user).access_token
            self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {access}')
        body = {'id_token': 'tok'}
        if password is not None:
            body['password'] = password
        return self.client.post(URL, body, format='json')

    def assert_same_account_and_data(self):
        self.user.refresh_from_db()
        self.assertEqual(self.user.id, self.original_id)
        self.assertEqual(User.objects.filter(email__iexact='juan@example.com').count(), 1)
        self.assertEqual(self.ownership(), self.before)

    # ------------------------------------------------------------------

    def test_fixture_covers_every_table_that_references_users(self):
        empty = [relation for relation, pks in self.before.items() if not pks]
        # SubscriptionRequest.reviewed_by is set above; every relation has a row.
        self.assertEqual(empty, [], 'Add a row for these new relations to the fixture.')
        self.assertGreaterEqual(len(self.before), 19)

    def test_migration_links_the_same_user_and_touches_nothing_else(self):
        self.assertIsNone(self.user.firebase_uid)

        with CaptureQueriesContext(connection) as queries:
            res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        self.assertEqual(res.data['user']['id'], self.original_id)

        written = {
            match.group(2)
            for query in queries.captured_queries
            if (match := WRITE_SQL.match(query['sql']))
        }
        self.assertEqual(written, {User._meta.db_table})

        self.assert_same_account_and_data()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')
        self.assertEqual(User.objects.count(), 2)

    def test_migration_with_the_django_password_keeps_everything(self):
        # Unverified Firebase email; the app sends Juan's Django password.
        self.verify.return_value = claims(verified=False)
        with CaptureQueriesContext(connection) as queries:
            res = self.post(password=PASSWORD)
        self.assertEqual(res.status_code, status.HTTP_200_OK, res.data)
        written = {m.group(2) for q in queries.captured_queries if (m := WRITE_SQL.match(q['sql']))}
        self.assertEqual(written, {User._meta.db_table})
        self.assert_same_account_and_data()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')

    def test_stolen_django_token_alone_cannot_migrate(self):
        self.verify.return_value = claims(uid='attacker-uid', verified=False)
        res = self.post(django_user=self.user)
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assert_same_account_and_data()
        self.assertIsNone(self.user.firebase_uid)

    def test_wrong_django_password_cannot_migrate(self):
        self.verify.return_value = claims(uid='attacker-uid', verified=False)
        res = self.post(django_user=self.user, password='not-his-password')
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assert_same_account_and_data()
        self.assertIsNone(self.user.firebase_uid)

    def test_repeated_logins_return_the_same_user(self):
        for _ in range(3):
            res = self.post()
            self.assertEqual(res.status_code, status.HTTP_200_OK)
            self.assertEqual(res.data['user']['id'], self.original_id)
        self.assert_same_account_and_data()
        self.assertEqual(User.objects.count(), 2)

    def test_unverified_email_alone_never_matches(self):
        self.verify.return_value = claims(verified=False)
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_403_FORBIDDEN)
        self.assert_same_account_and_data()
        self.assertIsNone(self.user.firebase_uid)
        self.assertEqual(User.objects.count(), 2)

    def test_duplicate_email_never_creates_a_second_user(self):
        # A verified Firebase account for Juan's address, but in capitals and
        # with a name that would be used for a new account.
        self.verify.return_value = claims(email='JUAN@EXAMPLE.COM', name='Impostor')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data['user']['id'], self.original_id)
        self.assertEqual(res.data['user']['name'], 'Juan Dela Cruz')
        self.assertEqual(User.objects.count(), 2)
        self.assert_same_account_and_data()

    def test_second_firebase_account_for_a_linked_user_is_refused(self):
        self.post()  # Juan <-> firebase-uid-1
        self.verify.return_value = claims(uid='firebase-uid-2')
        res = self.post()
        self.assertEqual(res.status_code, status.HTTP_409_CONFLICT)
        self.assertNotIn('access', res.data)
        self.assert_same_account_and_data()
        self.assertEqual(self.user.firebase_uid, 'firebase-uid-1')
        self.assertEqual(User.objects.count(), 2)

    def test_uid_owned_by_another_user_is_never_given_to_juan(self):
        User.objects.filter(pk=self.other.pk).update(firebase_uid='firebase-uid-1')
        # The token's UID belongs to Maria: it signs in as Maria, never as
        # Juan, and Juan's account is not touched.
        res = self.post()
        self.assertEqual(res.data['user']['id'], self.other.id)
        self.assert_same_account_and_data()
        self.assertIsNone(self.user.firebase_uid)
        self.assertEqual(User.objects.filter(firebase_uid='firebase-uid-1').count(), 1)

    def test_password_login_works_until_migrating(self):
        res = self.client.post(
            '/api/auth/login/', {'email': 'juan@example.com', 'password': PASSWORD}, format='json',
        )
        self.assertEqual(res.status_code, status.HTTP_200_OK)
        self.assertEqual(res.data['user']['id'], self.original_id)
        self.assertTrue(res.data['user']['is_seller'])

    def test_django_password_stops_working_after_migrating(self):
        # A Firebase password reset never reaches Django, so the frozen Django
        # password must not remain a second way in.
        self.post()
        res = self.client.post(
            '/api/auth/login/', {'email': 'juan@example.com', 'password': PASSWORD}, format='json',
        )
        wrong = self.client.post(
            '/api/auth/login/', {'email': 'juan@example.com', 'password': 'Wrong12345'}, format='json',
        )
        self.assertEqual(res.status_code, status.HTTP_400_BAD_REQUEST)
        # Indistinguishable from a wrong password.
        self.assertEqual(res.data, wrong.data)
        self.assertNotIn('access', res.data)
        # The account and its data are untouched; Firebase login still works.
        self.assert_same_account_and_data()
        self.assertEqual(self.post().data['user']['id'], self.original_id)

    def test_migrated_session_sees_the_same_marketplace_data(self):
        access = self.post().data['access']
        self.client.credentials(HTTP_AUTHORIZATION=f'Bearer {access}')

        me = self.client.get('/api/users/me/')
        self.assertEqual(me.data['id'], self.original_id)
        self.assertEqual(me.data['seller_profile']['shop_name'], 'Juan Farm')

        orders = self.client.get('/api/orders/')
        self.assertEqual(orders.status_code, status.HTTP_200_OK)
        self.assertIn('Rice', str(orders.data))

        conversations = self.client.get('/api/chat/conversations/')
        self.assertEqual(conversations.status_code, status.HTTP_200_OK)
        self.assertEqual(len(conversations.data.get('results', conversations.data)), 2)
