import 'package:flutter/material.dart';

class HelpCenterScreen extends StatefulWidget {
  const HelpCenterScreen({super.key});

  @override
  State<HelpCenterScreen> createState() => _HelpCenterScreenState();
}

class _HelpCenterScreenState extends State<HelpCenterScreen> {
  final TextEditingController _searchController = TextEditingController();

  String searchText = '';

  final List<_HelpCategory> categories = const [
    _HelpCategory(icon: Icons.receipt_long_outlined, title: 'Orders'),
    _HelpCategory(icon: Icons.credit_card_outlined, title: 'Payments'),
    _HelpCategory(icon: Icons.local_shipping_outlined, title: 'Delivery'),
    _HelpCategory(icon: Icons.sync_outlined, title: 'Returns & Refunds'),
    _HelpCategory(icon: Icons.support_agent_outlined, title: 'Contact Support'),
  ];

  final List<_FaqItem> faqs = const [
    _FaqItem(
      question: 'How do I track my order?',
      answer:
          'Go to the Orders tab in the bottom navigation. Tap on your active order to view real-time delivery progress and farmer details.',
    ),
    _FaqItem(
      question: 'What payment methods are accepted?',
      answer:
          'We accept GCash and Cash on Delivery (COD) to ensure smooth transactions for all local produce buyers.',
    ),
    _FaqItem(
      question: 'How do I request a refund?',
      answer:
          'Tap the Order Details of the delivered item and select Request Refund. Enter the reason and upload a photo of the produce.',
    ),
  ];

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const darkGreen = Color(0xFF175B2A);
    const softText = Color(0xFF6B756E);
    const softBorder = Color(0xFFD9E5DC);
    const lightGreen = Color(0xFFF3F8F4);

    final filteredCategories = categories.where((category) {
      if (searchText.trim().isEmpty) {
        return true;
      }

      return category.title.toLowerCase().contains(
        searchText.trim().toLowerCase(),
      );
    }).toList();

    final filteredFaqs = faqs.where((faq) {
      if (searchText.trim().isEmpty) {
        return true;
      }

      final query = searchText.trim().toLowerCase();

      return faq.question.toLowerCase().contains(query) ||
          faq.answer.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),

            child: Column(
              children: [
                // =====================================================
                // HEADER
                // =====================================================
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(8, 8, 14, 10),

                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () {
                          Navigator.pop(context);
                        },
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: darkGreen,
                          size: 19,
                        ),
                        tooltip: 'Back',
                      ),

                      const SizedBox(width: 2),

                      const Text(
                        'Help Center',
                        style: TextStyle(
                          color: darkGreen,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),

                // =====================================================
                // CONTENT
                // =====================================================
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),

                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // =================================================
                        // SEARCH BAR
                        // =================================================
                        Container(
                          height: 46,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: softBorder),
                          ),

