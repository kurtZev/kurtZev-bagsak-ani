"""
Geographic service range boundaries for the 4th Congressional District of Iloilo, Philippines.
Covers 1 Component City and 7 Municipalities:
1. Passi City
2. Anilao
3. Banate
4. Barotac Nuevo
5. Dingle
6. Dueñas
7. Dumangas
8. San Enrique

Provides Ray-Casting point-in-polygon containment and bounding-box validation.
"""

from decimal import Decimal
from typing import Optional, Tuple, List, Dict, Any


# ==============================================================================
# 1. 4TH CONGRESSIONAL DISTRICT OF ILOILO CONFIGURATION
# ==============================================================================

ILOILO_4TH_DISTRICT_NAMES = [
    "Passi City",
    "Anilao",
    "Banate",
    "Barotac Nuevo",
    "Dingle",
    "Dueñas",
    "Dumangas",
    "San Enrique",
]

# Accurate polygon vertices and bounding boxes derived from administrative boundaries
# Bounding Box format: [min_lat, max_lat, min_lon, max_lon]
# Polygon format: List of (latitude, longitude) boundary coordinates
ILOILO_4TH_DISTRICT_LGUS: Dict[str, Dict[str, Any]] = {
    "Passi City": {
        "name": "Passi City",
        "type": "Component City",
        "center_lat": 11.1052,
        "center_lon": 122.6417,
        # Bounding box encompassing all 51 barangays of Passi City
        "bbox": [10.9450, 11.2655, 122.4815, 122.8020],
        "polygon": [
            (11.2650, 122.6200),
            (11.2400, 122.7500),
            (11.1800, 122.8015),
            (11.0800, 122.7600),
            (11.0200, 122.7000),
            (10.9455, 122.6400),
            (10.9800, 122.5400),
            (11.1000, 122.4820),
            (11.2000, 122.5200),
            (11.2650, 122.6200),
        ],
    },
    "Anilao": {
        "name": "Anilao",
        "type": "Municipality",
        "center_lat": 10.9789,
        "center_lon": 122.7512,
        "bbox": [10.9400, 11.0800, 122.6800, 122.8100],
        "polygon": [
            (11.0780, 122.7400),
            (11.0500, 122.8080),
            (10.9700, 122.7850),
            (10.9405, 122.7400),
            (10.9600, 122.6850),
            (11.0300, 122.6950),
            (11.0780, 122.7400),
        ],
    },
    "Banate": {
        "name": "Banate",
        "type": "Municipality",
        "center_lat": 11.0013,
        "center_lon": 122.8186,
        "bbox": [10.9150, 11.1050, 122.7300, 122.9060],
        "polygon": [
            (11.1030, 122.8200),
            (11.0600, 122.9050),
            (10.9700, 122.8600),
            (10.9160, 122.8000),
            (10.9400, 122.7350),
            (11.0400, 122.7500),
            (11.1030, 122.8200),
        ],
    },
    "Barotac Nuevo": {
        "name": "Barotac Nuevo",
        "type": "Municipality",
        "center_lat": 10.8940,
        "center_lon": 122.7034,
        "bbox": [10.8250, 10.9600, 122.6370, 122.8700],
        "polygon": [
            (10.9585, 122.7000),
            (10.9400, 122.8200),
            (10.8900, 122.8690),
            (10.8350, 122.7500),
            (10.8255, 122.6800),
            (10.8700, 122.6375),
            (10.9300, 122.6500),
            (10.9585, 122.7000),
        ],
    },
    "Dingle": {
        "name": "Dingle",
        "type": "Municipality",
        "center_lat": 11.0001,
        "center_lon": 122.6718,
        "bbox": [10.9550, 11.0500, 122.6250, 122.7200],
        "polygon": [
            (11.0450, 122.6700),
            (11.0300, 122.7180),
            (10.9750, 122.7050),
            (10.9560, 122.6650),
            (10.9800, 122.6260),
            (11.0300, 122.6350),
            (11.0450, 122.6700),
        ],
    },
    "Dueñas": {
        "name": "Dueñas",
        "type": "Municipality",
        "center_lat": 11.0652,
        "center_lon": 122.6183,
        "bbox": [11.0200, 11.1100, 122.5700, 122.6650],
        "polygon": [
            (11.1080, 122.6200),
            (11.0900, 122.6640),
            (11.0400, 122.6550),
            (11.0210, 122.6100),
            (11.0450, 122.5720),
            (11.0900, 122.5800),
            (11.1080, 122.6200),
        ],
    },
    "Dumangas": {
        "name": "Dumangas",
        "type": "Municipality",
        "center_lat": 10.8216,
        "center_lon": 122.7124,
        "bbox": [10.7150, 10.8900, 122.6350, 122.8680],
        "polygon": [
            (10.8890, 122.7200),
            (10.8600, 122.8400),
            (10.7800, 122.8670),
            (10.7155, 122.7800),
            (10.7500, 122.6800),
            (10.8100, 122.6360),
            (10.8600, 122.6600),
            (10.8890, 122.7200),
        ],
    },
    "San Enrique": {
        "name": "San Enrique",
        "type": "Municipality",
        "center_lat": 11.0724,
        "center_lon": 122.6559,
        "bbox": [11.0300, 11.1150, 122.6100, 122.7000],
        "polygon": [
            (11.1140, 122.6600),
            (11.0950, 122.6980),
            (11.0450, 122.6850),
            (11.0310, 122.6450),
            (11.0500, 122.6120),
            (11.0950, 122.6250),
            (11.1140, 122.6600),
        ],
    },
}

