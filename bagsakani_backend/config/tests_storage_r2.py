from django.test import SimpleTestCase

from config.storage_backends import R2ChatStorage, R2PublicStorage, R2VerificationStorage


class R2StorageTests(SimpleTestCase):
    def test_private_storages_sign_urls_and_stay_in_the_private_bucket(self):
        for cls in (R2VerificationStorage, R2ChatStorage):
            self.assertTrue(cls.querystring_auth)
            self.assertGreater(cls.querystring_expire, 0)
            self.assertEqual(cls.bucket_name, 'bagsakani-private')
        self.assertNotEqual(R2VerificationStorage.location, R2ChatStorage.location)

    def test_public_urls_go_through_the_media_server(self):
        storage = R2PublicStorage(access_key='x', secret_key='y', endpoint_url='https://acct.r2.cloudflarestorage.com')
        self.assertEqual(storage.url('products/egg.jpg'), 'https://bagsakani-media.pages.dev/products/egg.jpg')
        self.assertFalse(R2PublicStorage.querystring_auth)