                          child: TextField(
                            controller: _searchController,

                            onChanged: (value) {
                              setState(() {
                                searchText = value;
                              });
                            },

                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              prefixIcon: Icon(
                                Icons.search,
                                color: softText,
                                size: 20,
                              ),
                              hintText: 'Search for help...',
                              hintStyle: TextStyle(
                                color: softText,
                                fontSize: 12,
                              ),
                              contentPadding: EdgeInsets.symmetric(
                                vertical: 13,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 18),

                        // =================================================
                        // HELP CATEGORIES
                        // =================================================
                        const Text(
                          'Help Categories',
                          style: TextStyle(
                            color: Color(0xFF26352B),
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),

                        const SizedBox(height: 8),

                        if (filteredCategories.isEmpty)
                          _buildNoResults()
                        else
                          Column(
                            children: filteredCategories.map((category) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),

                                child: _HelpCategoryButton(
                                  icon: category.icon,
                                  title: category.title,
                                  onTap: () {
                                    _openCategory(context, category.title);
                                  },
                                ),
                              );
                            }).toList(),
                          ),

                        const SizedBox(height: 10),

                        // =================================================
                        // FREQUENTLY ASKED QUESTIONS
                        // =================================================
                        const Text(
                          'Frequently Asked Questions',
                          style: TextStyle(
                            color: Color(0xFF26352B),
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),

                        const SizedBox(height: 8),

                        if (filteredFaqs.isEmpty)
                          _buildNoResults()
                        else
                          Column(
                            children: filteredFaqs.map((faq) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),

                                child: _FaqCard(
                                  question: faq.question,
                                  answer: faq.answer,
                                ),
                              );
                            }).toList(),
                          ),

                        const SizedBox(height: 10),

                        // =================================================
                        // STILL NEED HELP
                        // =================================================
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),

                          decoration: BoxDecoration(
                            color: lightGreen,
                            borderRadius: BorderRadius.circular(12),
                          ),

                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,

                            children: [
                              const Text(
                                'Still need help?',
                                style: TextStyle(
                                  color: darkGreen,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),

                              const SizedBox(height: 6),

                              const Text(
                                'Our support team is active daily to assist with your farmer deliveries and orders.',
                                style: TextStyle(
                                  color: softText,
                                  fontSize: 11,
                                  height: 1.4,
                                ),
                              ),

                              const SizedBox(height: 10),

                              SizedBox(
                                width: double.infinity,
                                height: 36,

                                child: ElevatedButton(
                                  onPressed: () {
                                    _showContactSupport(context);
                                  },

                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: darkGreen,
                                    foregroundColor: Colors.white,
                                    elevation: 0,

                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),

                                  child: const Text(
                                    'Contact Support',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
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
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // =====================================================
  // NO RESULTS
  // =====================================================
  Widget _buildNoResults() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),

      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD9E5DC)),
      ),

      child: const Column(
        children: [
          Icon(Icons.search_off, size: 30, color: Color(0xFF6B756E)),

          SizedBox(height: 8),

          Text(
            'No results found.',
            style: TextStyle(
              color: Color(0xFF26352B),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // =====================================================
  // CATEGORY ACTION
  // =====================================================
  void _openCategory(BuildContext context, String category) {
    String message;

    switch (category) {
      case 'Orders':
        message =
            'You can view, track, and manage your orders from the Orders screen.';

        break;

      case 'Payments':
        message =
            'You can use GCash or Cash on Delivery (COD) for your orders.';

        break;

      case 'Delivery':
        message =
            'Check the Orders screen to view your delivery status and progress.';

        break;

      case 'Returns & Refunds':
        message =
            'Open your order details and select Request Refund if you need assistance.';

        break;

      case 'Contact Support':
        _showContactSupport(context);
        return;

      default:
        message = 'Please contact support if you need additional assistance.';
    }

    showDialog(
      context: context,

      builder: (_) {
        return AlertDialog(
          title: Text(category),

          content: Text(message),

          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
              },

              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  // =====================================================
  // CONTACT SUPPORT
  // =====================================================
  void _showContactSupport(BuildContext context) {
    showDialog(
      context: context,

      builder: (_) {
        return AlertDialog(
          title: const Text('Contact Support'),

          content: const Column(
            mainAxisSize: MainAxisSize.min,

            crossAxisAlignment: CrossAxisAlignment.start,

            children: [
              Text('Our support team is ready to help you.'),

              SizedBox(height: 16),

              Row(
                children: [
                  Icon(Icons.email_outlined, color: Color(0xFF175B2A)),

                  SizedBox(width: 10),

                  Expanded(child: Text('support@bagsakani.com')),
                ],
              ),

              SizedBox(height: 12),

              Row(
                children: [
                  Icon(Icons.access_time, color: Color(0xFF175B2A)),

                  SizedBox(width: 10),

                  Expanded(child: Text('Available daily: 8:00 AM - 6:00 PM')),
                ],
              ),
            ],
          ),

          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
              },

              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }
}

// =========================================================
// HELP CATEGORY MODEL
// =========================================================
class _HelpCategory {
  final IconData icon;
  final String title;

  const _HelpCategory({required this.icon, required this.title});
}

// =========================================================
// FAQ MODEL
// =========================================================
class _FaqItem {
  final String question;
  final String answer;

  const _FaqItem({required this.question, required this.answer});
}

// =========================================================
// HELP CATEGORY BUTTON
// =========================================================
class _HelpCategoryButton extends StatelessWidget {
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  const _HelpCategoryButton({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,

      child: InkWell(
        onTap: onTap,

        borderRadius: BorderRadius.circular(12),

        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 12),

          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFD9E5DC)),
          ),

          child: Row(
            children: [
              Icon(icon, color: const Color(0xFF175B2A), size: 19),

              const SizedBox(width: 10),

              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Color(0xFF26352B),
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),

              const Icon(
                Icons.chevron_right,
                color: Color(0xFF6B756E),
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// FAQ CARD

class _FaqCard extends StatefulWidget {
  final String question;
  final String answer;

  const _FaqCard({required this.question, required this.answer});

  @override
  State<_FaqCard> createState() => _FaqCardState();
}

class _FaqCardState extends State<_FaqCard> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,

      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD9E5DC)),
      ),

      child: InkWell(
        onTap: () {
          setState(() {
            expanded = !expanded;
          });
        },

        borderRadius: BorderRadius.circular(12),

        child: Padding(
          padding: const EdgeInsets.all(10),

          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,

                children: [
                  Expanded(
                    child: Text(
                      widget.question,
                      style: const TextStyle(
                        color: Color(0xFF26352B),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,

                    color: const Color(0xFF6B756E),

                    size: 18,
                  ),
                ],
              ),

              if (expanded) ...[
                const SizedBox(height: 8),

                Align(
                  alignment: Alignment.centerLeft,

                  child: Text(
                    widget.answer,
                    style: const TextStyle(
                      color: Color(0xFF6B756E),
                      fontSize: 10,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