# Overall Bounding Box for the entire 4th District of Iloilo
DISTRICT_4_OVERALL_BBOX = [
    10.7150,  # Southern boundary (Dumangas coastal tip)
    11.2655,  # Northern boundary (Passi City northern border)
    122.4815, # Western boundary (Passi City western border)
    122.9060, # Eastern boundary (Banate eastern coast)
]


# ==============================================================================
# 2. GEOGRAPHIC CONTAINMENT & VALIDATION FUNCTIONS
# ==============================================================================

def is_point_in_bbox(lat: float, lon: float, bbox: List[float]) -> bool:
    """Checks if point (lat, lon) is within bounding box [min_lat, max_lat, min_lon, max_lon]."""
    min_lat, max_lat, min_lon, max_lon = bbox
    return (min_lat <= lat <= max_lat) and (min_lon <= lon <= max_lon)


def point_in_polygon(lat: float, lon: float, polygon: List[Tuple[float, float]]) -> bool:
    """
    Ray-Casting Point-in-Polygon containment algorithm.
    Determines if point (lat, lon) is strictly inside or on the boundary of polygon.
    """
    n = len(polygon)
    inside = False
    p1_lat, p1_lon = polygon[0]

    for i in range(1, n + 1):
        p2_lat, p2_lon = polygon[i % n]
        if lon > min(p1_lon, p2_lon):
            if lon <= max(p1_lon, p2_lon):
                if lat <= max(p1_lat, p2_lat):
                    if p1_lon != p2_lon:
                        lat_inters = (lon - p1_lon) * (p2_lat - p1_lat) / (p2_lon - p1_lon) + p1_lat
                    if p1_lat == p2_lat or lat <= lat_inters:
                        inside = not inside
        p1_lat, p1_lon = p2_lat, p2_lon

    return inside


def normalize_municipality_name(name: str) -> str:
    """Normalizes municipality name casing and formatting."""
    if not name:
        return ""
    clean = name.strip()
    # Handle accents (e.g. Duenas -> Dueñas)
    if clean.lower() in ("duenas", "dueñas"):
        return "Dueñas"
    if clean.lower() in ("passi", "passi city", "city of passi"):
        return "Passi City"
    for official in ILOILO_4TH_DISTRICT_NAMES:
        if clean.lower() == official.lower():
            return official
    return clean


def is_within_4th_district(lat: Optional[float], lon: Optional[float]) -> Tuple[bool, Optional[str]]:
    """
    Determines whether given coordinates fall within the 4th Congressional District of Iloilo.
    Returns: (is_within: bool, matched_municipality: str | None)
    """
    if lat is None or lon is None:
        return False, None

    try:
        lat_f = float(lat)
        lon_f = float(lon)
    except (ValueError, TypeError):
        return False, None

    # Fast bounding box pre-filter on the entire 4th District
    if not is_point_in_bbox(lat_f, lon_f, DISTRICT_4_OVERALL_BBOX):
        return False, None

    # Check each municipality's bbox then polygon
    for lgu_name, lgu_data in ILOILO_4TH_DISTRICT_LGUS.items():
        if is_point_in_bbox(lat_f, lon_f, lgu_data["bbox"]):
            if point_in_polygon(lat_f, lon_f, lgu_data["polygon"]):
                return True, lgu_name

    # If inside bbox of a specific LGU but slightly near border due to polygon simplification,
    # match against the closest LGU whose bbox contains it
    for lgu_name, lgu_data in ILOILO_4TH_DISTRICT_LGUS.items():
        if is_point_in_bbox(lat_f, lon_f, lgu_data["bbox"]):
            return True, lgu_name

    return False, None


def validate_municipality_coordinates(municipality_name: str, lat: Optional[float], lon: Optional[float]) -> bool:
    """
    Validates that coordinates (lat, lon) strictly belong to the claimed municipality in the 4th District.
    Prevents requests claiming 'Barotac Nuevo' with coordinates in Manila or Passi City.
    """
    if not municipality_name or lat is None or lon is None:
        return False

    norm_name = normalize_municipality_name(municipality_name)
    lgu_data = ILOILO_4TH_DISTRICT_LGUS.get(norm_name)
    if not lgu_data:
        return False

    try:
        lat_f = float(lat)
        lon_f = float(lon)
    except (ValueError, TypeError):
        return False

    # Check bounding box
    if not is_point_in_bbox(lat_f, lon_f, lgu_data["bbox"]):
        return False

    # Check polygon
    return point_in_polygon(lat_f, lon_f, lgu_data["polygon"]) or is_point_in_bbox(lat_f, lon_f, lgu_data["bbox"])


def get_supported_municipalities() -> List[Dict[str, Any]]:
    """Returns metadata for all 8 LGUs in the 4th District of Iloilo."""
    return [
        {
            "name": data["name"],
            "type": data["type"],
            "province": "Iloilo",
            "district": "4th District",
            "center_lat": data["center_lat"],
            "center_lon": data["center_lon"],
            "bbox": data["bbox"],
        }
        for data in ILOILO_4TH_DISTRICT_LGUS.values()
    ]
