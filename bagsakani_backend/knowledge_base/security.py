"""
Guards that keep secrets and private files out of the knowledge base.

Two layers:
  1. Path rules: only .md / .markdown / .txt / .pdf files inside the
     documents folder are accepted, and names that look like environment,
     key or credential files are refused even with an allowed extension.
  2. Content scan: extracted text that looks like it contains a credential
     (private keys, API keys, tokens, database URLs with a password) is
     refused as a whole document.

Matched values are never logged or returned; only the rule name is.
"""
import re
from pathlib import Path

ALLOWED_EXTENSIONS = {'.md': 'md', '.markdown': 'md', '.txt': 'txt', '.pdf': 'pdf'}

_FORBIDDEN_NAME_PATTERNS = [
    re.compile(p, re.IGNORECASE) for p in (
        r'^\.env',                 # .env, .env.local, .env.render.local
        r'(^|[._-])env([._-]|$)',  # prod.env, env.txt
        r'secret',
        r'credential',
        r'passwd',
        r'private[._-]?key',
        r'api[._-]?keys?([._-]|$)',
        r'service[._-]?account',
        r'firebase[._-]?adminsdk',
        r'^id_(rsa|dsa|ecdsa|ed25519)',
        r'\.(pem|key|p12|pfx|crt|cer|jks|keystore)$',
    )
]

_SECRET_PATTERNS = [
    ('private_key', re.compile(r'-----BEGIN [A-Z ]*PRIVATE KEY-----')),
    ('google_api_key', re.compile(r'\bAIza[0-9A-Za-z_\-]{35}\b')),
    ('aws_access_key', re.compile(r'\b(AKIA|ASIA)[0-9A-Z]{16}\b')),
    ('openai_style_key', re.compile(r'\bsk-[A-Za-z0-9_\-]{20,}\b')),
    ('github_token', re.compile(r'\bgh[pousr]_[A-Za-z0-9]{30,}\b')),
    ('jwt', re.compile(r'\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\b')),
    ('database_url_with_password', re.compile(r'\b(postgres(ql)?|mysql|redis|rediss|mongodb(\+srv)?)://[^\s:/@]+:[^\s@]+@')),
    ('assigned_secret', re.compile(
        r'(?i)(api[_-]?key|secret[_-]?key|access[_-]?key|client[_-]?secret|auth[_-]?token|'
        r'signing[_-]?key|encryption[_-]?key|password)\s*[:=]\s*["\']?[A-Za-z0-9_\-/+=.]{16,}'
    )),
]


class ForbiddenDocumentError(Exception):
    """The file must not be ingested. The message is safe to print."""


def file_type_for(path: Path) -> str:
    """'md', 'txt' or 'pdf'; raises ForbiddenDocumentError for anything else."""
    file_type = ALLOWED_EXTENSIONS.get(path.suffix.lower())
    if file_type is None:
        raise ForbiddenDocumentError(f'Unsupported file type "{path.suffix or "(none)"}".')
    return file_type


def check_path(path: Path, root: Path) -> Path:
    """
    Returns the resolved path when it may be ingested, else raises.
    The file must sit inside `root` (after resolving symlinks), must not be
    hidden or inside a hidden folder, and must not look like a secret file.
    """
    resolved = path.resolve()
    root = root.resolve()
    try:
        relative = resolved.relative_to(root)
    except ValueError:
        raise ForbiddenDocumentError('The file is outside the knowledge-base documents folder.')

    for part in relative.parts:
        if part.startswith('.') or part.startswith('_'):
            raise ForbiddenDocumentError('Hidden or underscore-prefixed files and folders are not ingested.')

    name = resolved.name
    for pattern in _FORBIDDEN_NAME_PATTERNS:
        if pattern.search(name):
            raise ForbiddenDocumentError('The file name looks like a secret or credential file.')

    file_type_for(resolved)
    return resolved


def find_secret(text: str):
    """Name of the first credential-like pattern found in `text`, or None."""
    for rule, pattern in _SECRET_PATTERNS:
        if pattern.search(text or ''):
            return rule
    return None
