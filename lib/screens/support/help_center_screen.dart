import 'package:flutter/material.dart';

class HelpCenterScreen extends StatefulWidget {
  const HelpCenterScreen({super.key});

  @override
  State<HelpCenterScreen> createState() => _HelpCenterScreenState();
}

class _HelpCenterScreenState extends State<HelpCenterScreen> {
  final TextEditingController _searchController = TextEditingController();

  String searchText = '';

  // Answers describe the app as it works today: cash on delivery at checkout,
  // and no in-app refund button (buyers talk to the seller or support).
  final List<_FaqItem> faqs = const [
    _FaqItem(
      icon: Icons.receipt_long_outlined,
      question: 'How do I track my order?',
      answer: 'Tap Orders in the bottom bar, then tap your order.',
    ),
    _FaqItem(
      icon: Icons.payments_outlined,
      question: 'How do I pay?',
      answer: 'Pay in cash when you receive your order.',
    ),
    _FaqItem(
      icon: Icons.local_shipping_outlined,
      question: 'How do I get my order?',
      answer: 'At checkout, choose to meet up with the seller, pick up at '
          'the store, or have it delivered (when the seller delivers).',
    ),
    _FaqItem(
      icon: Icons.sync_outlined,
      question: 'Something is wrong with my order. What do I do?',
      answer: 'Open the product and tap Chat to talk to the seller. '
          'If that does not help, contact support below.',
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
    const softText = Color(0xFF5C665F);
    const softBorder = Color(0xFFD9E5DC);
    const lightGreen = Color(0xFFF3F8F4);

    final query = searchText.trim().toLowerCase();
    final filteredFaqs = faqs.where((faq) {
      if (query.isEmpty) return true;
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
                // HEADER
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(4, 8, 14, 8),

                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: darkGreen,
                          size: 26,
                        ),
                        tooltip: 'Back',
                      ),

                      const SizedBox(width: 2),

                      const Text(
                        'Help',
                        style: TextStyle(
                          color: darkGreen,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),

                // CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),

                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // SEARCH BAR
                        TextField(
                          controller: _searchController,
                          style: const TextStyle(fontSize: 16),
                          onChanged: (value) {
                            setState(() {
                              searchText = value;
                            });
                          },
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search, color: darkGreen, size: 26),
                            hintText: 'Search help',
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(color: softBorder),
                            ),
                          ),
                        ),

                        const SizedBox(height: 20),

                        // QUESTIONS
                        const Text(
                          'Common questions',
                          style: TextStyle(
                            color: Color(0xFF26352B),
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),

                        const SizedBox(height: 10),

                        if (filteredFaqs.isEmpty)
                          _buildNoResults()
                        else
                          Column(
                            children: filteredFaqs.map((faq) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _FaqCard(faq: faq),
                              );
                            }).toList(),
                          ),

                        const SizedBox(height: 14),

                        // STILL NEED HELP
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),

                          decoration: BoxDecoration(
                            color: lightGreen,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: softBorder),
                          ),

                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,

                            children: [
                              const Text(
                                'Still need help?',
                                style: TextStyle(
                                  color: darkGreen,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),

                              const SizedBox(height: 4),

                              const Text(
                                'We reply every day, 8:00 AM to 6:00 PM.',
                                style: TextStyle(
                                  color: softText,
                                  fontSize: 15,
                                  height: 1.4,
                                ),
                              ),

                              const SizedBox(height: 12),

                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  onPressed: () => _showContactSupport(context),
                                  icon: const Icon(Icons.support_agent_outlined),
                                  label: const Text('Contact support'),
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

  // NO RESULTS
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
          Icon(Icons.search_off, size: 36, color: Color(0xFF5C665F)),

          SizedBox(height: 8),

          Text(
            'Nothing found',
            style: TextStyle(
              color: Color(0xFF26352B),
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // CONTACT SUPPORT
  void _showContactSupport(BuildContext context) {
    showDialog(
      context: context,

      builder: (_) {
        return AlertDialog(
          title: const Text('Contact support'),

          content: const Column(
            mainAxisSize: MainAxisSize.min,

            crossAxisAlignment: CrossAxisAlignment.start,

            children: [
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

                  Expanded(child: Text('Every day, 8:00 AM to 6:00 PM')),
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

// FAQ MODEL
class _FaqItem {
  final IconData icon;
  final String question;
  final String answer;

  const _FaqItem({required this.icon, required this.question, required this.answer});
}

// FAQ CARD — tap to show or hide the answer.
class _FaqCard extends StatefulWidget {
  final _FaqItem faq;

  const _FaqCard({required this.faq});

  @override
  State<_FaqCard> createState() => _FaqCardState();
}

class _FaqCardState extends State<_FaqCard> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFD9E5DC)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          setState(() {
            expanded = !expanded;
          });
        },

        child: Padding(
          padding: const EdgeInsets.all(14),

          child: Column(
            children: [
              Row(
                children: [
                  Icon(widget.faq.icon, color: const Color(0xFF175B2A), size: 24),

                  const SizedBox(width: 12),

                  Expanded(
                    child: Text(
                      widget.faq.question,
                      style: const TextStyle(
                        color: Color(0xFF26352B),
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),

                  const SizedBox(width: 8),

                  Icon(
                    expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                    color: const Color(0xFF175B2A),
                    size: 28,
                  ),
                ],
              ),

              if (expanded) ...[
                const SizedBox(height: 10),

                Align(
                  alignment: Alignment.centerLeft,

                  child: Text(
                    widget.faq.answer,
                    style: const TextStyle(
                      color: Color(0xFF26352B),
                      fontSize: 15,
                      height: 1.45,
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
