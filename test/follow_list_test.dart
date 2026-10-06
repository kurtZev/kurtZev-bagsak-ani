import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/models/follow.dart';
import 'package:bagsak_ani/models/seller.dart';
import 'package:bagsak_ani/screens/social/follow_list_screen.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/services/follow_service.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/app_theme.dart';
import 'package:bagsak_ani/widgets/app_snackbar.dart';

Map<String, dynamic> _row(int id, {bool following = false, int? sellerId, String? name}) => {
      'id': id,
      'name': name ?? 'Person $id',
      'profile_image': null,
      'seller_id': sellerId,
      'is_verified_seller': sellerId != null,
      'is_following': following,
      'is_self': false,
    };

/// Answers the /api/users/{id}/... endpoints the way Django does, 20 per page.
class FakeFollowApi implements ApiService {
  List<Map<String, dynamic>> rows;
  final List<Map<String, dynamic>> listRequests = [];
  final List<String> writes = [];
  Object? listError;
  Object? writeError;

  FakeFollowApi(this.rows);

  @override
  Future<dynamic> get(String endpoint, {Map<String, dynamic>? queryParams}) async {
    final params = queryParams ?? const <String, dynamic>{};
    listRequests.add(Map<String, dynamic>.from(params));
    if (listError != null) throw listError!;
    final search = (params['search'] ?? '').toString().toLowerCase();
    final matching = rows.where((r) => (r['name'] as String).toLowerCase().contains(search)).toList();
    final page = int.tryParse('${params['page'] ?? 1}') ?? 1;
    final start = (page - 1) * 20;
    final slice = matching.skip(start).take(20).toList();
    return {
      'count': matching.length,
      'next': start + 20 < matching.length ? 'https://api.example/?page=${page + 1}' : null,
      'previous': null,
      'results': slice,
    };
  }

  Map<String, dynamic> _state(String endpoint, bool following) {
    final id = int.parse(RegExp(r'/api/users/(\d+)/').firstMatch(endpoint)!.group(1)!);
    return {'user_id': id, 'is_following': following, 'followers_count': 1, 'following_count': 0};
  }

  @override
  Future<dynamic> post(String endpoint, {dynamic body, Duration timeout = const Duration(seconds: 15)}) async {
    writes.add('POST $endpoint');
    if (writeError != null) throw writeError!;
    return _state(endpoint, true);
  }

