import 'cart_item.dart';
import 'address.dart';
import 'geo_point.dart';
import 'product.dart';
import 'review.dart';
import 'package:bagsak_ani/localization/l10n.dart';

enum OrderStatus { toPay, toShip, toReceive, completed, cancelled }

extension OrderStatusLabel on OrderStatus {
  String get label {
    switch (this) {
      // Short names for the filter tabs, in words a buyer uses. Payment is
      // in person, so TO_PAY means the seller has not accepted yet.
      case OrderStatus.toPay:
        return l10n.waiting;
      case OrderStatus.toShip:
        return l10n.preparing;
      case OrderStatus.toReceive:
        return l10n.ready;
      case OrderStatus.completed:
        return l10n.completed;
      case OrderStatus.cancelled:
        return l10n.cancelled;
    }
  }

  static OrderStatus fromString(String? status) {
    if (status == null) return OrderStatus.toShip;
    final clean = status.replaceAll('_', '').replaceAll(' ', '').toLowerCase();
    switch (clean) {
      case 'topay':
        return OrderStatus.toPay;
      case 'toship':
        return OrderStatus.toShip;
      case 'toreceive':
        return OrderStatus.toReceive;
      case 'completed':
        return OrderStatus.completed;
      case 'cancelled':
      case 'canceled':
        return OrderStatus.cancelled;
      default:
        return OrderStatus.toShip;
    }
  }
}

/// The one order progress track every buyer and seller tracker draws from.
///
/// Each step is exactly one stored backend status, in order, so no step can
/// ever be ticked ahead of what the order really is:
///   Ordered   = PREORDER / TO_PAY
///   Preparing = TO_SHIP
///   Ready     = TO_RECEIVE (worded per method, see [readyLabel])
///   Received  = COMPLETED
/// A CANCELLED order stays on its first step and is shown as cancelled.
class OrderProgress {
  OrderProgress._();

  static List<String> get steps => [l10n.ordered, l10n.preparing, l10n.ready, l10n.received];

  /// The steps for one order, with the third step worded for how the buyer
  /// gets it: most orders are a meet-up or a pickup, not a delivery.
  static List<String> stepsFor(String transactionMethod) =>
      [l10n.ordered, l10n.preparing, readyLabel(transactionMethod), l10n.received];

  /// What TO_RECEIVE means for this order's method.
  static String readyLabel(String transactionMethod) {
    switch (transactionMethod.toUpperCase()) {
      case 'DELIVERY':
        return l10n.onTheWay;
      case 'PICKUP':
        return l10n.readyForPickup;
      case 'MEET_UP':
        return l10n.readyToMeet;
      default:
        return l10n.ready;
    }
  }

  /// The seller's button that moves a prepared order to TO_RECEIVE.
  static String readyAction(String transactionMethod) {
    switch (transactionMethod.toUpperCase()) {
      case 'DELIVERY':
        return l10n.sendForDelivery;
      case 'PICKUP':
        return l10n.readyForPickup;
      case 'MEET_UP':
        return l10n.readyToMeet;
      default:
        return l10n.markAsReady;
    }
  }

  /// Index of the current step for a raw backend status (e.g. "TO_SHIP").
  static int indexOfRaw(String? status) {
    switch ((status ?? '').toUpperCase()) {
      case 'TO_SHIP':
        return 1;
      case 'TO_RECEIVE':
        return 2;
      case 'COMPLETED':
        return 3;
      default:
        return 0;
    }
  }

  /// Index of the current step for a parsed [Order].
  static int indexOf(Order order) {
    if (order.awaitingHarvest) return 0;
    switch (order.status) {
      case OrderStatus.toPay:
      case OrderStatus.cancelled:
        return 0;
      case OrderStatus.toShip:
        return 1;
      case OrderStatus.toReceive:
        return 2;
      case OrderStatus.completed:
        return 3;
    }
  }

  /// Short status label shared by the seller's list, dashboard and details.
  /// Pass the order's [transactionMethod] to word the ready step for it.
  static String sellerLabel(String? status, {String transactionMethod = ''}) {
    switch ((status ?? '').toUpperCase()) {
      case 'PREORDER':
        return l10n.preOrder;
      case 'TO_PAY':
        return l10n.sellerWaitingForPayment;
      case 'TO_SHIP':
        return l10n.preparing;
      case 'TO_RECEIVE':
        return readyLabel(transactionMethod);
      case 'COMPLETED':
        return l10n.completed;
      case 'CANCELLED':
        return l10n.cancelled;
      default:
        return l10n.newLabel;
    }
  }

