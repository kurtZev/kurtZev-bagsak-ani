import '../models/follow.dart';
import '../models/paginated.dart';
import 'api_service.dart';

/// Followers & following between BagsakAni accounts.
///
/// Following a shop is following the account that owns it, so the shop page
/// keeps using `/api/sellers/{id}/follow/` (see ProductService.followSeller)
/// and both read and write the same relationship on the server.
class FollowService {
  static final FollowService _instance = FollowService._internal();
  factory FollowService() => _instance;
  FollowService._internal() : _api = ApiService();

  /// A service talking to a stand-in API, for tests.
  FollowService.withApi(ApiService api) : _api = api;

  final ApiService _api;

  /// POST /api/users/{id}/follow/ — idempotent on the server.
  Future<FollowState> follow(int userId) async {
    final response = await _api.post('/api/users/$userId/follow/');
    return FollowState.fromJson(response as Map<String, dynamic>);
  }

  /// DELETE /api/users/{id}/follow/
  Future<FollowState> unfollow(int userId) async {
    final response = await _api.delete('/api/users/$userId/follow/');
    return FollowState.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/users/{id}/follow-status/ — counts plus the viewer's state.
  Future<FollowState> status(int userId) async {
    final response = await _api.get('/api/users/$userId/follow-status/');
    return FollowState.fromJson(response as Map<String, dynamic>);
  }

  /// GET /api/users/{id}/followers/ or /following/ — one page, newest
  /// follow first, optionally narrowed by name or shop name.
  Future<PaginatedResult<FollowAccount>> list(
    int userId,
    FollowListKind kind, {
    int page = 1,
    String search = '',
  }) async {
    final response = await _api.get(
      '/api/users/$userId/${kind.path}/',
      queryParams: {
        'page': page,
        if (search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    return PaginatedResult.fromResponse(response, FollowAccount.fromJson, page: page);
  }
}

final FollowService followService = FollowService();