  @override
  Future<dynamic> delete(String endpoint, {dynamic body}) async {
    writes.add('DELETE $endpoint');
    if (writeError != null) throw writeError!;
    return _state(endpoint, false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  FakeFollowApi api, {
  FollowListKind kind = FollowListKind.followers,
  AppPalette palette = AppPalette.light,
}) async {
  AppColors.usePalette(palette);
  addTearDown(() => AppColors.usePalette(AppPalette.light));
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: palette.brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    builder: (context, child) => AppToastHost(child: child ?? const SizedBox.shrink()),
    home: FollowListScreen(
      userId: 7,
      kind: kind,
      ownerName: 'Maria Farm',
      service: FollowService.withApi(api),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('models', () {
    test('FollowAccount and FollowState read the backend payload', () {
      final account = FollowAccount.fromJson(_row(3, following: true, sellerId: 9, name: 'Maria Farm'));
      expect(account.id, 3);
      expect(account.name, 'Maria Farm');
      expect(account.sellerId, 9);
      expect(account.hasShop, isTrue);
      expect(account.isFollowing, isTrue);
      expect(account.copyWith(isFollowing: false).isFollowing, isFalse);

      final state = FollowState.fromJson(
        {'user_id': 3, 'is_following': true, 'followers_count': 125, 'following_count': 48},
      );
      expect(state.followersCount, 125);
      expect(state.followingCount, 48);
    });

    test('Seller knows its owner account from the nested user', () {
      final seller = Seller.fromJson({'id': 12, 'shop_name': 'Shop', 'user': {'id': 40}});
      expect(seller.userId, 40);
      expect(seller.copyWith(followingCount: 3).userId, 40);
      expect(Seller.fromJson({'id': 12, 'shop_name': 'Shop'}).userId, isNull);
    });
  });

  group('FollowListScreen', () {
    testWidgets('lists accounts with the right button state', (tester) async {
      final api = FakeFollowApi([_row(1, following: true, name: 'Juan Dela Cruz'), _row(2, name: 'Maria Santos')]);
      await _pump(tester, api);

      expect(find.text('Followers'), findsOneWidget);
      expect(find.text('Juan Dela Cruz'), findsOneWidget);
      expect(find.text('Following'), findsOneWidget);
      expect(find.text('Follow'), findsOneWidget);
    });

    testWidgets('empty followers and following states', (tester) async {
      await _pump(tester, FakeFollowApi([]));
      expect(find.text('No followers yet'), findsOneWidget);

      await _pump(tester, FakeFollowApi([]), kind: FollowListKind.following);
      expect(find.text('Not following anyone yet'), findsOneWidget);
    });

    testWidgets('Follow updates the row from the server answer', (tester) async {
      final api = FakeFollowApi([_row(2, name: 'Maria Santos')]);
      await _pump(tester, api);

      await tester.tap(find.text('Follow'));
      await tester.pumpAndSettle();

      expect(api.writes, ['POST /api/users/2/follow/']);
      expect(find.text('Following'), findsOneWidget);
    });

    testWidgets('unfollow asks first, and Cancel changes nothing', (tester) async {
      final api = FakeFollowApi([_row(1, following: true, name: 'Juan Dela Cruz')]);
      await _pump(tester, api);

      await tester.tap(find.text('Following'));
      await tester.pumpAndSettle();
      expect(find.text('Unfollow Juan Dela Cruz?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.writes, isEmpty);
      expect(find.text('Following'), findsOneWidget);

      await tester.tap(find.text('Following'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unfollow'));
      await tester.pumpAndSettle();
      expect(api.writes, ['DELETE /api/users/1/follow/']);
      expect(find.text('Follow'), findsOneWidget);
    });

    testWidgets('a failed follow is put back and explained', (tester) async {
      final api = FakeFollowApi([_row(2, name: 'Maria Santos')])..writeError = NetworkException();
      await _pump(tester, api);

      await tester.tap(find.text('Follow'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Follow'), findsOneWidget);
      expect(find.text('No connection. Check your internet and try again.'), findsOneWidget);
    });

    testWidgets('search asks the server with the typed text', (tester) async {
      final api = FakeFollowApi([_row(1, name: 'Juan Dela Cruz'), _row(2, name: 'Maria Santos')]);
      await _pump(tester, api);

      await tester.enterText(find.byType(TextField), 'maria');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(api.listRequests.last['search'], 'maria');
      expect(find.text('Maria Santos'), findsOneWidget);
      expect(find.text('Juan Dela Cruz'), findsNothing);

      await tester.enterText(find.byType(TextField), 'nobody');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsOneWidget);
    });

    testWidgets('loads the next page at the end of the list', (tester) async {
      final api = FakeFollowApi([for (var i = 1; i <= 25; i++) _row(i)]);
      await _pump(tester, api);

      await tester.dragUntilVisible(
        find.text('Person 25'),
        find.byType(ListView),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();

      expect(api.listRequests.map((r) => r['page']), containsAll([1, 2]));
      expect(find.text('Person 25'), findsOneWidget);
    });

    testWidgets('offline and error states retry', (tester) async {
      final api = FakeFollowApi([_row(1)])..listError = NetworkException();
      await _pump(tester, api);
      expect(find.text('You are offline'), findsOneWidget);

      api.listError = null;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Person 1'), findsOneWidget);
    });

    testWidgets('a removed account says so', (tester) async {
      final api = FakeFollowApi([])..listError = ApiException('Not found.', statusCode: 404);
      await _pump(tester, api);
      expect(find.text('This account is no longer available'), findsOneWidget);
    });

    testWidgets('renders in dark mode too', (tester) async {
      final api = FakeFollowApi([_row(1, following: true, sellerId: 4, name: 'Maria Farm')]);
      await _pump(tester, api, palette: AppPalette.dark);
      expect(tester.takeException(), isNull);
      expect(find.text('Shop'), findsOneWidget);
    });
  });
}