  /// The buyer may cancel only until the seller ships.
  static bool canCancel(Order order) =>
      order.awaitingHarvest ||
      order.status == OrderStatus.toPay ||
      order.status == OrderStatus.toShip;

  /// The buyer confirms receipt once the seller has shipped.
  static bool canReceive(Order order) =>
      !order.awaitingHarvest && order.status == OrderStatus.toReceive;
}

class OrderEventItem {
  final DateTime? at;
  final String kind;
  final String text;
  final String reason;
  final String by;
  final int? sellerId;
  final int? deliveryId;

  const OrderEventItem({
    this.at,
    required this.kind,
    required this.text,
    this.reason = '',
    this.by = '',
    this.sellerId,
    this.deliveryId,
  });

  factory OrderEventItem.fromJson(Map<String, dynamic> json) {
    return OrderEventItem(
      at: json['at'] != null ? DateTime.tryParse(json['at'].toString()) : null,
      kind: json['kind']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
      reason: json['reason']?.toString() ?? '',
      by: json['by']?.toString() ?? '',
      sellerId: json['seller_id'] is int ? json['seller_id'] : int.tryParse(json['seller_id']?.toString() ?? ''),
      deliveryId: json['delivery_id'] is int ? json['delivery_id'] : int.tryParse(json['delivery_id']?.toString() ?? ''),
    );
  }
}

class Order {
  final String id;
  final String orderNumber;
  final List<CartItem> items;
  final Address address;
  final String paymentMethod;

  /// Raw backend payment method (ONLINE, COD, ...); [paymentMethod] is the label.
  final String paymentMethodCode;

  /// Raw backend value: MEET_UP / PICKUP / DELIVERY.
  final String transactionMethod;

  /// Human readable transaction method from the backend.
  final String transactionMethodDisplay;
  final String meetupDetails;

  /// The exact drop-off point the buyer pinned on the map, with the address it
  /// resolved to. Null for meet-up / pickup orders and for orders placed
  /// before this feature existed.
  final ResolvedLocation? deliveryLocation;

  /// Buyer's free-text delivery instructions ("Blue gate beside the
  /// sari-sari store."). Stored as `delivery_notes` on the backend.
  final String deliveryInstructions;

  /// Straight-line farm-to-drop-off distance in km, computed by the backend.
  /// Never a driving distance.
  final double? estimatedDistanceKm;

  final double subtotal;
  final double shipping;
  final double total;
  final DateTime createdAt;
  final String trackingNumber;

  /// Buyer name, used by the seller's incoming order view.
  final String buyerName;
  final int? sellerId;
  final String sellerName;

  /// Review eligibility for this transaction, decided by the backend.
  OrderReviewStatus reviewStatus;

  OrderStatus status;

  /// A pre-order for an upcoming harvest: the backend keeps it in PREORDER
  /// until the seller marks the harvest ready.
  final bool isPreorder;
  final bool awaitingHarvest;

  /// Confirm-first delivery: a farm's delivery is not accepted yet, so the
  /// order cannot be paid yet.
  final bool awaitingDelivery;

  /// Every farm's way is settled and the buyer can pay now (online orders).
  final bool payable;

  /// A rider handed every farm's goods over; she has not tapped Received yet.
  final bool goodsDelivered;

  /// Step-by-step audit trail with accountable person from backend OrderEvent.
  final List<OrderEventItem> events;

  /// "Pre-order (awaiting harvest)" while waiting, otherwise the status label.
  /// The status in full, worded for how this order is handed over.
  String get statusLabel {
    if (awaitingHarvest) return l10n.preOrderAwaitingHarvest;
    switch (status) {
      case OrderStatus.toPay:
        // Say who the order waits for: the delivery, the buyer's payment, or the seller.
        if (awaitingDelivery) return l10n.cfWaitingTitle;
        if (payable && paymentMethodCode.toUpperCase() == 'ONLINE') return l10n.orderWaitingForYourPayment;
        return l10n.waitingForTheSeller;
      case OrderStatus.toShip:
        return l10n.preparing;
      case OrderStatus.toReceive:
        if (goodsDelivered) return l10n.orderDeliveredTapReceived;
        return OrderProgress.readyLabel(transactionMethod);
      case OrderStatus.completed:
        return l10n.completed;
      case OrderStatus.cancelled:
        return l10n.cancelled;
    }
  }

