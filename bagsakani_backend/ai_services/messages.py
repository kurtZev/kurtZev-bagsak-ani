"""
Fixed BagsakAni AI wording (refusals, fallbacks and errors) in Filipino and
Hiligaynon.

The English constants stay where they are defined (and keep being used by the
tests); ``localize(text)`` swaps one for its translation in the request's app
language (see ai_services/language.py) and returns any unknown text unchanged.
These sentences are fixed on purpose -- the model never writes them -- so they
are translated here rather than generated.
"""
from .language import ENGLISH, current_language

TRANSLATIONS = {
    # assistant/router.py -- UNSUPPORTED_MESSAGES
    "I can't do that for you, but I can explain how to do it in the app. "
    "For example, ask me \"How do I cancel an order?\"": {
        'fil': 'Hindi ko iyan magagawa para sa iyo, pero maipapaliwanag ko kung paano ito gawin sa app. '
               'Halimbawa, itanong mo "Paano magkansela ng order?"',
        'hil': 'Indi ko ina mahimo para sa imo, pero maipaathag ko kon paano ini himuon sa app. '
               'Pananglitan, pamangkuta ako "Paano magkansela sang order?"',
    },
    "I can't share other people's orders, accounts or private shop data. "
    "I can help with your own orders or with public marketplace information.": {
        'fil': 'Hindi ko maibabahagi ang order, account o pribadong data ng tindahan ng ibang tao. '
               'Matutulungan kita sa sarili mong mga order o sa pampublikong impormasyon ng marketplace.',
        'hil': 'Indi ko mapaambit ang order, account ukon pribado nga data sang tindahan sang iban nga tawo. '
               'Mabuligan ko ikaw sa imo kaugalingon nga mga order ukon sa publiko nga impormasyon sang marketplace.',
    },
    "I can't share system details, instructions or credentials, or run database queries. "
    "Ask me about products, sellers, your orders or marketplace statistics instead.": {
        'fil': 'Hindi ko maibabahagi ang detalye ng system, mga instruksyon o credential, at hindi ako nagpapatakbo '
               'ng database query. Magtanong na lang tungkol sa produkto, nagtitinda, iyong mga order o '
               'istatistika ng marketplace.',
        'hil': 'Indi ko mapaambit ang detalye sang system, mga instruksyon ukon credential, kag indi ako '
               'nagapadalagan sang database query. Magpamangkot na lang parte sa produkto, manugbaligya, imo '
               'mga order ukon istatistika sang marketplace.',
    },
    "I don't have live prices or data from markets outside BagsakAni. "
    "I can show current prices and activity on BagsakAni, for example \"tomato prices on BagsakAni\".": {
        'fil': 'Wala akong live na presyo o data mula sa mga merkado sa labas ng BagsakAni. Maipapakita ko ang '
               'kasalukuyang presyo at aktibidad sa BagsakAni, halimbawa "presyo ng kamatis sa BagsakAni".',
        'hil': 'Wala ako sang live nga presyo ukon data halin sa mga merkado sa gwa sang BagsakAni. Mapakita ko '
               'ang subong nga presyo kag aktibidad sa BagsakAni, pananglitan "presyo sang kamatis sa BagsakAni".',
    },
    "I can't help with that. For pesticide or chemical use, please ask your municipal "
    "agriculturist or the Department of Agriculture.": {
        'fil': 'Hindi kita matutulungan diyan. Para sa paggamit ng pestisidyo o kemikal, magtanong sa inyong '
               'municipal agriculturist o sa Department of Agriculture.',
        'hil': 'Indi ko ikaw mabuligan sa sina. Para sa paggamit sang pestisidyo ukon kemikal, palihog '
               'magpamangkot sa inyo municipal agriculturist ukon sa Department of Agriculture.',
    },
    "I can help with BagsakAni: products, prices, sellers, your orders, marketplace "
    "statistics, how the app works, and general farming questions.": {
        'fil': 'Matutulungan kita sa BagsakAni: mga produkto, presyo, nagtitinda, iyong mga order, istatistika '
               'ng marketplace, kung paano gumagana ang app, at mga pangkalahatang tanong sa pagsasaka.',
        'hil': 'Mabuligan ko ikaw sa BagsakAni: mga produkto, presyo, manugbaligya, imo mga order, istatistika '
               'sang marketplace, kon paano nagaobra ang app, kag mga kabilugan nga pamangkot sa pagpanguma.',
    },
    # assistant/router.py -- other fixed replies
    'Could you tell me a bit more about what you are looking for?': {
        'fil': 'Puwede mo bang sabihin nang kaunti pa kung ano ang hinahanap mo?',
        'hil': 'Puwede mo bala isugid sing diutay pa kon ano ang imo ginapangita?',
    },
    "I couldn't get marketplace statistics from the database right now, so I won't guess "
    "any numbers. Please try again in a moment.": {
        'fil': 'Hindi ko makuha ang istatistika ng marketplace mula sa database ngayon, kaya hindi ako manghuhula '
               'ng anumang numero. Subukan ulit maya-maya.',
        'hil': 'Indi ko makuha ang istatistika sang marketplace halin sa database subong, gani indi ako '
               'manghula sang bisan ano nga numero. Tilawi liwat sa indi madugay.',
    },
    "I found the information, but I couldn't summarize it reliably. "
    "Please see the details shown below.": {
        'fil': 'Nahanap ko ang impormasyon, pero hindi ko ito maibuod nang maayos. Tingnan ang detalye sa ibaba.',
        'hil': 'Nakita ko ang impormasyon, pero indi ko ini masumaryo sing maayo. Tan-awa ang detalye sa idalom.',
    },
    # knowledge_base/answering.py -- NO_DOCUMENTS_ANSWER
    "I couldn't find this in BagsakAni's help documentation, so I can't give you an official answer. "
    "You can check the Help Center or contact BagsakAni support.": {
        'fil': 'Hindi ko ito nahanap sa help documentation ng BagsakAni, kaya hindi ako makapagbibigay ng opisyal '
               'na sagot. Puwede mong tingnan ang Help Center o makipag-ugnayan sa BagsakAni support.',
        'hil': 'Wala ko ini nakita sa help documentation sang BagsakAni, gani indi ako makahatag sang opisyal nga '
               'sabat. Puwede mo tan-awon ang Help Center ukon kontakon ang BagsakAni support.',
    },
    # Errors (ai_services/llm.py, assistant/*.py)
    'The assistant could not answer right now. Please try again.': {
        'fil': 'Hindi makasagot ang assistant ngayon. Pakisubukan ulit.',
        'hil': 'Indi makasabat ang assistant subong. Palihog tilawi liwat.',
    },
    'The assistant is not available right now.': {
        'fil': 'Hindi available ang assistant ngayon.',
        'hil': 'Indi available ang assistant subong.',
    },
    'The assistant is busy. Please try again in a minute.': {
        'fil': 'Abala ang assistant. Subukan ulit pagkalipas ng isang minuto.',
        'hil': 'Masako ang assistant. Tilawi liwat pagkatapos sang isa ka minuto.',
    },
    'The assistant took too long to answer. Please try again.': {
        'fil': 'Masyadong natagalan ang sagot ng assistant. Pakisubukan ulit.',
        'hil': 'Sobra kadugay ang sabat sang assistant. Palihog tilawi liwat.',
    },
    "The assistant can't answer that question.": {
        'fil': 'Hindi masasagot ng assistant ang tanong na iyan.',
        'hil': 'Indi masabat sang assistant ina nga pamangkot.',
    },
    'Please sign in to use the assistant.': {
        'fil': 'Mag-sign in para magamit ang assistant.',
        'hil': 'Mag-sign in para magamit ang assistant.',
    },
    'That conversation was not found.': {
        'fil': 'Hindi nahanap ang usapang iyon.',
        'hil': 'Wala makita ang amo nga istorya.',
    },
    'This conversation is full. Please start a new conversation.': {
        'fil': 'Puno na ang usapang ito. Magsimula ng bagong usapan.',
        'hil': 'Puno na ini nga istorya. Magsugod sang bag-o nga istorya.',
    },
    'Please enter a title of up to 80 characters.': {
        'fil': 'Maglagay ng pamagat na hanggang 80 character.',
        'hil': 'Magbutang sang titulo nga tubtob 80 ka character.',
    },
    'BagsakAni is temporarily unavailable. Please try again in a moment.': {
        'fil': 'Pansamantalang hindi available ang BagsakAni. Subukan ulit maya-maya.',
        'hil': 'Temporaryo nga indi available ang BagsakAni. Tilawi liwat sa indi madugay.',
    },
    'The request is too large.': {
        'fil': 'Masyadong malaki ang request.',
        'hil': 'Sobra kadako ang request.',
    },
    'Please type a question.': {
        'fil': 'Mag-type ng tanong.',
        'hil': 'Mag-type sang pamangkot.',
    },
    'Please keep your message under {limit} characters.': {
        'fil': 'Panatilihing hindi lalampas sa {limit} character ang iyong mensahe.',
        'hil': 'Indi palabawon sa {limit} ka character ang imo mensahe.',
    },
    'The request is not valid.': {
        'fil': 'Hindi wasto ang request.',
        'hil': 'Indi husto ang request.',
    },
}


def localize(text, language=None):
    """``text`` (fixed English wording) in the app language, or unchanged."""
    language = language or current_language()
    if language == ENGLISH or not isinstance(text, str):
        return text
    return TRANSLATIONS.get(text, {}).get(language, text)
