import 'package:flutter/material.dart';
import '../../models/product.dart';
import '../../services/api_service.dart';
import '../../services/cart_service.dart';
import 'seller_shop_screen.dart';

class ProductDetailScreen extends StatefulWidget {
  final int? productId;
  final int? sellerId;
  final String productName;
  final String productPrice;
  final String productUnit;
  final String productImage;

  final String sellerName;
  final String sellerLocation;
  final String sellerRating;
  final String sellerImage;

  final String productDescription;
  final String stock;

  const ProductDetailScreen({
    super.key,
    this.productId,
    this.sellerId,
    this.productName = '',
    this.productPrice = '',
    this.productUnit = '',
    this.productImage = '',
    this.sellerName = '',
    this.sellerLocation = '',
    this.sellerRating = '',
    this.sellerImage = '',
    this.productDescription = '',
    this.stock = '',
  });

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  int quantity = 1;

  static const Color darkGreen = Color(0xFF194D20);
  static const Color lightGreen = Color(0xFFF4F8F4);
  static const Color borderGreen = Color(0xFFDCE8DC);
  static const Color textDark = Color(0xFF1F2D21);
  static const Color textGrey = Color(0xFF718071);

  void increaseQuantity() {
    setState(() {
      quantity++;
    });
  }

  void decreaseQuantity() {
    if (quantity > 1) {
      setState(() {
        quantity--;
      });
    }
  }

