"""
Answers prices.areas.resolve_code from the official PSGC tables (imported by
`import_psgc`), so prices know the 2024 Negros Island Region and every town.
Wired in through settings.PRICES_AREA_RESOLVER; returns None for a code the
tables don't have, and prices then falls back to its bundled list.
"""
from prices.areas import Area

from .models import Municipality, Province, Region


def resolve(code):
    town = (Municipality.objects.select_related('psgc_region', 'psgc_province')
            .filter(psgc_code=code).first())
    if town is not None:
        region = town.psgc_region
        province = town.psgc_province
        return Area(
            region.code if region else '', region.name if region else '',
            province.code if province else '', province.name if province else '',
            town.psgc_code, town.name,
        )
    province = Province.objects.select_related('region').filter(code=code).first()
    if province is not None:
        return Area(province.region.code, province.region.name, province.code, province.name)
    region = Region.objects.filter(code=code).first()
    if region is not None:
        return Area(region.code, region.name)
    return None


def publish_local_report(report):
    """Copy one MAO/PAO market report into the price service (town level)."""
    from prices.services import record_local_report

    town = report.municipality
    if not town.psgc_code:
        return None
    area = resolve(town.psgc_code)
    if area is None:
        return None
    return record_local_report(
        report.commodity, area, report.observed_on, report.unit, report.reported_by,
        prevailing=report.price_prevailing, low=report.price_low, high=report.price_high,
        market=report.market_name,
    )
