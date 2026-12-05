"""
Shared upload gates applied before any file reaches Supabase Storage.

Every app (products, accounts, sellers, chat, reviews) already ran its own
size check; this module adds the two checks that were missing project-wide -
an allow-listed extension, and a real read of the file's bytes to confirm it
actually is what its extension claims. Neither the filename extension nor a
client-supplied Content-Type is ever trusted on its own.
"""
import hashlib
import io
import os

from django.conf import settings
from django.core.files.uploadedfile import InMemoryUploadedFile
from rest_framework import serializers

ALLOWED_IMAGE_EXTENSIONS = ('jpg', 'jpeg', 'png', 'webp')
ALLOWED_VERIFICATION_EXTENSIONS = ALLOWED_IMAGE_EXTENSIONS + ('pdf',)
ALLOWED_PIL_FORMATS = ('JPEG', 'PNG', 'WEBP', 'MPO')
_PDF_MAGIC = b'%PDF'

# Largest image (width x height) accepted. A small file can declare a huge
# canvas ("decompression bomb"); re-encoding one would exhaust the worker's
# memory. 40 MP is well above any phone camera's default photo size.
MAX_IMAGE_PIXELS = int(getattr(settings, 'UPLOAD_MAX_IMAGE_PIXELS', 40_000_000))

# Output format per allow-listed extension, so the stored bytes always match
# the extension that config.storage_backends derives the Content-Type from.
_FORMAT_FOR_EXTENSION = {'jpg': 'JPEG', 'jpeg': 'JPEG', 'png': 'PNG', 'webp': 'WEBP'}


def _extension(filename):
    return os.path.splitext(filename or '')[1].lower().lstrip('.')


def _verify_image_bytes(uploaded, field_label):
    from PIL import Image as PILImage
    try:
        image = PILImage.open(uploaded)
        image.verify()
        uploaded.seek(0)
    except Exception:
        raise serializers.ValidationError(f"{field_label} is not a valid or readable image.")

    if image.format not in ALLOWED_PIL_FORMATS:
        raise serializers.ValidationError(
            f"Unsupported image format: {image.format}. Allowed: JPG, PNG, WEBP."
        )

    width, height = image.size
    if width * height > MAX_IMAGE_PIXELS:
        raise serializers.ValidationError(f"{field_label} dimensions are too large.")


def strip_image_metadata(uploaded, field_label='Image'):
    """
    Re-encodes an already verified image without its metadata.

    Phone photos carry EXIF: GPS coordinates of where the photo was taken,
    the device model and serial, timestamps. Product, profile, shop, review
    and chat images are served from the public bucket, so that would publish
    the uploader's home or farm location. The orientation is applied to the
    pixels first, so the photo still displays the right way up. Only the
    colour profile (not personal data) is carried over.

    Returns a new in-memory upload with the same name. ``source_sha256`` holds
    the fingerprint of the bytes the client actually sent, for flows that bind
    a token to the original upload (products' freshness scan).
    """
    from PIL import Image as PILImage, ImageOps

    uploaded.seek(0)
    raw = uploaded.read()
    uploaded.seek(0)
    name = getattr(uploaded, 'name', '') or 'upload.jpg'
    output_format = _FORMAT_FOR_EXTENSION.get(_extension(name), 'JPEG')

    try:
        with PILImage.open(io.BytesIO(raw)) as source:
            icc_profile = source.info.get('icc_profile')
            image = ImageOps.exif_transpose(source)
            image.load()
    except Exception:
        raise serializers.ValidationError(f"{field_label} is not a valid or readable image.")

    save_kwargs = {}
    if icc_profile:
        save_kwargs['icc_profile'] = icc_profile
    if output_format == 'JPEG':
        if image.mode not in ('RGB', 'L'):
            image = image.convert('RGB')
        save_kwargs.update(quality=92, optimize=True)
    elif output_format == 'WEBP':
        save_kwargs.update(quality=92)
    elif output_format == 'PNG' and image.mode not in ('1', 'L', 'LA', 'P', 'RGB', 'RGBA', 'I', 'I;16'):
        image = image.convert('RGBA')

    buffer = io.BytesIO()
    # No exif=/pnginfo= is passed, so Pillow writes no EXIF, XMP or text chunks.
    image.save(buffer, format=output_format, **save_kwargs)
    size = buffer.tell()
    buffer.seek(0)

    cleaned = InMemoryUploadedFile(
        file=buffer,
        field_name=getattr(uploaded, 'field_name', None),
        name=name,
        content_type=f'image/{output_format.lower()}',
        size=size,
        charset=None,
    )
    cleaned.source_sha256 = hashlib.sha256(raw).hexdigest()
    return cleaned


def validate_image_upload(uploaded, max_mb=5, field_label='Image', strip_metadata=True):
    """
    JPG/PNG/WEBP only, under max_mb, and genuinely readable as an image.

    With ``strip_metadata`` (the default) the *returned* file is a re-encoded
    copy without EXIF/GPS metadata (see strip_image_metadata); callers must
    save the return value. Private flows that hand the original to a
    verification provider pass ``strip_metadata=False``.
    """
    if not uploaded:
        return uploaded

    extension = _extension(getattr(uploaded, 'name', ''))
    if extension not in ALLOWED_IMAGE_EXTENSIONS:
        raise serializers.ValidationError(
            f"{field_label} must be one of: "
            f"{', '.join(ext.upper() for ext in ALLOWED_IMAGE_EXTENSIONS)}."
        )

    if uploaded.size and uploaded.size > max_mb * 1024 * 1024:
        raise serializers.ValidationError(f"{field_label} must be under {max_mb}MB.")

    _verify_image_bytes(uploaded, field_label)
    if strip_metadata:
        return strip_image_metadata(uploaded, field_label)
    return uploaded


def validate_verification_upload(uploaded, max_mb=10):
    """JPG/PNG/WEBP image, or a genuine PDF, under max_mb."""
    if not uploaded:
        return uploaded

    extension = _extension(getattr(uploaded, 'name', ''))
    if extension not in ALLOWED_VERIFICATION_EXTENSIONS:
        raise serializers.ValidationError(
            "Verification document must be one of: "
            f"{', '.join(ext.upper() for ext in ALLOWED_VERIFICATION_EXTENSIONS)}."
        )

    if uploaded.size and uploaded.size > max_mb * 1024 * 1024:
        raise serializers.ValidationError(f"Verification document must be under {max_mb}MB.")

    if extension == 'pdf':
        head = uploaded.read(len(_PDF_MAGIC))
        uploaded.seek(0)
        if head != _PDF_MAGIC:
            raise serializers.ValidationError("Uploaded file is not a valid PDF.")
        return uploaded

    _verify_image_bytes(uploaded, 'Verification document')
    return uploaded
