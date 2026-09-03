import 'package:flutter_test/flutter_test.dart';
import 'package:bagsak_ani/models/product.dart';
import 'package:bagsak_ani/models/category.dart';
import 'package:bagsak_ani/models/seller.dart';

void main() {
  group('Product Model Serialization & Compatibility Tests', () {
    test('Product parses full API JSON with nested seller and category', () {
      final json = {
        'id': 42,
        'name': 'Baguio Fresh Strawberry',
        'description': 'Sweet organic strawberries freshly harvested',
        'price': '150.00',
        'quantity': '25.00',
        'unit': 'box',
        'image': 'http://127.0.0.1:8000/media/products/strawberry.jpg',
        'is_available': true,
        'category': {
          'id': 2,
          'name': 'Fruits',
          'image': null,
        },
        'seller': {
          'id': 5,
          'shop_name': 'La Trinidad Berry Farm',
          'address': 'La Trinidad, Benguet',
          'phone': '09181234567',
        },
        'created_at': '2026-09-01T10:00:00Z',
      };

      final product = Product.fromJson(json);

      expect(product.id, equals(42));
      expect(product.name, equals('Baguio Fresh Strawberry'));
      expect(product.price, equals(150.00));
      expect(product.quantity, equals(25.00));
      expect(product.unit, equals('box'));
      expect(product.sellerName, equals('La Trinidad Berry Farm'));
      expect(product.seller, equals('La Trinidad Berry Farm'));
      expect(product.sellerId, equals(5));
      expect(product.sellerLocation, equals('La Trinidad, Benguet'));
      expect(product.category, equals('Fruits'));
      expect(product.categoryId, equals(2));
      expect(product.isAvailable, isTrue);
      expect(product.isActive, isTrue);
      expect(product.stockQty, equals(25));
      expect(product.pricePerUnit, equals(150.00));
    });

    test('Product toJson generates correct API payload', () {
      final product = Product(
        name: 'Crispy Broccoli',
        description: 'Green fresh broccoli',
        price: 95.0,
        quantity: 50.0,
        unit: 'kg',
        category: 'Vegetables',
        categoryId: 1,
        isAvailable: true,
      );

      final json = product.toJson();

      expect(json['name'], equals('Crispy Broccoli'));
      expect(json['price'], equals('95.00'));
      expect(json['quantity'], equals('50.00'));
      expect(json['unit'], equals('kg'));
      expect(json['category_id'], equals(1));
      expect(json['is_available'], isTrue);
    });

    test('Category model parses API JSON correctly', () {
      final json = {
        'id': 1,
        'name': 'Vegetables',
        'description': 'Fresh vegetables from highland farms',
        'image': null,
        'is_active': true,
      };

      final category = Category.fromJson(json);

      expect(category.id, equals(1));
      expect(category.name, equals('Vegetables'));
      expect(category.isActive, isTrue);
    });

    test('Seller model parses API JSON correctly', () {
      final json = {
        'id': 3,
        'shop_name': 'Benguet Farm Produce',
        'description': 'Direct farm seller in Benguet',
        'phone': '09191234567',
        'address': 'Tublay, Benguet',
        'shop_image': null,
        'rating': '4.9',
      };

      final seller = Seller.fromJson(json);

      expect(seller.id, equals(3));
      expect(seller.shopName, equals('Benguet Farm Produce'));
      expect(seller.phone, equals('09191234567'));
      expect(seller.address, equals('Tublay, Benguet'));
    });
  });
}
