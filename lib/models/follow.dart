import '../utils/media_url.dart';
import 'seller.dart' show parseFollowersCount;
import 'package:bagsak_ani/localization/l10n.dart';

int? _parseId(dynamic raw) {
  if (raw is int) return raw;
  return int.tryParse(raw?.toString() ?? '');
}

/// Which list of an account to show.
enum FollowListKind {
  followers,
  following;

  /// The path segment under `/api/users/{id}/`.
  String get path => name;

  String get title => this == FollowListKind.followers ? l10n.followers : l10n.following;
}

/// An account's follow figures as the backend reports them, returned by
/// `/api/users/{id}/follow/` and `/api/users/{id}/follow-status/`.
///
/// Every screen replaces its own figures with these after a follow or
/// unfollow, so the server stays the source of truth.
class FollowState {
  final int userId;
  final bool isFollowing;
  final int followersCount;
  final int followingCount;

  const FollowState({
    required this.userId,
    required this.isFollowing,
    required this.followersCount,
    required this.followingCount,
  });

  factory FollowState.fromJson(Map<String, dynamic> json) {
    return FollowState(
      userId: _parseId(json['user_id']) ?? 0,
      isFollowing: json['is_following'] == true,
      followersCount: parseFollowersCount(json['followers_count']) ?? 0,
      followingCount: parseFollowersCount(json['following_count']) ?? 0,
    );
  }
}

/// One row of a followers / following list. Only the public fields the
/// backend sends: name, picture and the shop link — never contact details.
class FollowAccount {
  final int id;

  /// The shop name for an approved seller, otherwise the account name.
  final String name;

  /// Loadable picture URL, or empty for the blank avatar.
  final String profileImage;

  /// The account's public shop, when it has one. Rows with a shop open it.
  final int? sellerId;

  final bool isVerifiedSeller;

  /// Whether the signed-in viewer follows this account.
  final bool isFollowing;

  /// This row is the viewer's own account (no Follow button on it).
  final bool isSelf;

  const FollowAccount({
    required this.id,
    required this.name,
    this.profileImage = '',
    this.sellerId,
    this.isVerifiedSeller = false,
    this.isFollowing = false,
    this.isSelf = false,
  });

  bool get hasShop => sellerId != null;

  FollowAccount copyWith({bool? isFollowing}) {
    return FollowAccount(
      id: id,
      name: name,
      profileImage: profileImage,
      sellerId: sellerId,
      isVerifiedSeller: isVerifiedSeller,
      isFollowing: isFollowing ?? this.isFollowing,
      isSelf: isSelf,
    );
  }

  factory FollowAccount.fromJson(Map<String, dynamic> json) {
    return FollowAccount(
      id: _parseId(json['id']) ?? 0,
      name: json['name']?.toString() ?? '',
      profileImage: resolveMediaUrl(json['profile_image']?.toString()),
      sellerId: _parseId(json['seller_id']),
      isVerifiedSeller: json['is_verified_seller'] == true,
      isFollowing: json['is_following'] == true,
      isSelf: json['is_self'] == true,
    );
  }
}
