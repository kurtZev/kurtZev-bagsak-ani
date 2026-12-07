import 'package:flutter/material.dart';
import 'package:bagsak_ani/widgets/motion.dart';
import '../../config/app_info.dart';
import '../../theme/app_colors.dart';
import '../../widgets/contact_row.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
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
  final List<_FaqItem> faqs = [
    _FaqItem(
      icon: Icons.receipt_long_outlined,
      question: l10n.howDoITrackMyOrder,
      answer: l10n.tapOrdersInTheBottomBar,
    ),
    _FaqItem(
      icon: Icons.payments_outlined,
      question: l10n.howDoIPay,
      answer: l10n.payInCashWhenYouReceive,
    ),
    _FaqItem(
      icon: Icons.local_shipping_outlined,
      question: l10n.howDoIGetMyOrder,
      answer: l10n.atCheckoutChooseToMeetUp,
    ),
    _FaqItem(
      icon: Icons.sync_outlined,
      question: l10n.somethingIsWrongWithMyOrder,
      answer: l10n.openTheProductAndTapChat,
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
                        tooltip: l10n.back,
                      ),

                      const SizedBox(width: AppSpace.xxs),

                      Text(
                        l10n.help,
                        style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                      ),
                    ],
                  ),
                ),

                // CONTENT
                Expanded(
                  child: Entrance(child: SingleChildScrollView(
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
                            hintText: l10n.searchHelp,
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
                          l10n.commonQuestions,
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
                                l10n.stillNeedHelp,
                                style: TextStyle(
                                  color: AppColors.primaryGreen,
                                  fontSize: AppTextSize.bodyLarge,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),

                              const SizedBox(height: AppSpace.xs),

                              Text(
                                l10n.supportHoursWeUsuallyReply(AppInfo.supportHours, AppInfo.responseTime.toLowerCase()),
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
                                  label: Text(l10n.contactSupport),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )),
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
            l10n.nothingFound,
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
          title: Text(l10n.contactSupport),

          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ContactRow.email(label: l10n.supportEmail, email: AppInfo.supportEmail),
                ContactRow(icon: Icons.access_time, label: l10n.supportHours, value: AppInfo.supportHours),
                ContactRow(
                  icon: Icons.schedule_send_outlined,
                  label: l10n.responseTime,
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

              child: Text(l10n.close),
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

                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: AppMotion.reduced(context) ? Duration.zero : AppMotion.medium,
                    curve: AppMotion.ease,
                    child: Icon(
                      Icons.keyboard_arrow_down,
                      color: AppColors.primaryGreen,
                      size: 28,
                    ),
                  ),
                ],
              ),

              // The answer opens and closes by growing, not by popping in.
              AnimatedSize(
                // One millisecond, not zero: AnimatedSize asserts on a zero duration.
                duration: AppMotion.reduced(context) ? const Duration(milliseconds: 1) : AppMotion.medium,
                curve: AppMotion.ease,
                alignment: Alignment.topCenter,
                child: !expanded
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: AppSpace.md),
                        child: Align(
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
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
