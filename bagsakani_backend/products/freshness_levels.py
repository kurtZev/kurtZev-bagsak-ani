"""
The one place a freshness percentage becomes the words buyers see.

The percentage is Gemini's `freshness_score`: a 0-100 score of *visible
freshness* (see ai_services.freshness_service), stored on the product as
`Product.freshness_score`. It is never the AI's confidence, which is a
separate value. Change the bands here and every API response follows; the
app shows the label it is given and never derives one itself.
"""
from typing import NamedTuple, Optional


class FreshnessLevel(NamedTuple):
    slug: str
    label: str


# (lowest percentage in the band, level), highest band first.
FRESHNESS_BANDS = (
    (90, FreshnessLevel('very_fresh', 'Very Fresh')),
    (75, FreshnessLevel('fresh', 'Fresh')),
    (50, FreshnessLevel('moderately_fresh', 'Moderately Fresh')),
    (25, FreshnessLevel('less_fresh', 'Less Fresh')),
    (0, FreshnessLevel('not_fresh', 'Not Fresh')),
)


def freshness_percentage(score) -> Optional[int]:
    """A stored freshness score as a whole 0-100 percent, or None when there is none."""
    if score is None:
        return None
    return max(0, min(100, int(round(score))))


def freshness_level(score) -> Optional[FreshnessLevel]:
    """The band a freshness score falls in. None (no label at all) without a score."""
    percentage = freshness_percentage(score)
    if percentage is None:
        return None
    for floor, level in FRESHNESS_BANDS:
        if percentage >= floor:
            return level
    return FRESHNESS_BANDS[-1][1]


def percentage_payload(score) -> dict:
    """The clean freshness fields the app shows, from one freshness score (or none)."""
    level = freshness_level(score)
    return {
        'freshness_percentage': freshness_percentage(score),
        'freshness_label': level.label if level else None,
        'freshness_level': level.slug if level else None,
    }
