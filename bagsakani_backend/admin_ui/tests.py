"""
Admin UI: dashboard counts, shared badges / buttons, and the seller
application Approve / Reject pages (which reuse SellerProfile.approve/reject).
"""
from django.contrib.auth.models import Permission
from django.test import TestCase
from django.urls import reverse

from accounts.models import User
from sellers.admin import DEFAULT_REJECTION_REASON
from sellers.models import SellerProfile

from .display import ACCEPT, REJECT, action_buttons, status_badge


class DisplayHelperTests(TestCase):

    def test_badge_shows_text_and_a_tone(self):
        self.assertIn('status-pending', status_badge('PENDING', 'Pending'))
        self.assertIn('status-approved', status_badge('APPROVED', 'Approved'))
        self.assertIn('status-rejected', status_badge('REJECTED', 'Rejected'))
        self.assertIn('status-active', status_badge('ACTIVE', 'Active'))
        self.assertIn('status-neutral', status_badge('SOMETHING_NEW', 'Something new'))
        self.assertIn('>Pending<', status_badge('PENDING', 'Pending').replace('</span> ', '>'))
        self.assertEqual(status_badge(''), '-')

    def test_accept_comes_before_reject(self):
        html = action_buttons(('/a/', 'Approve', ACCEPT), ('/r/', 'Reject', REJECT), None)
        self.assertLess(html.index('btn-accept'), html.index('btn-reject'))
        self.assertIn('✓', html)
        self.assertIn('✕', html)
        self.assertEqual(action_buttons(None), '-')

    def test_label_is_escaped(self):
        self.assertNotIn('<script>', status_badge('PENDING', '<script>'))


class AdminTestBase(TestCase):

    def setUp(self):
        self.admin = User.objects.create_superuser(email='admin@ui.test', name='Admin', password='x')
        self.applicant = User.objects.create_user(
            email='farmer@ui.test', name='Farmer Juan', password='x', role=User.Role.BUYER,
        )
        self.profile = SellerProfile.objects.create(
            user=self.applicant, shop_name='Juan Farm', phone='09181234567', address='Lucban',
        )

    def staff(self, *codenames):
        user = User.objects.create_user(email=f'staff{len(codenames)}@ui.test', name='Staff', password='x',
                                        is_staff=True)
        for codename in codenames:
            user.user_permissions.add(Permission.objects.get(codename=codename))
        return User.objects.get(pk=user.pk)


class DashboardTests(AdminTestBase):

    def test_cards_count_real_rows_and_link_to_the_queue(self):
        self.client.force_login(self.admin)
        page = self.client.get(reverse('admin:index'))

        self.assertEqual(page.status_code, 200)
        self.assertContains(page, 'Needs review')
        self.assertContains(page, 'Seller applications')
        self.assertContains(page, reverse('admin:sellers_sellerprofile_changelist') + '?status__exact=PENDING')
        cards = page.context['queue']
        self.assertEqual(next(c for c in cards if c['label'] == 'Seller applications')['count'], 1)
        overview = {c['label']: c['count'] for c in page.context['overview']}
        self.assertEqual(overview['Total users'], User.objects.count())
        self.assertEqual(overview['Buyers'], 1)

        self.profile.approve()
        cards = self.client.get(reverse('admin:index')).context['queue']
        self.assertEqual(next(c for c in cards if c['label'] == 'Seller applications')['count'], 0)

    def test_cards_follow_view_permissions(self):
        self.client.force_login(self.staff('view_sellerprofile'))
        page = self.client.get(reverse('admin:index'))

        self.assertEqual([c['label'] for c in page.context['queue']], ['Seller applications'])
        self.assertEqual(page.context['overview'], [])
        self.assertNotContains(page, 'Total users')


class SellerApplicationReviewTests(AdminTestBase):

    def test_changelist_shows_badge_and_accept_reject_for_pending(self):
        self.client.force_login(self.admin)
        page = self.client.get(reverse('admin:sellers_sellerprofile_changelist'))

        self.assertContains(page, 'status-badge status-pending')
        self.assertContains(page, reverse('admin:sellers_sellerprofile_approve', args=[self.profile.pk]))
        self.assertContains(page, reverse('admin:sellers_sellerprofile_reject', args=[self.profile.pk]))

    def test_approve_page_confirms_then_promotes(self):
        self.client.force_login(self.admin)
        url = reverse('admin:sellers_sellerprofile_approve', args=[self.profile.pk])

        page = self.client.get(url)
        self.assertContains(page, 'Juan Farm')
        self.assertContains(page, 'data-confirm-title="Approve this application?"')
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.PENDING)

        response = self.client.post(url, follow=True)
        self.assertRedirects(response, reverse('admin:sellers_sellerprofile_changelist'))
        self.assertContains(response, 'Seller application approved successfully.')
        self.profile.refresh_from_db()
        self.applicant.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.APPROVED)
        self.assertEqual(self.applicant.role, User.Role.SELLER)

    def test_reject_needs_a_reason_and_saves_it(self):
        self.client.force_login(self.admin)
        url = reverse('admin:sellers_sellerprofile_reject', args=[self.profile.pk])

        page = self.client.get(url)
        self.assertContains(page, DEFAULT_REJECTION_REASON)  # prefilled, as the old bulk action saved
        self.assertContains(page, 'data-confirm-title="Reject this request?"')

        response = self.client.post(url, {'rejection_reason': '  '})
        self.assertEqual(response.status_code, 200)
        self.assertContains(response, 'Unable to reject')
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.PENDING)

        self.client.post(url, {'rejection_reason': 'Permit photo is blurry.'})
        self.profile.refresh_from_db()
        self.assertEqual((self.profile.status, self.profile.rejection_reason),
                         (SellerProfile.Status.REJECTED, 'Permit photo is blurry.'))

    def test_bulk_actions_confirm_before_applying(self):
        self.client.force_login(self.admin)
        changelist = reverse('admin:sellers_sellerprofile_changelist')
        data = {'action': 'approve_selected_sellers', '_selected_action': [self.profile.pk]}

        page = self.client.post(changelist, data)
        self.assertContains(page, 'Approve seller application')
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.PENDING)

        self.client.post(changelist, {**data, 'confirm': 'yes'})
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.APPROVED)

    def test_bulk_reject_uses_the_confirmed_reason(self):
        self.client.force_login(self.admin)
        changelist = reverse('admin:sellers_sellerprofile_changelist')
        self.client.post(changelist, {
            'action': 'reject_selected_sellers', '_selected_action': [self.profile.pk],
            'confirm': 'yes', 'rejection_reason': DEFAULT_REJECTION_REASON,
        })
        self.profile.refresh_from_db()
        self.assertEqual((self.profile.status, self.profile.rejection_reason),
                         (SellerProfile.Status.REJECTED, DEFAULT_REJECTION_REASON))

    def test_view_only_staff_cannot_use_the_review_pages(self):
        self.client.force_login(self.staff('view_sellerprofile'))
        url = reverse('admin:sellers_sellerprofile_approve', args=[self.profile.pk])

        self.assertEqual(self.client.post(url).status_code, 403)
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.PENDING)

    def test_non_staff_are_sent_to_login(self):
        self.client.force_login(self.applicant)
        url = reverse('admin:sellers_sellerprofile_approve', args=[self.profile.pk])

        self.assertEqual(self.client.post(url).status_code, 302)
        self.profile.refresh_from_db()
        self.assertEqual(self.profile.status, SellerProfile.Status.PENDING)
