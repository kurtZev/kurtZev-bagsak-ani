from django.contrib.auth import get_user_model
from django.test import TestCase
from rest_framework.test import APIClient

from .i18n import TEMPLATES, SUPPORTED, notification_text
from .models import NotificationPreference

User = get_user_model()


class NotificationLanguageTests(TestCase):
    def setUp(self):
        self.user = User.objects.create_user(email='lang@example.com', password='Pass1234!x', name='Lang')

    def test_english_when_no_preference(self):
        title, body = notification_text(self.user, 'order_cancelled', number='BA-1')
        self.assertEqual(title, 'Order Cancelled')
        self.assertEqual(body, 'Order #BA-1 has been cancelled.')

    def test_uses_saved_language(self):
        NotificationPreference.objects.update_or_create(user=self.user, defaults={'language': 'hil'})
        self.user.refresh_from_db()
        _, body = notification_text(self.user, 'order_cancelled', number='BA-1')
        self.assertEqual(body, 'Gin-kansela ang order #BA-1.')

    def test_every_template_has_all_languages_and_same_placeholders(self):
        import string
        fields = lambda text: {f for _, f, _, _ in string.Formatter().parse(text) if f}
        for key, versions in TEMPLATES.items():
            for lang in SUPPORTED:
                self.assertIn(lang, versions, f'{key} lacks {lang}')
                for i in (0, 1):
                    self.assertEqual(fields(versions[lang][i]), fields(versions['en'][i]), f'{key}/{lang}')

    def test_language_saved_through_preferences_endpoint(self):
        client = APIClient()
        client.force_authenticate(self.user)
        res = client.patch('/api/notifications/preferences/', {'language': 'fil'}, format='json')
        self.assertEqual(res.status_code, 200, res.content)
        self.assertEqual(NotificationPreference.objects.get(user=self.user).language, 'fil')
        res = client.patch('/api/notifications/preferences/', {'language': 'xx'}, format='json')
        self.assertEqual(res.status_code, 400)