  // VISIT SELLER SHOP
  void _visitShop() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SellerShopScreen(
          sellerId: widget.sellerId,
          sellerName: widget.sellerName,
          sellerLocation: widget.sellerLocation,
          sellerRating: widget.sellerRating,
          sellerImage: widget.sellerImage,
        ),
      ),
    );
  }

  // PRODUCT IMAGE
  Widget _buildProductImage() {
    if (widget.productImage.isEmpty) {
      return const Center(
        child: Icon(Icons.image_outlined, size: 70, color: Color(0xFFB7C4B7)),
      );
    }

    final trimmed = widget.productImage.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(
        trimmed,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Center(
          child: Icon(Icons.image_outlined, size: 70, color: Color(0xFFB7C4B7)),
        ),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(
        url,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Center(
          child: Icon(Icons.image_outlined, size: 70, color: Color(0xFFB7C4B7)),
        ),
      );
    }

    return Image.asset(
      trimmed,
      width: double.infinity,
      height: double.infinity,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) {
        return const Center(
          child: Icon(Icons.image_outlined, size: 70, color: Color(0xFFB7C4B7)),
        );
      },
    );
  }

  // SELLER IMAGE
  Widget _buildSellerImage() {
    if (widget.sellerImage.isEmpty) {
      return const Icon(
        Icons.person_outline,
        size: 25,
        color: Color(0xFF76A77B),
      );
    }

    final trimmed = widget.sellerImage.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          trimmed,
          width: 44,
          height: 44,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => const Icon(
            Icons.person_outline,
            size: 25,
            color: Color(0xFF76A77B),
          ),
        ),
      );
    }

    return ClipOval(
      child: Image.asset(
        trimmed,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) {
          return const Icon(
            Icons.person_outline,
            size: 25,
            color: Color(0xFF76A77B),
          );
        },
      ),
    );
  }

  void _addToCart() {
    // Parse price
    final cleanPrice = widget.productPrice.replaceAll(RegExp(r'[^0-9.]'), '');
    final price = double.tryParse(cleanPrice) ?? 0.0;

    final prod = Product(
      id: widget.productId ?? 0,
      name: widget.productName,
      sellerName: widget.sellerName,
      sellerLocation: widget.sellerLocation,
      sellerRating: widget.sellerRating,
      sellerImage: widget.sellerImage,
      category: 'Vegetables',
      image: widget.productImage,
      price: price,
      unit: widget.productUnit,
      description: widget.productDescription,
    );

    for (int i = 0; i < quantity; i++) {
      cartService.add(prod);
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Added $quantity ${widget.productName} to cart')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,

      // BOTTOM BUTTONS
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE7EDE7), width: 1)),
          ),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: _addToCart,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: darkGreen, width: 1.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Add to Cart',
                      style: TextStyle(
                        color: darkGreen,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 10),

              Expanded(
                child: SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () {
                      _addToCart();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: darkGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Buy Now',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),

      // BODY
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Column(
              children: [
                // TOP BAR
                Container(
                  height: 58,
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      bottom: BorderSide(color: Color(0xFFE5EBE5), width: 1),
                    ),
                  ),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(context);
                        },
                        child: const Icon(
                          Icons.arrow_back_ios_new,
                          size: 18,
                          color: darkGreen,
                        ),
                      ),

                      const SizedBox(width: 18),

                      const Text(
                        'Product Details',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: darkGreen,
                        ),
                      ),
                    ],
                  ),
                ),

                // CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // PRODUCT IMAGE
                        AspectRatio(
                          aspectRatio: 1.35,
                          child: Container(
                            width: double.infinity,
                            color: const Color(0xFFF2F5F2),
                            child: _buildProductImage(),
                          ),
                        ),

                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 15, 16, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // PRODUCT NAME
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          widget.productName.isEmpty
                                              ? 'Product'
                                              : widget.productName,
                                          style: const TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.w700,
                                            color: textDark,
                                          ),
                                        ),

                                        const SizedBox(height: 7),

                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          children: [
                                            Text(
                                              widget.productPrice.isEmpty
                                                  ? '₱—'
                                                  : widget.productPrice,
                                              style: const TextStyle(
                                                color: darkGreen,
                                                fontSize: 19,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),

                                            const SizedBox(width: 5),

                                            Text(
                                              widget.productUnit.isEmpty
                                                  ? ''
                                                  : '/ ${widget.productUnit}',
                                              style: const TextStyle(
                                                color: textGrey,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),

                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF5F8F5),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.star,
                                          size: 13,
                                          color: Color(0xFFE7B93D),
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          widget.sellerRating.isEmpty
                                              ? '—'
                                              : widget.sellerRating,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: textDark,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 13),

                              // SELLER CARD
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: borderGreen),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFEAF1EA),
                                        shape: BoxShape.circle,
                                      ),
                                      child: _buildSellerImage(),
                                    ),

                                    const SizedBox(width: 10),

                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            widget.sellerName.isEmpty
                                                ? 'Seller'
                                                : widget.sellerName,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: textDark,
                                            ),
                                          ),

                                          const SizedBox(height: 3),

                                          Text(
                                            widget.sellerLocation.isEmpty
                                                ? 'Benguet, Philippines'
                                                : widget.sellerLocation,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: textGrey,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),

                                    // VISIT SHOP
                                    GestureDetector(
                                      onTap: _visitShop,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: lightGreen,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: const Text(
                                          'Visit Shop',
                                          style: TextStyle(
                                            color: darkGreen,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              const SizedBox(height: 14),

                              // STOCK
                              Row(
                                children: [
                                  const Icon(
                                    Icons.inventory_2_outlined,
                                    size: 17,
                                    color: Color(0xFF9A7040),
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    widget.stock.isEmpty
                                        ? 'In stock'
                                        : widget.stock,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: textGrey,
                                    ),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 15),

                              // DESCRIPTION
                              const Text(
                                'Description',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: textDark,
                                ),
                              ),

                              const SizedBox(height: 7),

                              Text(
                                widget.productDescription.isEmpty
                                    ? 'Fresh harvest directly from local farmers.'
                                    : widget.productDescription,
                                style: const TextStyle(
                                  fontSize: 12,
                                  height: 1.5,
                                  color: textGrey,
                                ),
                              ),

                              const SizedBox(height: 17),

                              // QUANTITY
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'Quantity',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: textDark,
                                    ),
                                  ),

                                  Container(
                                    height: 34,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF5F8F5),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Row(
                                      children: [
                                        GestureDetector(
                                          onTap: decreaseQuantity,
                                          child: const Icon(
                                            Icons.remove,
                                            size: 17,
                                            color: darkGreen,
                                          ),
                                        ),

                                        const SizedBox(width: 12),

                                        Text(
                                          '$quantity',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: textDark,
                                          ),
                                        ),

                                        const SizedBox(width: 12),

                                        GestureDetector(
                                          onTap: increaseQuantity,
                                          child: const Icon(
                                            Icons.add,
                                            size: 17,
                                            color: darkGreen,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 25),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
