import 'package:flutter/material.dart';

class ChatWithSellerScreen extends StatelessWidget {
  final String sellerName;
  final String shopName;
  final String? sellerImage;
  final String productName;
  final String productPrice;
  final String? productImage;

  const ChatWithSellerScreen({
    super.key,
    this.sellerName = 'Mang Mar',
    this.shopName = "Mang Mario's Farm",
    this.sellerImage,
    this.productName = 'Organic Tomatoes',
    this.productPrice = '₱80 / kg',
    this.productImage,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7FAF8),

      // HEADER
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        automaticallyImplyLeading: false,
        toolbarHeight: 70,
        titleSpacing: 0,

        title: Row(
          children: [
            // Back button
            IconButton(
              onPressed: () {
                Navigator.pop(context);
              },
              icon: const Icon(
                Icons.arrow_back_ios_new,
                size: 19,
                color: Color(0xFF173D20),
              ),
            ),

            // Seller profile
            _SellerAvatar(imageUrl: sellerImage),

            const SizedBox(width: 10),

            // Seller information
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      sellerName,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF252B27),
                      ),
                    ),

                    const SizedBox(width: 5),

                    // Verified badge
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE7F4E9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.verified,
                            size: 8,
                            color: Color(0xFF4E8A57),
                          ),
                          SizedBox(width: 2),
                          Text(
                            'Verified',
                            style: TextStyle(
                              fontSize: 7,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF4E8A57),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 2),

                // Active status
                const Text(
                  'Active now',
                  style: TextStyle(fontSize: 9, color: Color(0xFF75B57C)),
                ),
              ],
            ),
          ],
        ),
      ),

      // BODY
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            // PRODUCT CARD
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              padding: const EdgeInsets.all(9),

              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE6ECE8)),
              ),

              child: Row(
                children: [
                  // Product image
                  _ProductImage(imageUrl: productImage),

                  const SizedBox(width: 9),

                  // Product details
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          productName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF303631),
                          ),
                        ),

                        const SizedBox(height: 2),

                        Text(
                          '$productPrice · $shopName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 8,
                            color: Color(0xFF89918C),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 8),

                  // View product button
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),

                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF5EC),
                      borderRadius: BorderRadius.circular(7),
                    ),

                    child: const Text(
                      'View Product',
                      style: TextStyle(
                        fontSize: 8,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF35653D),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // EMPTY CHAT AREA
            const Expanded(child: SizedBox.expand()),

            // MESSAGE INPUT
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),

              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  top: BorderSide(color: Color(0xFFE7ECE9), width: 0.8),
                ),
              ),

              child: Row(
                children: [
                  // Attachment button
                  IconButton(
                    onPressed: () {
                      // TODO: Add attachment functionality
                    },

                    splashRadius: 20,

                    padding: EdgeInsets.zero,

                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 40,
                    ),

                    icon: const Icon(
                      Icons.attach_file,
                      size: 22,
                      color: Color(0xFF9AA39D),
                    ),
                  ),

                  const SizedBox(width: 3),

                  // Text field
                  Expanded(
                    child: TextField(
                      textInputAction: TextInputAction.send,

                      decoration: InputDecoration(
                        hintText: 'Type a message...',

                        hintStyle: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFFAAB2AD),
                        ),

                        filled: true,

                        fillColor: const Color(0xFFF7F9F8),

                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 11,
                        ),

                        suffixIcon: const Icon(
                          Icons.emoji_emotions_outlined,
                          size: 18,
                          color: Color(0xFF9BA49E),
                        ),

                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),

                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),

                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  // Send button
                  Material(
                    color: const Color(0xFF185C26),
                    shape: const CircleBorder(),

                    child: InkWell(
                      customBorder: const CircleBorder(),

                      onTap: () {
                        // TODO: Send message
                      },

                      child: const SizedBox(
                        width: 40,
                        height: 40,

                        child: Icon(
                          Icons.send_rounded,
                          size: 19,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// SELLER AVATAR
class _SellerAvatar extends StatelessWidget {
  final String? imageUrl;

  const _SellerAvatar({this.imageUrl});

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,

      children: [
        CircleAvatar(
          radius: 17,

          backgroundColor: const Color(0xFFE4EEE6),

          backgroundImage: imageUrl != null ? NetworkImage(imageUrl!) : null,

          child: imageUrl == null
              ? const Icon(Icons.person, size: 20, color: Color(0xFF6E8872))
              : null,
        ),

        // Online indicator
        Positioned(
          right: -1,
          bottom: -1,

          child: Container(
            width: 9,
            height: 9,

            decoration: BoxDecoration(
              color: const Color(0xFF62B86C),
              shape: BoxShape.circle,

              border: Border.all(color: Colors.white, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

// PRODUCT IMAGE
class _ProductImage extends StatelessWidget {
  final String? imageUrl;

  const _ProductImage({this.imageUrl});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 43,

      decoration: BoxDecoration(
        color: const Color(0xFFE9EFEA),
        borderRadius: BorderRadius.circular(7),

        image: imageUrl != null
            ? DecorationImage(image: NetworkImage(imageUrl!), fit: BoxFit.cover)
            : null,
      ),

      child: imageUrl == null
          ? const Icon(
              Icons.shopping_basket_outlined,
              size: 22,
              color: Color(0xFF719077),
            )
          : null,
    );
  }
}