  Order({
    required this.id,
    String? orderNumber,
    required this.items,
    required this.address,
    required this.paymentMethod,
    this.paymentMethodCode = '',
    this.transactionMethod = 'MEET_UP',
    String? transactionMethodDisplay,
    this.meetupDetails = '',
    this.deliveryLocation,
    this.deliveryInstructions = '',
    this.estimatedDistanceKm,
    required this.subtotal,
    required this.shipping,
    required this.total,
    this.status = OrderStatus.toShip,
    this.trackingNumber = '',
    this.buyerName = '',
    this.sellerId,
    this.sellerName = '',
    this.reviewStatus = const OrderReviewStatus(),
    this.isPreorder = false,
    this.awaitingHarvest = false,
    this.awaitingDelivery = false,
    this.payable = false,
    this.goodsDelivered = false,
    this.events = const [],
    DateTime? createdAt,
  })  : orderNumber = orderNumber ?? id,
        transactionMethodDisplay =
            transactionMethodDisplay ?? _defaultTransactionLabel(transactionMethod),
        createdAt = createdAt ?? DateTime.now();

  static String _defaultTransactionLabel(String value) {
    switch (value) {
      case 'MEET_UP':
        return l10n.meetUpWithSeller;
      case 'PICKUP':
        return l10n.storePickup;
      case 'DELIVERY':
        return l10n.delivery;
      default:
        return value;
    }
  }

  /// True once this order carries an exact drop-off pin.
  bool get hasDeliveryLocation => deliveryLocation != null;

  bool get isDelivery => transactionMethod == 'DELIVERY';
  bool get isPickup => transactionMethod == 'PICKUP';
  bool get isMeetUp => transactionMethod == 'MEET_UP';

  factory Order.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final List<CartItem> parsedItems = [];
    int? firstSellerId;
    String firstSellerName = '';

    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          final prod = Product(
            id: raw['product'] is int ? raw['product'] : int.tryParse(raw['product']?.toString() ?? '') ?? 0,
            name: raw['product_name']?.toString() ?? '',
            price: double.tryParse(raw['price']?.toString() ?? '') ?? 0.0,
            imageUrl: raw['image_url']?.toString(),
            category: '',
            seller: raw['seller_name']?.toString(),
            sellerId: raw['seller_id'] is int
                ? raw['seller_id']
                : int.tryParse(raw['seller_id']?.toString() ?? ''),
            sellerPhone: raw['seller_phone']?.toString() ?? '',
            sellerAddress: raw['seller_address']?.toString() ?? '',
            sellerLocationPoint: GeoPoint.tryParse(
              raw['seller_latitude'],
              raw['seller_longitude'],
            ),
            unit: (raw['unit']?.toString().trim().isNotEmpty ?? false)
                ? raw['unit'].toString().trim()
                : null,
          );

          firstSellerId ??= prod.sellerId;
          if (firstSellerName.isEmpty) firstSellerName = prod.sellerName;

