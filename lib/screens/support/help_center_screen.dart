import 'package:flutter/material.dart';
import '../../config/app_info.dart';
import '../../theme/app_colors.dart';
import '../../widgets/contact_row.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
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

    final query = searchText.trim().toLowerCase();
    final filteredFaqs = faqs.where((faq) {
      if (query.isEmpty) return true;
      return faq.question.toLowerCase().contains(query) ||
          faq.answer.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: AppColors.primaryBackground,

      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 750),

            child: Column(
              children: [
                // HEADER
                Container(
                  color: AppColors.surface,
                  padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.lg, AppSpace.sm),

                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                        tooltip: 'Back',
                      ),

                      const SizedBox(width: AppSpace.xxs),

                      Text(
                        'Help',
                        style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                      ),
                    ],
                  ),
                ),

                // CONTENT
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),

                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // SEARCH BAR
                        TextField(
                          controller: _searchController,
                          style: const TextStyle(fontSize: AppTextSize.bodyLarge),
                          onChanged: (value) {
                            setState(() {
                              searchText = value;
                            });
                          },
                          decoration: InputDecoration(
                            prefixIcon: Icon(Icons.search, color: AppColors.primaryGreen, size: 26),
                            hintText: 'Search help',
                            fillColor: AppColors.inputBackground,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.lg),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                          ),
                        ),

                        const SizedBox(height: AppSpace.xl),

                        // QUESTIONS
                        Text(
                          'Common questions',
                          style: context.text.titleMedium,
                        ),

                        const SizedBox(height: AppSpace.md),

                        if (filteredFaqs.isEmpty)
                          _buildNoResults()
                        else
                          Column(
                            children: filteredFaqs.map((faq) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: AppSpace.md),
                                child: _FaqCard(faq: faq),
                              );
                            }).toList(),
                          ),

                        const SizedBox(height: AppSpace.lg),

                        // STILL NEED HELP
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(AppSpace.lg),

                          decoration: BoxDecoration(
                            color: AppColors.inputBackground,
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                            border: Border.all(color: AppColors.border),
                          ),

                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,

                            children: [
                              Text(
                                'Still need help?',
                                style: TextStyle(
                                  color: AppColors.primaryGreen,
                                  fontSize: AppTextSize.bodyLarge,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),

                              const SizedBox(height: AppSpace.xs),

                              Text(
                                'Support hours: ${AppInfo.supportHours}. '
                                'We usually reply ${AppInfo.responseTime.toLowerCase()}.',
                                style: TextStyle(
                                  color: AppColors.secondaryText,
                                  fontSize: AppTextSize.body,
                                  height: 1.4,
                                ),
                              ),

                              const SizedBox(height: AppSpace.md),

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
      padding: const EdgeInsets.all(AppSpace.xl),

      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),

      child: Column(
        children: [
          Icon(Icons.search_off, size: 36, color: AppColors.secondaryText),

          SizedBox(height: AppSpace.sm),

          Text(
            'Nothing found',
            style: context.text.titleMedium,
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

          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ContactRow.email(label: 'Support email', email: AppInfo.supportEmail),
                ContactRow(icon: Icons.access_time, label: 'Support hours', value: AppInfo.supportHours),
                ContactRow(
                  icon: Icons.schedule_send_outlined,
                  label: 'Response time',
                  value: AppInfo.responseTime,
                ),
              ],
            ),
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
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          setState(() {
            expanded = !expanded;
          });
        },

        child: Padding(
          padding: const EdgeInsets.all(AppSpace.lg),

          child: Column(
            children: [
              Row(
                children: [
                  Icon(widget.faq.icon, color: AppColors.primaryGreen, size: 24),

                  const SizedBox(width: AppSpace.md),

                  Expanded(
                    child: Text(
                      widget.faq.question,
                      style: context.text.titleMedium,
                    ),
                  ),

                  const SizedBox(width: AppSpace.sm),

                  Icon(
                    expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                    color: AppColors.primaryGreen,
                    size: 28,
                  ),
                ],
              ),

              if (expanded) ...[
                const SizedBox(height: AppSpace.md),

                Align(
                  alignment: Alignment.centerLeft,

                  child: Text(
                    widget.faq.answer,
                    style: TextStyle(
                      color: AppColors.primaryText,
                      fontSize: AppTextSize.body,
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
