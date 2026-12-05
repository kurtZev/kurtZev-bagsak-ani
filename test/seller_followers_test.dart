import 'package:flutter_test/flutter_test.dart';

import 'package:bagsak_ani/models/nearby_store.dart';
import 'package:bagsak_ani/models/seller.dart';

Map<String, dynamic> _sellerJson({
  Object? followersCount,
  bool isFollowing = false,
  String description = '',
}) =>
    {
      'id': 12,
      'shop_name': 'renren',
      'description': description,
      'address': 'Banate',
      'followers_count': followersCount,
      'is_following': isFollowing,
    };

void main() {
  group('Follower count formatting', () {
    test('an unknown count renders an em dash, never a number', () {
      expect(followersLabel(null), '— followers');
    });

    test('zero followers reads "0 followers"', () {
      expect(followersLabel(0), '0 followers');
    });

    test('one follower is singular', () {
      expect(followersLabel(1), '1 follower');
    });

    test('many followers are plural and exact', () {
      expect(followersLabel(2), '2 followers');
      expect(followersLabel(128), '128 followers');
      expect(followersLabel(999), '999 followers');
    });

    test('large counts keep every digit, separated only for readability', () {
      expect(followersLabel(1204), '1,204 followers');
      expect(followersLabel(1000000), '1,000,000 followers');
      expect(formatFollowerCount(1204), '1,204');
    });

    test('counts are never rounded or abbreviated', () {
      for (final count in [1200, 1250, 12345, 1000]) {
        final label = followersLabel(count);
        expect(label.toLowerCase(), isNot(contains('k')));
        expect(label, isNot(contains('+')));
        expect(label, contains(formatFollowerCount(count)));
      }
    });
  });

  group('Seller follower parsing', () {
    test('reads the exact count and follow state from the payload', () {
      final seller = Seller.fromJson(
        _sellerJson(followersCount: 3, isFollowing: true),
      );

      expect(seller.followersCount, 3);
      expect(seller.isFollowing, isTrue);
      expect(seller.followersLabelText, '3 followers');
    });

    test('zero stays zero rather than becoming unknown', () {
      final seller = Seller.fromJson(_sellerJson(followersCount: 0));

      expect(seller.followersCount, 0);
      expect(seller.followersLabelText, '0 followers');
    });

    test('a missing count stays unknown instead of defaulting to a number', () {
      final seller = Seller.fromJson({'id': 12, 'shop_name': 'renren'});

      expect(seller.followersCount, isNull);
      expect(seller.isFollowing, isFalse);
      expect(seller.followersLabelText, '— followers');
    });

    test('copyWith replaces the count with the server figure', () {
      final seller = Seller.fromJson(_sellerJson(followersCount: 3));

      final reconciled = seller.copyWith(followersCount: 4, isFollowing: true);

      expect(reconciled.followersCount, 4);
      expect(reconciled.isFollowing, isTrue);
      expect(reconciled.shopName, seller.shopName);
      expect(reconciled.description, seller.description);
    });

    test('the follow endpoint payload is the authoritative state', () {
      final state = SellerFollowState.fromJson({
        'seller_id': 12,
        'followers_count': 1,
        'is_following': true,
      });

      expect(state.sellerId, 12);
      expect(state.followersCount, 1);
      expect(state.isFollowing, isTrue);
    });
  });

  group('Shop bio', () {
    test('is exactly what the seller wrote', () {
      final seller = Seller.fromJson(
        _sellerJson(description: 'Sari-sari store sa Banate.'),
      );

      expect(seller.bio, 'Sari-sari store sa Banate.');
      expect(seller.hasBio, isTrue);
    });

    test('an empty bio renders nothing', () {
      final seller = Seller.fromJson(_sellerJson(description: ''));

      expect(seller.bio, isEmpty);
      expect(seller.hasBio, isFalse);
    });

    test('a whitespace-only bio counts as empty', () {
      final seller = Seller.fromJson(_sellerJson(description: '   \n  '));

      expect(seller.bio, isEmpty);
      expect(seller.hasBio, isFalse);
    });

    test('a missing bio is empty, never filler copy', () {
      final seller = Seller.fromJson({'id': 12, 'shop_name': 'renren'});

      expect(seller.bio, isEmpty);
      expect(seller.hasBio, isFalse);
    });
  });

  group('Nearby store follower and bio fields', () {
    test('carry the same real values as the shop page', () {
      final store = NearbyStore.tryFromJson({
        'id': 12,
        'store_name': 'renren',
        'latitude': '10.917000',
        'longitude': '122.816000',
        'description': '  Sari-sari store sa Banate.  ',
        'followers_count': 1,
        'is_following': true,
      });

      expect(store, isNotNull);
      expect(store!.followersCount, 1);
      expect(store.isFollowing, isTrue);
      expect(store.followersLabelText, '1 follower');
      expect(store.bio, 'Sari-sari store sa Banate.');
    });

    test('an absent count stays unknown', () {
      final store = NearbyStore.tryFromJson({
        'id': 12,
        'store_name': 'renren',
        'latitude': '10.917000',
        'longitude': '122.816000',
      });

      expect(store!.followersCount, isNull);
      expect(store.followersLabelText, '— followers');
    });
  });
}
