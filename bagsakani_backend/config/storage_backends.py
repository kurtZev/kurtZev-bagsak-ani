"""
Supabase Storage backends (S3-compatible API), used via django-storages.

Two buckets, both created manually in the Supabase dashboard:
  * SupabasePublicStorage       -> SUPABASE_STORAGE_BUCKET ("media", public)
        Serves products/, categories/, reviews/, chat_images/, profiles/,
        shops/. `.url` resolves straight to Supabase's public object URL, so
        Flutter can load it with no extra signing step.
  * SupabaseVerificationStorage -> SUPABASE_VERIFICATION_BUCKET
        ("seller-verifications", private). `.url` returns a short-lived
        signed URL instead - the bucket itself is never made public.

Both are only ever instantiated when settings.USE_SUPABASE_STORAGE is True
(i.e. real credentials are present and this isn't a test run); the fallback
path uses Django's own FileSystemStorage and never imports this module's
storage classes.
"""
import mimetypes
from urllib.parse import urlparse

from django.conf import settings
from django.core.files.storage import FileSystemStorage
from storages.backends.s3 import S3Storage


def _supabase_project_host():
    """Bare host of the Supabase project, e.g. 'abcdefgh.supabase.co'.

    This is deliberately the *project* domain (from SUPABASE_URL), not the
    storage-specific domain used by the S3 endpoint - Supabase serves public
    object URLs from the former.
    """
    return urlparse(settings.SUPABASE_URL).netloc


class _SupabaseS3Storage(S3Storage):
    """Shared connection settings for both Supabase buckets."""
    access_key = settings.SUPABASE_STORAGE_ACCESS_KEY
    secret_key = settings.SUPABASE_STORAGE_SECRET_KEY
    endpoint_url = settings.SUPABASE_S3_ENDPOINT
    region_name = settings.SUPABASE_STORAGE_REGION
    addressing_style = 'path'
    signature_version = 's3v4'
    # Supabase Storage does not support S3 canned ACLs; sending one is rejected.
    default_acl = None
    # A collision gets a random suffix (matches FileSystemStorage's own
    # behaviour), rather than silently overwriting another upload.
    file_overwrite = False

    def get_object_parameters(self, name):
        """
        Stores the Content-Type implied by the file's extension instead of the
        one the client sent. Flutter's multipart upload labels every file
        application/octet-stream, which the seller-verifications bucket's
        allowed-MIME-type list rejects with HTTP 415. The extension is safe to
        rely on here: config.upload_validation has already allow-listed it and
        confirmed the bytes match it before anything is saved.
        """
        params = super().get_object_parameters(name)
        content_type, _ = mimetypes.guess_type(name)
        if content_type and 'ContentType' not in params:
            params['ContentType'] = content_type
        return params


class SupabasePublicStorage(_SupabaseS3Storage):
    """Public 'media' bucket."""
    bucket_name = settings.SUPABASE_STORAGE_BUCKET
    querystring_auth = False
    custom_domain = f'{_supabase_project_host()}/storage/v1/object/public/{settings.SUPABASE_STORAGE_BUCKET}'


class SupabaseVerificationStorage(_SupabaseS3Storage):
    """Private 'seller-verifications' bucket - always accessed via signed URL."""
    bucket_name = settings.SUPABASE_VERIFICATION_BUCKET
    querystring_auth = True
    querystring_expire = settings.SUPABASE_VERIFICATION_URL_EXPIRE_SECONDS


class SupabaseChatStorage(_SupabaseS3Storage):
    """
    Private bucket for chat photos - signed URLs only.

    Chat photos can show receipts, addresses or faces, so they are readable
    only through a URL the API signs for a conversation participant
    (chat.views / chat.consumers only serialize messages for members).
    """
    bucket_name = settings.SUPABASE_CHAT_BUCKET
    querystring_auth = True
    querystring_expire = settings.SUPABASE_CHAT_URL_EXPIRE_SECONDS


# ==============================================================================
# Cloudflare R2 (S3-compatible). Preferred when configured: 10 GB free, and
# no charge for downloads, which matters for an image-heavy marketplace.
#   R2_MEDIA_BUCKET   'bagsakani-media'   public, served by the Pages project
#                     bagsakani-media (media_cdn/) at R2_MEDIA_BASE_URL
#   R2_PRIVATE_BUCKET 'bagsakani-private' never public; IDs, RSBSA/FishR cards,
#                     chat photos, all read through short-lived signed URLs
# ==============================================================================
class _R2Storage(S3Storage):
    access_key = settings.R2_ACCESS_KEY_ID
    secret_key = settings.R2_SECRET_ACCESS_KEY
    endpoint_url = settings.R2_ENDPOINT
    region_name = 'auto'
    addressing_style = 'virtual'
    signature_version = 's3v4'
    default_acl = None
    file_overwrite = False

    def get_object_parameters(self, name):
        # Same reason as the Supabase storage: Flutter labels every upload
        # application/octet-stream; the extension was already validated.
        params = super().get_object_parameters(name)
        content_type, _ = mimetypes.guess_type(name)
        if content_type and 'ContentType' not in params:
            params['ContentType'] = content_type
        return params


class R2PublicStorage(_R2Storage):
    """Public images. `.url` points at the media server, never at R2 itself."""
    bucket_name = settings.R2_MEDIA_BUCKET
    querystring_auth = False
    custom_domain = urlparse(settings.R2_MEDIA_BASE_URL).netloc
    url_protocol = 'https:'


class R2VerificationStorage(_R2Storage):
    bucket_name = settings.R2_PRIVATE_BUCKET
    location = 'verifications'
    querystring_auth = True
    querystring_expire = settings.SUPABASE_VERIFICATION_URL_EXPIRE_SECONDS


class R2ChatStorage(_R2Storage):
    bucket_name = settings.R2_PRIVATE_BUCKET
    location = 'chat'
    querystring_auth = True
    querystring_expire = settings.SUPABASE_CHAT_URL_EXPIRE_SECONDS


def get_chat_storage():
    """Storage for chat.Message.image (private in production)."""
    if getattr(settings, 'USE_R2_STORAGE', False):
        return R2ChatStorage()
    if getattr(settings, 'USE_SUPABASE_STORAGE', False):
        return SupabaseChatStorage()
    return FileSystemStorage()


def get_verification_storage():
    """
    Storage for SellerProfile.verification_document.

    A callable (rather than a fixed instance) so Django can defer evaluation
    until a file is actually accessed, and so migrations serialize a stable
    reference instead of a settings-dependent object.
    """
    if getattr(settings, 'USE_R2_STORAGE', False):
        return R2VerificationStorage()
    if getattr(settings, 'USE_SUPABASE_STORAGE', False):
        return SupabaseVerificationStorage()
    return FileSystemStorage()
