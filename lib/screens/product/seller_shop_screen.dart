import 'package:flutter/material.dart';
import '../../models/product.dart';
import '../../models/seller.dart';
import '../../services/api_service.dart';
import '../../services/product_service.dart';
import '../../services/cart_service.dart';
import '../chat/chat_with_seller_screen.dart';
import 'product_detail_screen.dart';

class SellerShopScreen extends StatefulWidget {
  final int? sellerId;
  final String sellerName;
  final String sellerLocation;
  final String sellerRating;
  final String sellerImage;

  const SellerShopScreen({
    super.key,
    this.sellerId,
    this.sellerName = '',
    this.sellerLocation = '',
    this.sellerRating = '',
    this.sellerImage = '',
  });

  @override
  State<SellerShopScreen> createState() => _SellerShopScreenState();
}

class _SellerShopScreenState extends State<SellerShopScreen> {
  bool _isFollowing = false;
  int _followerCount = 128;

  List<Product> _sellerProducts = [];
  Seller? _sellerDetail;
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadSellerData();
  }

  Future<void> _loadSellerData() async {
    if (widget.sellerId == null || widget.sellerId! <= 0) {
      setState(() {
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final productsFuture = productService.getSellerProducts(widget.sellerId!);
      final detailFuture = productService.getSellerDetail(widget.sellerId!);

      final results = await Future.wait([productsFuture, detailFuture]);
      if (mounted) {
        setState(() {
          _sellerProducts = results[0] as List<Product>;
          _sellerDetail = results[1] as Seller;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  String get displayName => _sellerDetail?.shopName ?? (widget.sellerName.isNotEmpty ? widget.sellerName : 'Seller Shop');
  String get displayLocation => _sellerDetail?.address ?? (widget.sellerLocation.isNotEmpty ? widget.sellerLocation : 'Benguet, Philippines');
  String get displayRating => widget.sellerRating.isNotEmpty ? widget.sellerRating : '4.9';
  String? get displayImage => _sellerDetail?.shopImage ?? (widget.sellerImage.isNotEmpty ? widget.sellerImage : null);

  Widget _buildSellerImage() {
    if (displayImage == null || displayImage!.isEmpty) {
      return const Icon(
        Icons.person_outline,
        size: 34,
        color: Color(0xFF76A77B),
      );
    }

    final trimmed = displayImage!.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          trimmed,
          width: 64,
          height: 64,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => const Icon(
            Icons.person_outline,
            size: 34,
            color: Color(0xFF76A77B),
          ),
        ),
      );
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return ClipOval(
        child: Image.network(
          url,
          width: 64,
          height: 64,
          fit: BoxFit.cover,
          errorBuilder: (c, e, s) => const Icon(
            Icons.person_outline,
            size: 34,
            color: Color(0xFF76A77B),
          ),
        ),
      );
    }

    return ClipOval(
      child: Image.asset(
        trimmed,
        width: 64,
        height: 64,
        fit: BoxFit.cover,
        errorBuilder: (c, e, s) => const Icon(
          Icons.person_outline,
          size: 34,
          color: Color(0xFF76A77B),
        ),
      ),
    );
  }

  Widget _buildProductCard(Product product) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0xFFE1E8E1), width: 0.8),
      ),
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 6,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: double.infinity,
                color: const Color(0xFFF0F3F0),
                child: _buildProductImage(product.image),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            product.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF26352B)),
          ),
          const SizedBox(height: 2),
          Text(
            product.description.isNotEmpty ? product.description : '${product.quantity} ${product.unit ?? 'kg'} available',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 8, color: Color(0xFF6B756E)),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '₱${product.price.toStringAsFixed(0)}',
                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF175B2A)),
              ),
              InkWell(
                onTap: () {
                  cartService.add(product);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Added to cart')),
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF83CF8B),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Text(
                    'Add',
                    style: TextStyle(fontSize: 8, fontWeight: FontWeight.w600, color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProductImage(String? imageSource) {
    if (imageSource == null || imageSource.trim().isEmpty) {
      return const Center(child: Icon(Icons.image_outlined, size: 28, color: Color(0xFFB8C2B8)));
    }
    final trimmed = imageSource.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Image.network(trimmed, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Center(child: Icon(Icons.image_outlined, size: 28, color: Color(0xFFB8C2B8))));
    }
    if (trimmed.startsWith('/media/') || trimmed.startsWith('media/')) {
      final url = trimmed.startsWith('/') ? '${ApiService.baseUrl}$trimmed' : '${ApiService.baseUrl}/$trimmed';
      return Image.network(url, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Center(child: Icon(Icons.image_outlined, size: 28, color: Color(0xFFB8C2B8))));
    }
    return Image.asset(trimmed, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Center(child: Icon(Icons.image_outlined, size: 28, color: Color(0xFFB8C2B8))));
  }

  Widget _buildEmptyProductCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0xFFE1E8E1), width: 0.8),
      ),
      padding: const EdgeInsets.all(6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 6,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: const Color(0xFFF0F3F0),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Center(
                child: Icon(
                  Icons.image_outlined,
                  size: 28,
                  color: Color(0xFFB8C2B8),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 80,
            height: 8,
            decoration: BoxDecoration(
              color: const Color(0xFFE8ECE8),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: 65,
            height: 6,
            decoration: BoxDecoration(
              color: const Color(0xFFF0F2F0),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 35,
                height: 8,
                decoration: BoxDecoration(
                  color: const Color(0xFFE8ECE8),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Container(
                width: 39,
                height: 20,
                decoration: BoxDecoration(
                  color: const Color(0xFF83CF8B),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Center(
                  child: Text(
                    'Add',
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7FAF7),
      body: SafeArea(
        child: Column(
          children: [
            // TOP APP BAR
            Container(
              height: 54,
              width: double.infinity,
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios, size: 18, color: Color(0xFF234A2A)),
                    onPressed: () => Navigator.maybePop(context),
                  ),
                  const Expanded(
                    child: Center(
                      child: Text(
                        'Seller Shop',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF234A2A),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 40),
                ],
              ),
            ),

            // MAIN CONTENT
            Expanded(
              child: RefreshIndicator(
                color: const Color(0xFF174C20),
                onRefresh: _loadSellerData,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 30,
                      vertical: 14,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // SELLER IMAGE
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFE9F1E9),
                            border: Border.all(
                              color: const Color(0xFF76C985),
                              width: 2,
                            ),
                          ),
                          child: _buildSellerImage(),
                        ),

                        const SizedBox(height: 10),

                        // SELLER NAME
                        Text(
                          displayName,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF252525),
                          ),
                        ),

                        const SizedBox(height: 3),

                        // VERIFIED SELLER
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: const [
                            Icon(
                              Icons.verified,
                              size: 10,
                              color: Color(0xFF4CAF50),
                            ),
                            SizedBox(width: 3),
                            Text(
                              'Verified Seller',
                              style: TextStyle(
                                fontSize: 8,
                                color: Color(0xFF4F654F),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 9),

                        // LOCATION + RATING
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.location_on_outlined,
                              size: 12,
                              color: Color(0xFF426548),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              displayLocation,
                              style: const TextStyle(
                                fontSize: 9,
                                color: Color(0xFF536653),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF2F6E8),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.star,
                                    size: 10,
                                    color: Color(0xFFE6B84A),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    displayRating,
                                    style: const TextStyle(
                                      fontSize: 8,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF4A5E46),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 9),

                        // FOLLOWER COUNT
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.people_outline,
                              size: 12,
                              color: Color(0xFF426548),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '$_followerCount followers',
                              style: const TextStyle(
                                fontSize: 9,
                                color: Color(0xFF536653),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 9),

                        // DESCRIPTION
                        Text(
                          _sellerDetail?.description.isNotEmpty == true
                              ? _sellerDetail!.description
                              : 'Highland farm harvest directly from local producers.\nFresh quality fruits and vegetables daily.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 8.5,
                            height: 1.45,
                            color: Color(0xFF6A756A),
                          ),
                        ),

                        const SizedBox(height: 11),

                        // FOLLOW + MESSAGE
                        Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 27,
                                child: OutlinedButton(
                                  onPressed: () {
                                    setState(() {
                                      if (_isFollowing) {
                                        _isFollowing = false;
                                        if (_followerCount > 0) _followerCount--;
                                      } else {
                                        _isFollowing = true;
                                        _followerCount++;
                                      }
                                    });
                                  },
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: _isFollowing
                                        ? const Color(0xFFEAF5EC)
                                        : Colors.white,
                                    side: const BorderSide(
                                      color: Color(0xFF1E4C25),
                                      width: 1.2,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    padding: EdgeInsets.zero,
                                  ),
                                  child: Text(
                                    _isFollowing ? 'Following' : 'Follow',
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF1E4C25),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            const SizedBox(width: 9),

                            Expanded(
                              child: SizedBox(
                                height: 27,
                                child: ElevatedButton(
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (context) {
                                          return ChatWithSellerScreen(
                                            sellerName: displayName,
                                            shopName: displayName,
                                            sellerImage: displayImage,
                                            productName: 'Fresh Produce',
                                            productPrice: 'Direct Farm Price',
                                          );
                                        },
                                      ),
                                    );
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF174C20),
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    padding: EdgeInsets.zero,
                                  ),
                                  child: const Text(
                                    'Message',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 14),

                        const Divider(
                          height: 1,
                          thickness: 0.7,
                          color: Color(0xFFE2E7E2),
                        ),

                        const SizedBox(height: 15),

                        // PRODUCTS TITLE
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Products',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF273A29),
                              ),
                            ),
                            if (_sellerProducts.isNotEmpty)
                              Text(
                                '${_sellerProducts.length} items',
                                style: const TextStyle(fontSize: 10, color: Color(0xFF536653)),
                              ),
                          ],
                        ),

                        const SizedBox(height: 9),

                        // PRODUCT GRID
                        if (_isLoading)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(child: CircularProgressIndicator(color: Color(0xFF174C20))),
                          )
                        else if (_errorMessage != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Column(
                              children: [
                                const Icon(Icons.wifi_off_rounded, color: Colors.orange, size: 30),
                                const SizedBox(height: 6),
                                Text(_errorMessage!, style: const TextStyle(fontSize: 10, color: Colors.red)),
                                const SizedBox(height: 6),
                                ElevatedButton(
                                  onPressed: _loadSellerData,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF174C20),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  ),
                                  child: const Text('Retry', style: TextStyle(fontSize: 10)),
                                ),
                              ],
                            ),
                          )
                        else if (_sellerProducts.isNotEmpty)
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: _sellerProducts.length,
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 9,
                              mainAxisSpacing: 9,
                              childAspectRatio: 0.83,
                            ),
                            itemBuilder: (context, index) {
                              final product = _sellerProducts[index];
                              return GestureDetector(
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => ProductDetailScreen(
                                        productId: product.id,
                                        sellerId: product.sellerId ?? widget.sellerId,
                                        productName: product.name,
                                        productPrice: '₱${product.price.toStringAsFixed(0)}',
                                        productUnit: product.unit ?? 'per kg',
                                        productImage: product.image ?? '',
                                        sellerName: displayName,
                                        sellerLocation: displayLocation,
                                        sellerRating: displayRating,
                                        sellerImage: displayImage ?? '',
                                        productDescription: product.description,
                                        stock: product.stock,
                                      ),
                                    ),
                                  );
                                },
                                child: _buildProductCard(product),
                              );
                            },
                          )
                        else
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: 4,
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 9,
                              mainAxisSpacing: 9,
                              childAspectRatio: 0.83,
                            ),
                            itemBuilder: (context, index) {
                              return _buildEmptyProductCard();
                            },
                          ),

                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
