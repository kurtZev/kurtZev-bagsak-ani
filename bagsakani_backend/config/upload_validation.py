"""
Shared upload gates applied before any file reaches Supabase Storage.

Every app (products, accounts, sellers, chat, reviews) already ran its own
size check; this module adds the two checks that were missing project-wide -
an allow-listed extension, and a real read of the file's bytes to confirm it
actually is what its extension claims. Neither the filename extension nor a
client-supplied Content-Type is ever trusted on its own.
"""
import os

from rest_framework import serializers

ALLOWED_IMAGE_EXTENSIONS = ('jpg', 'jpeg', 'png', 'webp')
ALLOWED_VERIFICATION_EXTENSIONS = ALLOWED_IMAGE_EXTENSIONS + ('pdf',)
ALLOWED_PIL_FORMATS = ('JPEG', 'PNG', 'WEBP', 'MPO')
_PDF_MAGIC = b'%PDF'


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


def validate_image_upload(uploaded, max_mb=5, field_label='Image'):
    """JPG/PNG/WEBP only, under max_mb, and genuinely readable as an image."""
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
