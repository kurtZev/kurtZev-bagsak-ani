"""
Shared geographic helpers for BagSakAni.

Coordinates arriving from the Flutter client are never trusted: every write
path runs them through :func:`clean_coordinate_pair` before they reach the
database. Distance is always derived from coordinates — never from the text
address — and is a straight-line (great-circle) figure, not a driving route.
"""

from decimal import Decimal

MIN_LATITUDE = -90.0
MAX_LATITUDE = 90.0
MIN_LONGITUDE = -180.0
MAX_LONGITUDE = 180.0

# Coordinates are stored as DecimalField(max_digits=10, decimal_places=6),
# which is roughly 0.11 m of precision — far finer than any consumer GPS.
COORDINATE_QUANTUM = Decimal('0.000001')


class InvalidCoordinates(ValueError):
    """Raised when a latitude/longitude pair cannot be trusted."""


def clean_latitude(value):
    """Returns ``value`` as a float latitude, or raises InvalidCoordinates."""
    try:
        latitude = float(value)
    except (TypeError, ValueError):
        raise InvalidCoordinates('Latitude must be a number.')
    if latitude != latitude:  # NaN
        raise InvalidCoordinates('Latitude must be a number.')
    if not (MIN_LATITUDE <= latitude <= MAX_LATITUDE):
        raise InvalidCoordinates('Latitude must be between -90 and 90.')
    return latitude


def clean_longitude(value):
    """Returns ``value`` as a float longitude, or raises InvalidCoordinates."""
    try:
        longitude = float(value)
    except (TypeError, ValueError):
        raise InvalidCoordinates('Longitude must be a number.')
    if longitude != longitude:  # NaN
        raise InvalidCoordinates('Longitude must be a number.')
    if not (MIN_LONGITUDE <= longitude <= MAX_LONGITUDE):
        raise InvalidCoordinates('Longitude must be between -180 and 180.')
    return longitude


def clean_coordinate_pair(latitude, longitude, allow_empty=True):
    """
    Validates a latitude/longitude pair together.

    Returns ``(Decimal, Decimal)`` when both are supplied, or ``(None, None)``
    when both are absent and ``allow_empty`` is set — existing sellers and
    orders predate this feature and must keep working without coordinates.

    Raises :class:`InvalidCoordinates` when only one half is supplied, or when
    either value is out of range.
    """
    lat_missing = latitude is None or latitude == ''
    lon_missing = longitude is None or longitude == ''

    if lat_missing and lon_missing:
        if allow_empty:
            return None, None
        raise InvalidCoordinates('Latitude and longitude are required.')

    if lat_missing or lon_missing:
        raise InvalidCoordinates(
            'Latitude and longitude must be provided together.'
        )

    latitude = clean_latitude(latitude)
    longitude = clean_longitude(longitude)

    return (
        Decimal(str(latitude)).quantize(COORDINATE_QUANTUM),
        Decimal(str(longitude)).quantize(COORDINATE_QUANTUM),
    )


def straight_line_distance_km(lat1, lon1, lat2, lon2):
    """
    Great-circle distance in kilometres between two points, or ``None`` when
    either point is missing or invalid.

    This is a straight-line distance. It is deliberately *not* presented as a
    road or driving distance; a routing provider can be layered on later
    without changing any caller of this helper.
    """
    # Imported lazily: the recommendation engine pulls in Django models, and
    # this module is also used from migrations-adjacent validation code.
    from products.services.recommendation_engine import haversine_distance

    if lat1 is None or lon1 is None or lat2 is None or lon2 is None:
        return None

    distance = haversine_distance(lat1, lon1, lat2, lon2)
    if distance is None or distance >= 9999.0:
        return None
    return round(distance, 2)
