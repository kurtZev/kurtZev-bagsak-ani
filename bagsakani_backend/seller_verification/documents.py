"""
The Philippine IDs a seller may verify with.

Every entry is a document listed for the Philippines in ID Analyzer's
supported-documents catalogue (https://www.idanalyzer.com/supporteddocuments.php).
``provider_type`` is ID Analyzer's document type letter (P passport,
D driver's license, I identity card), sent as ``restrictType`` so a different
kind of document is flagged by the provider itself.

Which authenticity checks run (security features, check digits, MRZ, barcode)
depends on the document and its version, and is decided by ID Analyzer: no
check -- the PhilSys QR code included -- is required here for any document.
"""
from dataclasses import dataclass

EXPECTED_COUNTRY = 'PH'


@dataclass(frozen=True)
class SupportedDocument:
    code: str
    label: str
    provider_type: str
    # The back carries data on this card; the app asks for it (optional).
    has_back: bool


SUPPORTED_DOCUMENTS = (
    SupportedDocument('PH_NATIONAL_ID', 'Philippine National ID (PhilSys card)', 'I', True),
    SupportedDocument('PH_EPHILID', 'ePhilID / e-National ID', 'I', False),
    SupportedDocument('PH_DRIVERS_LICENSE', "LTO Driver's License", 'D', True),
    SupportedDocument('PH_PASSPORT', 'Philippine Passport', 'P', False),
    SupportedDocument('PH_UMID', 'UMID card', 'I', True),
    SupportedDocument('PH_PRC_ID', 'PRC Professional ID', 'I', True),
    SupportedDocument('PH_POSTAL_ID', 'Postal ID', 'I', False),
    SupportedDocument('PH_SSS_ID', 'SSS ID', 'I', False),
)

DOCUMENTS_BY_CODE = {doc.code: doc for doc in SUPPORTED_DOCUMENTS}
DOCUMENT_TYPE_CHOICES = [(doc.code, doc.label) for doc in SUPPORTED_DOCUMENTS]


def get_document(code):
    return DOCUMENTS_BY_CODE.get(code)


def as_api_list():
    return [
        {'code': doc.code, 'label': doc.label, 'has_back': doc.has_back}
        for doc in SUPPORTED_DOCUMENTS
    ]