          parsedItems.add(
            CartItem(
              id: raw['id'] is int ? raw['id'] : int.tryParse(raw['id']?.toString() ?? '') ?? 0,
              product: prod,
              variantLabel: raw['variant_label']?.toString() ?? '',
              quantity: (double.tryParse(raw['quantity']?.toString() ?? '') ?? 1.0).toInt(),
              unitPrice: double.tryParse(raw['price']?.toString() ?? '') ?? prod.price,
              subtotal: double.tryParse(raw['total_price']?.toString() ?? '') ?? 0.0,
            ),
          );
        }
      }
    }

    final buyer = buyerNameFromJson(json);

    final addrStr = Address.cleanText(json['delivery_address']?.toString());
    final address = Address(
      id: 'addr_1',
      fullName: json['recipient_name']?.toString() ?? '',
      phone: json['recipient_phone']?.toString() ?? '',
      city: '',
      barangay: '',
      street: addrStr,
      postalCode: '',
    );

    final deliveryInstructions =
        json['delivery_instructions']?.toString() ??
            json['delivery_notes']?.toString() ??
            '';

    final sub = double.tryParse(json['subtotal']?.toString() ?? '') ?? 0.0;
    // The stored fee; an order without one has none (never a guessed ₱50).
    final ship = double.tryParse(json['shipping_fee']?.toString() ?? '') ?? 0.0;
    final tot = double.tryParse(json['total_amount']?.toString() ?? '') ?? (sub + ship);

    return Order(
      id: json['id'] != null ? json['id'].toString() : (json['order_number']?.toString() ?? ''),
      orderNumber: json['order_number']?.toString() ?? '',
      items: parsedItems,
      address: address,
      paymentMethod: json['payment_method_display']?.toString() ?? json['payment_method']?.toString() ?? '',
      paymentMethodCode: json['payment_method']?.toString() ?? '',
      transactionMethod: json['transaction_method']?.toString() ?? 'MEET_UP',
      transactionMethodDisplay: json['transaction_method_display']?.toString(),
      meetupDetails: json['meetup_details']?.toString() ?? '',
      deliveryLocation: ResolvedLocation.tryParse(
        json['delivery_latitude'],
        json['delivery_longitude'],
        address: addrStr,
      ),
      deliveryInstructions: deliveryInstructions,
      estimatedDistanceKm: GeoPoint.parseCoordinate(json['estimated_distance_km']),
      subtotal: sub,
      shipping: ship,
      total: tot,
      status: OrderStatusLabel.fromString(json['status']?.toString()),
      trackingNumber: json['tracking_number']?.toString() ?? '',
      buyerName: buyer,
      sellerId: firstSellerId,
      sellerName: firstSellerName,
      reviewStatus: json['review_status'] is Map<String, dynamic>
          ? OrderReviewStatus.fromJson(json['review_status'] as Map<String, dynamic>)
          : const OrderReviewStatus(),
      isPreorder: json['is_preorder'] as bool? ?? false,
      awaitingHarvest: json['status']?.toString().toUpperCase() == 'PREORDER',
      awaitingDelivery: json['awaiting_delivery'] == true,
      payable: json['payable'] == true,
      goodsDelivered: json['goods_delivered'] == true,
      events: [
        if (json['events'] is List)
          for (final raw in json['events'] as List)
            if (raw is Map<String, dynamic>) OrderEventItem.fromJson(raw),
      ],
      createdAt: json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null,
    );
  }

  /// The buyer's name from an order payload: the account name, then the
  /// recipient typed at checkout, then the account email. Empty when none of
  /// them is filled in — never a stand-in like "Customer".
  static String buyerNameFromJson(Map<String, dynamic> json) {
    final user = json['user'];
    final candidates = [
      if (user is Map) user['name'],
      json['recipient_name'],
      if (user is Map) user['email'],
    ];
    for (final candidate in candidates) {
      final value = candidate?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  /// True once the buyer has reviewed every seller in this transaction.
  bool get isReviewed => reviewStatus.isReviewed;

  /// True while the buyer still has a seller left to review here.
  bool get canReview => status == OrderStatus.completed && reviewStatus.canReview;

  /// The seller this order's review button should target.
  int? get pendingReviewSellerId =>
      reviewStatus.pendingSellers.isNotEmpty ? reviewStatus.pendingSellers.first.sellerId : sellerId;

  /// Payload for POST /api/orders/. Prices, sellers and totals are deliberately
  /// omitted — the backend derives them so a tampered client cannot set them.
  Map<String, dynamic> toJson() {
    return {
      'payment_method': 'COD',
      'transaction_method': transactionMethod,
      if (meetupDetails.isNotEmpty) 'meetup_details': meetupDetails,
      'recipient_name': address.fullName,
      'recipient_phone': address.phone,
      'delivery_address': address.formattedAddress.isNotEmpty ? address.formattedAddress : address.street,
      if (deliveryLocation != null)
        'delivery_latitude': deliveryLocation!.latitude.toStringAsFixed(6),
      if (deliveryLocation != null)
        'delivery_longitude': deliveryLocation!.longitude.toStringAsFixed(6),
      if (deliveryInstructions.isNotEmpty)
        'delivery_instructions': deliveryInstructions,
      'items': items
          .map((e) => {
                'product_id': e.product.id,
                if (e.variant != null) 'variant_id': e.variant!.id,
                'quantity': e.quantity,
              })
          .toList(),
    };
  }
}
