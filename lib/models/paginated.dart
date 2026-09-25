/// One page of a list endpoint, plus what the caller needs to ask for more.
///
/// The Django list endpoints answer with DRF's page envelope:
///
///     {"count": 137, "next": "...?page=3", "previous": "...", "results": [...]}
///
/// They used to answer with a bare array holding the entire matching set, and
/// several of them still do — the category list and the featured row are
/// deliberately complete. [PaginatedResult.fromResponse] accepts both, so a
/// bare array reads as a single complete page with [hasMore] false, and a
/// screen written against this type behaves correctly either way.
class PaginatedResult<T> {
  /// The rows on this page, in the order the server ranked them.
  final List<T> items;

  /// Total number of rows matching the request across every page. Null when
  /// the endpoint answered with a bare array and never reported a total.
  final int? totalCount;

  /// The page just fetched, 1-based.
  final int page;

  /// Whether the server offered a following page.
  final bool hasMore;

  const PaginatedResult({
    required this.items,
    required this.page,
    required this.hasMore,
    this.totalCount,
  });

  /// An empty final page — used when a request fails softly or a body arrives
  /// in a shape neither branch below recognises.
  const PaginatedResult.empty({this.page = 1})
      : items = const [],
        totalCount = 0,
        hasMore = false;

  /// The next page number to request, or null when this is the last page.
  int? get nextPage => hasMore ? page + 1 : null;

  bool get isEmpty => items.isEmpty;

  /// Reads either response shape.
  ///
  /// [parse] converts one row; [page] is the page that was requested, which
  /// the envelope itself does not carry.
  static PaginatedResult<T> fromResponse<T>(
    dynamic response,
    T Function(Map<String, dynamic>) parse, {
    int page = 1,
  }) {
    List<T> parseRows(List raw) => raw
        .whereType<Map<String, dynamic>>()
        .map(parse)
        .toList(growable: false);

    // Paginated envelope.
    if (response is Map && response['results'] is List) {
      final rows = parseRows(response['results'] as List);
      final count = response['count'];
      return PaginatedResult<T>(
        items: rows,
        page: page,
        // `next` is an absolute URL, or null on the last page. The page number
        // is tracked here rather than parsed back out of that URL, so the
        // client never has to trust a host the backend put in the body.
        hasMore: response['next'] != null,
        totalCount: count is int ? count : int.tryParse('$count'),
      );
    }

    // Unpaginated endpoint: the whole set arrived at once.
    if (response is List) {
      final rows = parseRows(response);
      return PaginatedResult<T>(
        items: rows,
        page: page,
        hasMore: false,
        totalCount: rows.length,
      );
    }

    return PaginatedResult<T>.empty(page: page);
  }
}
