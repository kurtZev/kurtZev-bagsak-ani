import 'package:bagsak_ani/models/order.dart';
import 'package:bagsak_ani/services/api_service.dart';
import 'package:bagsak_ani/utils/dates.dart';
import 'package:bagsak_ani/utils/error_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('order status wording', () {
    test('the ready step is worded for how the order is handed over', () {
      expect(OrderProgress.readyLabel('DELIVERY'), 'On the way');
      expect(OrderProgress.readyLabel('MEET_UP'), 'Ready to meet');
      expect(OrderProgress.readyLabel('PICKUP'), 'Ready for pickup');
      expect(OrderProgress.stepsFor('MEET_UP'),
          ['Ordered', 'Preparing', 'Ready to meet', 'Received']);
    });

    test('a meet-up order the seller has handed over is never "Shipped"', () {
      final label = OrderProgress.sellerLabel('TO_RECEIVE', transactionMethod: 'MEET_UP');
      expect(label, 'Ready to meet');
      expect(OrderProgress.readyAction('MEET_UP'), 'Ready to meet');
      expect(OrderProgress.readyAction('DELIVERY'), 'Send for delivery');
    });

    test('buyer filter names use plain words, not To Pay / To Ship', () {
      expect(OrderStatus.values.map((s) => s.label),
          ['Waiting', 'Preparing', 'Ready', 'Completed', 'Cancelled']);
    });
  });

  group('friendlyError', () {
    test("keeps the server's own plain message", () {
      expect(friendlyError(ApiException('This product is out of stock.'), 'fallback'),
          'This product is out of stock.');
    });

    test('never shows program output', () {
      expect(friendlyError(ApiException('FormatException: Unexpected character'), 'Try again.'),
          'Try again.');
      expect(friendlyError(StateError('boom'), 'Try again.'), 'Try again.');
      expect(friendlyError(ApiException('<!DOCTYPE html><html>'), 'Try again.'), 'Try again.');
    });
  });

  group('dates', () {
    test('use the month name so day and month cannot be swapped', () {
      expect(formatDate(DateTime(2026, 10, 4)), 'Oct 4, 2026');
      expect(formatShortDate(DateTime(2026, 4, 10)), 'Apr 10');
    });
  });
}
