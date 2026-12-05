"""
Number grounding: every number in an AI reply must appear in its evidence.

Shared by the chat router (evidence = the user's words + tool results) and
the RAG service (evidence = the question + the documentation excerpts), so
neither can state a figure, fee, price or duration it was not given.

Rules
  * Reply numbers are standalone numbers ("14", "1,365.00"); digits inside
    words or codes ("BSA-12AB") are not numbers.
  * Evidence numbers include the parts of dates ("2026-10-31" -> 2026, 10, 31).
  * Only list numbering ("1. ", "2) ") is exempt; small numbers get no free pass.
  * Bookkeeping in tool results -- timestamps, times of day, ids, scores -- is
    not evidence (evidence_from_results), so "as_of": "...T00:07..." cannot
    make an invented "7 orders" look supported.
"""
import json
import re
from decimal import Decimal, InvalidOperation
from typing import Dict, List, Optional

_NUMBER = re.compile(r'(?<![A-Za-z0-9-])\d+(?:,\d{3})*(?:\.\d+)?(?![A-Za-z0-9])')
_LIST_MARKER = re.compile(r'^\s*\d{1,2}[.)]\s+', re.MULTILINE)
_ANY_DIGITS = re.compile(r'\d+(?:\.\d+)?')
_TIME_OF_DAY = re.compile(r'T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?')
_NON_EVIDENCE_KEYS = {'as_of', 'created_at', 'updated_at', 'listed_since', 'score', 'top_score', 'elapsed_ms',
                      'id', 'definitions'}


def _norm_number(text: str) -> Optional[str]:
    try:
        return format(Decimal(text.replace(',', '')).normalize(), 'f')
    except InvalidOperation:
        return None


def numbers_in(text: str) -> set:
    """Standalone numbers in reply text."""
    return {n for n in (_norm_number(m) for m in _NUMBER.findall(text or '')) if n is not None}


def allowed_numbers(evidence: str) -> set:
    found = numbers_in(evidence)
    found |= {n for n in (_norm_number(m) for m in _ANY_DIGITS.findall(evidence or '')) if n is not None}
    return found


def unsupported_numbers(reply: str, evidence: str) -> List[str]:
    """Numbers in `reply` that are not in `evidence` (sorted, normalized)."""
    allowed = allowed_numbers(evidence)
    return sorted(n for n in numbers_in(_LIST_MARKER.sub('', reply or '')) if n not in allowed)


def _strip_non_evidence(value):
    if isinstance(value, dict):
        return {k: _strip_non_evidence(v) for k, v in value.items()
                if k not in _NON_EVIDENCE_KEYS and not str(k).endswith('_id') and not str(k).endswith('_ids')}
    if isinstance(value, list):
        return [_strip_non_evidence(v) for v in value]
    return value


def evidence_from_results(results: List[Dict]) -> str:
    """Tool data as evidence: facts only, ids/scores/timestamps removed, dates without times."""
    text = json.dumps([_strip_non_evidence(r) for r in results], ensure_ascii=False, default=str)
    return _TIME_OF_DAY.sub('', text)
