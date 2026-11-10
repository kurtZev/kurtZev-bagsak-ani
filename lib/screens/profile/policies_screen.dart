import 'package:flutter/material.dart';

import '../../config/app_info.dart';
import '../../theme/app_colors.dart';
import '../../widgets/contact_row.dart';
import 'delete_account_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
/// Policy dates live in [AppInfo].
const String _effectiveDate = AppInfo.policiesEffectiveDate;
const String _lastUpdated = AppInfo.policiesLastUpdated;

/// Ids of the policy sections, used to open the page on a given section.
class PolicySectionId {
  const PolicySectionId._();

  static const String privacy = 'privacy';
  static const String terms = 'terms';
  static const String seller = 'seller';
  static const String buyer = 'buyer';
  static const String marketplace = 'marketplace';
  static const String aiScanner = 'ai-scanner';
  static const String location = 'location';
  static const String messaging = 'messaging';
  static const String reviews = 'reviews';
  static const String subscription = 'subscription';
  static const String payment = 'payment';
  static const String accountData = 'account-data';
  static const String contact = 'contact';
}

/// Profile → Settings → Policies & Legal.
///
/// Every statement below describes what the app and the Django backend do
/// today. Business, contact and legal values come from [AppInfo]; anything the
/// owner has not supplied yet shows a bracketed marker — never a made-up
/// value.
class PoliciesScreen extends StatefulWidget {
  /// Section to show expanded when the page opens, e.g. [PolicySectionId.terms].
  final String? initialSectionId;

  const PoliciesScreen({super.key, this.initialSectionId});

  @override
  State<PoliciesScreen> createState() => _PoliciesScreenState();
}

class _PoliciesScreenState extends State<PoliciesScreen> {
  late final Set<String> _expanded = {
    if (widget.initialSectionId != null) widget.initialSectionId!,
  };

  void _toggle(String id) {
    setState(() {
      if (!_expanded.remove(id)) _expanded.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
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
                        onPressed: () => Navigator.maybePop(context),
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppColors.primaryGreen,
                          size: 26,
                        ),
                        tooltip: 'Back',
                      ),

                      const SizedBox(width: AppSpace.xxs),

                      Expanded(
                        child: Text(
                          'Policies & Legal',
                          overflow: TextOverflow.ellipsis,
                          style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                        ),
                      ),
                    ],
                  ),
                ),

                // CONTENT
                Expanded(
                  child: ListView(
                    key: const ValueKey('policies-list'),
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
                    children: [
                      _intro(),

                      const SizedBox(height: AppSpace.lg),

                      for (final section in _sections) ...[
                        _PolicyCard(
                          key: ValueKey('policy-section-${section.id}'),
                          section: section,
                          expanded: _expanded.contains(section.id),
                          onTap: () => _toggle(section.id),
                        ),
                        const SizedBox(height: AppSpace.md),
                      ],

                      const SizedBox(height: AppSpace.sm),

                      _disclaimer(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // INTRO

  Widget _intro() {
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'BagsakAni',
            style: TextStyle(
              color: AppColors.primaryGreen,
              fontSize: AppTextSize.body,
              fontWeight: FontWeight.w700,
            ),
          ),

          const SizedBox(height: AppSpace.xs),

          Text(
            'Policies & Legal',
            style: TextStyle(
              color: AppColors.primaryText,
              fontSize: AppTextSize.headline,
              fontWeight: FontWeight.w800,
            ),
          ),

          const SizedBox(height: AppSpace.sm),

          Text(
            'Please review our policies and terms before using BagsakAni.',
            style: TextStyle(
              color: AppColors.secondaryText,
              fontSize: AppTextSize.body,
              height: 1.4,
            ),
          ),

          const SizedBox(height: AppSpace.md),

          _DateLine(icon: Icons.event_available_outlined, text: 'Effective date: $_effectiveDate'),
          const SizedBox(height: AppSpace.xs),
          _DateLine(icon: Icons.update_rounded, text: 'Last updated: $_lastUpdated'),
        ],
      ),
    );
  }

  // DISCLAIMER

  Widget _disclaimer() {
    return Container(
      key: const ValueKey('policies-disclaimer'),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: AppColors.secondaryText, size: 20),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Text(
              'These policies are provided for informational purposes and '
              'should be reviewed and finalized according to the applicable '
              'laws and regulations before production use.',
              style: TextStyle(
                color: AppColors.secondaryText,
                fontSize: AppTextSize.small,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DateLine extends StatelessWidget {
  final IconData icon;
  final String text;

  const _DateLine({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: AppColors.secondaryText, size: 18),
        const SizedBox(width: AppSpace.sm),
        Expanded(child: Text(text, style: context.text.bodySmall)),
      ],
    );
  }
}

// POLICY CARD — tap the header to show or hide the section.

class _PolicyCard extends StatelessWidget {
  final _PolicySection section;
  final bool expanded;
  final VoidCallback onTap;

  const _PolicyCard({
    super.key,
    required this.section,
    required this.expanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: InkWell(
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.md, AppSpace.md),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.elevatedSurface,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      child: Icon(section.icon, color: AppColors.primaryGreen, size: 22),
                    ),

                    const SizedBox(width: AppSpace.md),

                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            section.title,
                            style: context.text.titleMedium,
                          ),
                          const SizedBox(height: AppSpace.xxs),
                          Text(
                            section.summary,
                            style: TextStyle(
                              color: AppColors.secondaryText,
                              fontSize: AppTextSize.small,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(width: AppSpace.sm),

                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        Icons.keyboard_arrow_down,
                        color: AppColors.primaryGreen,
                        size: 28,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: expanded
                ? Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: AppColors.border)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Effective date: $_effectiveDate  ·  Last updated: $_lastUpdated',
                          style: context.text.bodySmall,
                        ),
                        const SizedBox(height: AppSpace.xs),
                        for (final block in section.blocks) block.build(),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

// CONTENT BLOCKS

abstract class _Block {
  const _Block();

  Widget build();
}

/// A small heading inside a section.
class _H extends _Block {
  final String text;

  const _H(this.text);

  @override
  Widget build() {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.md, bottom: AppSpace.sm),
      child: Text(
        text,
        style: TextStyle(
          color: AppColors.primaryGreen,
          fontSize: AppTextSize.body,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// A short paragraph.
class _P extends _Block {
  final String text;

  const _P(this.text);

  @override
  Widget build() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.sm),
      child: Text(
        text,
        style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.45),
      ),
    );
  }
}

/// A bullet list.
class _B extends _Block {
  final List<String> items;

  const _B(this.items);

  @override
  Widget build() {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.sm, right: AppSpace.md, left: AppSpace.xxs),
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: AppColors.primaryGreen,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      item,
                      style: TextStyle(
                        color: AppColors.primaryText,
                        fontSize: AppTextSize.body,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A highlighted notice. [important] uses the warning tint for safety notes;
/// otherwise it is the neutral green tint used for placeholders and tips.
class _Note extends _Block {
  final String text;
  final bool important;

  const _Note(this.text, {this.important = false});

  @override
  Widget build() {
    final accent = important ? AppColors.warning : AppColors.primaryGreen;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSpace.xs, bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: important ? AppColors.warningSoft : AppColors.elevatedSurface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: accent.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            important ? Icons.warning_amber_rounded : Icons.info_outline,
            color: accent,
            size: 20,
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: AppColors.primaryText, fontSize: AppTextSize.body, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

/// A contact detail row (see [ContactRow]); emails open the mail app.
class _Contact extends _Block {
  final IconData icon;
  final String label;
  final String value;
  final bool isEmail;

  const _Contact(this.label, this.value, {this.icon = Icons.info_outline}) : isEmail = false;

  const _Contact.email(this.label, this.value)
      : icon = Icons.email_outlined,
        isEmail = true;

  @override
  Widget build() {
    return isEmail
        ? ContactRow.email(label: label, email: value)
        : ContactRow(icon: icon, label: label, value: value);
  }
}

// SECTION MODEL

class _PolicySection {
  final String id;
  final IconData icon;
  final String title;
  final String summary;
  final List<_Block> blocks;

  const _PolicySection({
    required this.id,
    required this.icon,
    required this.title,
    required this.summary,
    required this.blocks,
  });
}

// POLICY CONTENT

const String _privacyEmail = AppInfo.privacyEmail;

String _orPending(String? value, String what) => value ?? AppInfo.pending(what);

final List<_PolicySection> _sections = [
  // 1. PRIVACY POLICY
  _PolicySection(
    id: PolicySectionId.privacy,
    icon: Icons.shield_outlined,
    title: 'Privacy Policy',
    summary: 'What we collect, why, and how it is protected.',
    blocks: [
      _P('BagsakAni collects only the information needed to run the '
          'marketplace: your account, your orders, and the tools you choose '
          'to use.'),
      _H('Information we collect'),
      _B([
        'Account: your name, email address, password (stored in hashed form, '
            'never as plain text), optional phone number, profile photo and '
            'email verification status.',
        'Addresses: saved delivery addresses, recipient name and phone, '
            'delivery notes, and the drop-off point you pin on the map.',
        'Location: your device location, only when you allow it, to show '
            'nearby stores and to help you pick an address or shop location.',
        'Seller information: shop name, owner name, seller type, produce '
            'type, contact number, shop address, barangay, map pin, opening '
            'hours, delivery settings, shop photos, and the verification '
            'document and ID/permit number you submit when applying.',
        'Products: listings, photos, prices, stock, units, categories and '
            'selling options.',
        'Cart and orders: items in your cart, orders, order status, the '
            'chosen payment method, and meet-up, pickup or delivery details.',
        'Subscriptions: plan requests, the payment method and any payment '
            'reference number you enter, and the approval status.',
        'Messages: chat messages and images you send to buyers or sellers.',
        'Reviews: ratings, written reviews and review photos.',
        'Device and notifications: a push-notification token for your device '
            'and your notification preferences.',
        'AI Freshness Scanner: product photos you submit for a scan, the '
            'result (status and score) and how many scans you have used.',
      ]),
      _H('How we use it'),
      _B([
        'To create and secure your account and keep you signed in.',
        'To show products, stores and sellers, including nearby ones.',
        'To process orders and let buyers and sellers arrange delivery, '
            'pickup or meet-up.',
        'To review seller applications and subscription requests.',
        'To send order, chat and account notifications.',
        'To run the AI Freshness Scanner when a seller requests a scan.',
        'To keep the marketplace safe and investigate reports of misuse.',
      ]),
      _H('Storage and protection'),
      _P('Your information is stored on BagsakAni\'s servers and database. '
          'Access to your data requires your signed-in account, seller '
          'verification documents are kept in private storage, and passwords '
          'are hashed. No online service can promise perfect security, so '
          'please also protect your password and device.'),
      _H('Who we share it with'),
      _B([
        'Other users, only as needed: sellers see the buyer name, contact '
            'number and delivery or meet-up details of their orders; buyers '
            'see a seller\'s shop profile, location and listings.',
        'Google (Gemini AI) receives the product photos you submit to the '
            'AI Freshness Scanner so they can be analysed.',
        'Google Firebase Cloud Messaging is used to deliver push '
            'notifications to your device.',
        'Map services such as OpenStreetMap supply map tiles and routes.',
        'Cloud hosting and database providers that run BagsakAni\'s servers.',
        'Authorities, when required by law.',
      ]),
      _P('BagsakAni does not sell your personal information.'),
      _H('Data retention'),
      _P(AppInfo.dataRetention),
      _P(AppInfo.transactionRecordRetention),
      _H('Your rights'),
      _P('You may have rights under the Philippine Data Privacy Act of 2012 '
          '(Republic Act No. 10173), including the right to be informed, to '
          'access, to correct, to object and to request deletion of your '
          'personal data. You can update your name, phone, photo and '
          'addresses in the app at any time, and delete your account in the '
          'app under Settings → Account & data → Delete account. See '
          '"Account & Data Rights" for '
          'deletion requests.'),
      _H('Privacy contact'),
      _Contact.email(AppInfo.privacyContactTitle, _privacyEmail),
    ],
  ),

  // 2. TERMS & CONDITIONS
  _PolicySection(
    id: PolicySectionId.terms,
    icon: Icons.description_outlined,
    title: 'Terms & Conditions',
    summary: 'The rules for using BagsakAni.',
    blocks: [
      _P('By creating an account or using BagsakAni, you agree to these '
          'Terms and to the other policies on this page.'),
      _H('Eligibility'),
      _B([
        'You must be at least ${AppInfo.minimumAge} years old to create and '
            'use a BagsakAni account.',
        'You must give accurate information and verify your email address.',
        'Selling requires an approved seller application.',
      ]),
      _H('Your account'),
      _B([
        'Keep your password private. You are responsible for activity on '
            'your account.',
        'One person or business should not create accounts to avoid limits, '
            'suspensions or the one-time free trial.',
        'Tell us right away if you believe your account was accessed without '
            'permission.',
      ]),
      _H('Buyers and sellers'),
      _P('BagsakAni is a marketplace that connects buyers with local farmers '
          'and sellers. Sellers — not BagsakAni — sell the products and are '
          'responsible for them. The Buyer Policy and Seller Policy below form '
          'part of these Terms.'),
      _H('Listings, prices and availability'),
      _B([
        'Product descriptions, photos, prices, units and stock must be '
            'accurate and kept up to date.',
        'Prices are set by sellers. An order is subject to stock and to the '
            'seller preparing and fulfilling it.',
      ]),
      _H('Orders and cancellation'),
      _B([
        'Orders move through: Pre-order (awaiting harvest), Waiting for the '
            'seller, Preparing, Ready (on the way, ready to meet or ready for '
            'pickup), and Completed.',
        'A buyer can cancel in the app while the order is Pre-order, Waiting '
            'for the seller or Preparing. Once it is Ready or Completed it can '
            'no longer be cancelled in the app.',
      ]),
      _H('Delivery, pickup and meet-up'),
      _P('Each order uses one of three methods: Delivery (only when the '
          'seller offers it), Store Pickup, or Meet Up with Seller. Buyers and '
          'sellers must follow the address, time and place agreed for the '
          'order.'),
      _H('Payment, subscriptions and refunds'),
      _P('Orders are paid by Cash on Delivery, directly to the seller. Seller '
          'plans are covered in the Subscription and Payment policies. '
          'BagsakAni does not hold order payments, so refunds for orders are '
          'settled between the buyer and the seller.'),
      _H('Prohibited activities'),
      _B([
        'Selling illegal, unsafe, counterfeit or misrepresented products.',
        'Fraud, scams, fake orders, or fake or manipulated reviews.',
        'Harassment, threats, hate speech or spam.',
        'Misusing another person\'s information or account.',
        'Interfering with the app, its servers or other users.',
      ]),
      _H('Suspension and termination'),
      _P('BagsakAni may remove content, restrict features, or suspend or '
          'close an account that breaks these Terms or puts other users at '
          'risk.'),
      _H('Intellectual property'),
      _P('The BagsakAni name, logo and app belong to BagsakAni. You keep '
          'ownership of the photos and text you upload and allow BagsakAni to '
          'display them in the app to run the marketplace. Only upload content '
          'you own or have permission to use.'),
      _H('Limitation of liability'),
      _P('BagsakAni provides the app "as is". To the extent allowed by law, '
          'BagsakAni is not responsible for the quality, safety or legality of '
          'products sold by sellers, for arrangements made between users, or '
          'for losses caused by relying on AI assessments. Nothing in these '
          'Terms limits rights you have under Philippine consumer law.'),
      _H('Governing law'),
      _P('These policies and the use of BagsakAni are governed by the laws of '
          'the ${AppInfo.governingLaw}, without prejudice to any rights that '
          'users may have under applicable Philippine laws and regulations.'),
      _H('Changes to these Terms'),
      _P('We may update these Terms. The "Last updated" date at the top of '
          'this page shows the latest version. Continuing to use BagsakAni '
          'after a change means you accept the updated Terms.'),
    ],
  ),

  // 3. SELLER POLICY
  _PolicySection(
    id: PolicySectionId.seller,
    icon: Icons.storefront_outlined,
    title: 'Seller Policy',
    summary: 'What we expect from every seller.',
    blocks: [
      _P('Sellers apply through "Become a Seller". An application is Pending '
          'until it is reviewed, then Approved or Rejected. Only approved '
          'sellers can list products.'),
      _H('Sellers must'),
      _B([
        'Provide accurate product names, descriptions, categories, units, '
            'prices and quantities.',
        'Use genuine photos of the actual product being sold.',
        'Keep stock accurate and mark items unavailable when sold out.',
        'Fulfil confirmed orders, or tell the buyer promptly through chat if '
            'they cannot.',
        'Give accurate shop, pickup, meet-up and delivery information, '
            'including the shop\'s map location.',
        'Make sure every product is legal to sell and safe to use or eat.',
      ]),
      _H('Sellers must not'),
      _B([
        'List prohibited or illegal products.',
        'Create fake orders, or manipulate ratings or reviews.',
        'Scam buyers, ask for payment outside the agreed order, or change '
            'the price after an order is placed.',
        'Misuse buyer contact or address details for anything other than the '
            'order.',
      ]),
      _H('Fees'),
      _B([
        'BagsakAni does not currently charge sellers a percentage commission '
            '(${AppInfo.sellerCommissionPercent}%) on individual product sales.',
        'Sellers are responsible for any applicable payment, delivery or '
            'third-party charges that may apply to a transaction.',
        "BagsakAni's current monetization comes from its subscription plans "
            'rather than a commission on each sale.',
        'If a commission is introduced in the future, this policy will be '
            'updated before it is charged.',
      ]),
      _H('Enforcement'),
      _P('Violations may lead to listing removal, feature restrictions, or '
          'suspension of the seller account.'),
    ],
  ),

  // 4. BUYER POLICY
  _PolicySection(
    id: PolicySectionId.buyer,
    icon: Icons.shopping_bag_outlined,
    title: 'Buyer Policy',
    summary: 'Ordering fairly and safely.',
    blocks: [
      _H('Buyers must'),
      _B([
        'Give an accurate name, phone number and delivery address.',
        'Place only genuine orders they intend to receive and pay for.',
        'Follow the seller\'s delivery, pickup or meet-up instructions.',
        'Communicate respectfully with sellers.',
        'Inspect products on receipt, especially fresh produce, before '
            'paying where possible.',
        'Report suspicious listings, messages or sellers to BagsakAni '
            'support.',
      ]),
      _H('Buyers must not'),
      _B([
        'Place fake or prank orders.',
        'Repeatedly order and fail to show up or pay.',
      ]),
      _H('Cancellations and refunds'),
      _B([
        'Open the order in My Orders and tap Cancel while it is Pre-order, '
            'Waiting for the seller or Preparing. The seller is notified '
            'automatically.',
        'Once the seller has marked the order Ready, contact the seller '
            'through chat instead.',
        'Payment is Cash on Delivery to the seller, so there is no in-app '
            'refund. Any refund or replacement is arranged with the seller.',
        'If a seller does not resolve a problem, contact BagsakAni support.',
      ]),
    ],
  ),

  // 5. PRODUCT & MARKETPLACE POLICY
  _PolicySection(
    id: PolicySectionId.marketplace,
    icon: Icons.inventory_2_outlined,
    title: 'Marketplace & Product Policy',
    summary: 'What may and may not be sold.',
    blocks: [
      _H('Not allowed on BagsakAni'),
      _B([
        'Products that are illegal or restricted under Philippine laws and '
            'regulations.',
        'Unsafe products, including spoiled, contaminated or recalled food.',
        'Fake or counterfeit products.',
        'Listings with misleading descriptions, photos, weights or prices.',
        'Items unrelated to the listing\'s category or unit.',
      ]),
      _H('Prohibited items'),
      _P('BagsakAni prohibits listings involving:'),
      _B([
        'Illegal drugs, controlled substances, and drug paraphernalia.',
        'Firearms, ammunition, explosives, and other prohibited weapons.',
        'Stolen goods or goods that the seller does not have the legal right '
            'to sell.',
        'Counterfeit, fake, or unauthorized branded products.',
        'Products that infringe copyrights, trademarks, patents, or other '
            'intellectual-property rights.',
        'Human organs, human remains, or products involving human '
            'exploitation.',
        'Child sexual abuse material or any sexual exploitation involving '
            'minors.',
        'Pornographic or sexually explicit products or services.',
        'Adult sexual services.',
        'Products or services that facilitate prostitution or human '
            'trafficking.',
        'Hazardous, toxic, radioactive, or otherwise dangerously regulated '
            'materials.',
        'Illegal pesticides, chemicals, or agricultural substances.',
        'Products prohibited from sale under applicable Philippine laws or '
            'regulations.',
        'Wildlife, endangered species, or products made from protected '
            'wildlife.',
        'Items obtained through fraud, theft, or other unlawful activity.',
        'Gambling-related goods or illegal gambling services.',
        'Personal information, stolen accounts, passwords, or credentials.',
        'Malware, hacking tools, or services intended to facilitate '
            'unauthorized access.',
        'Fake government documents, IDs, licenses, certificates, or other '
            'fraudulent documents.',
        'Products making fraudulent, deceptive, or medically unsupported '
            'claims.',
        'Recalled or dangerously defective products when the seller is aware '
            'of the recall or defect.',
        'Any other product or service that BagsakAni determines is illegal, '
            'unsafe, fraudulent, or inappropriate for the marketplace.',
      ]),
      _P('For agricultural products, sellers must comply with applicable '
          'Philippine laws and regulations concerning the sale, handling, '
          'labeling, and distribution of agricultural goods.'),
      _H('Seller responsibility'),
      _P('Sellers are responsible for making sure their products are legal, '
          'safe and accurately described, and for any permits their products '
          'need.'),
      _H('Removal of listings'),
      _P('BagsakAni may remove or hide listings that break this policy and '
          'may restrict the seller\'s account. BagsakAni is not a government '
          'regulator; serious safety or legal concerns should also be '
          'reported to the proper authorities.'),
    ],
  ),

  // 6. AI FRESHNESS SCANNER POLICY
  _PolicySection(
    id: PolicySectionId.aiScanner,
    icon: Icons.document_scanner_outlined,
    title: 'AI Freshness Scanner Policy',
    summary: 'What an AI freshness result does and does not mean.',
    blocks: [
      _Note(
        'The AI Freshness Scanner is an assistance tool. Its result is NOT a '
        'guarantee that a product is safe to eat.',
        important: true,
      ),
      _H('How it works'),
      _P('Sellers can scan a product photo. The photo is analysed by an AI '
          'model (Google Gemini), which first checks that a product is '
          'visible, then estimates its visible freshness from the image.'),
      _H('Possible results'),
      _B([
        'Fresh — looks fresh in the photo.',
        'Moderately Fresh — acceptable, with some visible signs of age.',
        'Not Fresh — visible signs of poor freshness.',
        'Needs review — the AI could not decide with confidence.',
        'Invalid image — no product could be detected, or the photo is not '
            'clear enough.',
      ]),
      _P('Only a Fresh result gives a listing the "Fresh & Verified" badge, '
          'and the badge expires after a limited time, so it reflects a '
          'recent scan only.'),
      _H('Limits of the assessment'),
      _B([
        'It judges only what is visible in one photo. It cannot detect '
            'bacteria, chemical residue, internal spoilage or allergens.',
        'Results can be wrong because of image quality, lighting, angle, '
            'background, or the product\'s condition.',
        'Buyers and sellers should always inspect products themselves.',
        'Do not rely only on an AI result for health or food-safety '
            'decisions.',
      ]),
      _P('BagsakAni is not responsible for decisions made solely on the basis '
          'of an AI assessment. Scan allowances depend on the seller\'s plan; '
          'see the Subscription Policy.'),
    ],
  ),

  // 7. LOCATION POLICY
  _PolicySection(
    id: PolicySectionId.location,
    icon: Icons.location_on_outlined,
    title: 'Location Policy',
    summary: 'When and why BagsakAni uses location.',
    blocks: [
      _H('We use location to'),
      _B([
        'Show nearby sellers and shops on the Nearby Stores map.',
        'Let sellers pin their shop and store locations on the map.',
        'Let buyers pin an exact delivery drop-off point.',
        'Show distance and directions to a shop for pickup or meet-up.',
        'Make the marketplace more relevant to your area.',
      ]),
      _H('Your control'),
      _B([
        'Device location is requested only when you open a feature that '
            'needs it, and only while the app is in use.',
        'You can deny or turn off location permission in your phone '
            'settings. You can still browse and type an address manually.',
        'A seller\'s shop location is shown to buyers. Sellers can remove '
            'their shop from the map.',
      ]),
    ],
  ),

  // 8. MESSAGING POLICY
  _PolicySection(
    id: PolicySectionId.messaging,
    icon: Icons.chat_bubble_outline,
    title: 'Messaging Policy',
    summary: 'Acceptable use of buyer-seller chat.',
    blocks: [
      _H('Use chat for'),
      _B([
        'Questions about products, stock and prices.',
        'Arranging orders, delivery, pickup and meet-ups.',
        'Sharing product or order photos.',
      ]),
      _H('Not allowed'),
      _B([
        'Harassment, threats, insults or hate speech.',
        'Scams, phishing links or requests for passwords or one-time codes.',
        'Spam or unrelated advertising.',
        'Illegal activity.',
        'Sharing sensitive personal information that the order does not '
            'need, such as ID numbers or bank details.',
      ]),
      _P('If you report a problem to BagsakAni support, the related messages '
          'may be reviewed. Accounts that misuse chat may be restricted or '
          'suspended.'),
    ],
  ),

  // 9. REVIEWS & RATINGS POLICY
  _PolicySection(
    id: PolicySectionId.reviews,
    icon: Icons.star_outline_rounded,
    title: 'Reviews & Ratings Policy',
    summary: 'Keeping reviews honest and helpful.',
    blocks: [
      _B([
        'Reviews can only be written for a completed order, once per seller '
            'per order.',
        'Reviews must describe your genuine experience.',
        'No fake reviews, paid reviews, or reviews of your own shop.',
        'No review manipulation, such as pressuring buyers or trading '
            'reviews.',
        'No harassment, abusive language or personal information.',
        'No false or misleading claims.',
        'Review photos must be your own and relate to the order.',
      ]),
      _P('BagsakAni may remove reviews that break this policy.'),
    ],
  ),

  // 10. SUBSCRIPTION POLICY
  _PolicySection(
    id: PolicySectionId.subscription,
    icon: Icons.workspace_premium_outlined,
    title: 'Subscription Policy',
    summary: 'Seller plans, limits, approval and expiry.',
    blocks: [
      _P('Browsing, ordering and chatting do not require a paid plan. '
          'Sellers choose one of the seller plans below, and buyers may '
          'choose an optional paid buyer plan (see "Buyer plans").'),
      _H('Pro Trial'),
      _B([
        '14 days, given once per account (and per email address) to new '
            'sellers.',
        'Up to 50 products and 3 photos per product.',
        '30 AI Freshness Scans for the whole trial.',
      ]),
      _H('Free'),
      _B([
        'Applies after the trial, or when a paid plan ends.',
        'Up to 10 products and 3 photos per product.',
        '5 AI Freshness Scans per calendar month.',
      ]),
      _H('Pro — ₱99 for 30 days'),
      _B([
        'Up to 50 products and 10 photos per product.',
        '30 AI Freshness Scans per 30 days.',
        '1 product promotion and 1 featured product every 30 days (each runs '
            'for 7 days).',
        'Advanced analytics, priority listing, priority support, scheduled '
            'sales and store customization.',
      ]),
      _H('Premium — ₱399 for 90 days'),
      _B([
        'Up to 100 products and 20 photos per product.',
        '150 AI Freshness Scans per 90-day term (they do not refill '
            'monthly; renewing starts a new term with a new 150).',
        '3 product promotions and 3 featured products every 30 days.',
        'Up to 10 additional store locations and a sales report.',
        'Premium seller badge, plus everything in Pro.',
      ]),
      _H('Included on every plan'),
      _P('Basic sales summary, reminders, new-harvest alerts, bulk pricing, '
          'pre-orders, and showing your shop on the map.'),
      _H('Requesting, approval and activation'),
      _B([
        'Choose Pro or Premium, pay through GCash, then submit the GCash '
            'reference number, the amount paid and the receipt. This creates '
            'a Pending request.',
        'An administrator reviews the request and marks it Approved or '
            'Rejected (with a reason).',
        'Benefits start only when the request is approved, and the term is '
            'counted from activation.',
        'While a request is pending, your current plan stays unchanged.',
      ]),
      _H('Expiry, renewal and cancellation'),
      _B([
        'Plans do not renew automatically. When the term ends, the account '
            'returns to Free.',
        'To continue, submit a new request for the plan.',
        'Cancelling withdraws any pending request and returns the store to '
            'Free right away.',
        'On Free, you cannot add products or photos beyond the Free limits.',
        'AI scans that fail with an error, or whose photo the AI cannot '
            'use, are not counted against your allowance.',
        'A request submitted before a price change keeps the price it was '
            'submitted with.',
      ]),
      _H('Buyer plans'),
      _B([
        'Buyer plans, their prices, terms and benefits are set by BagsakAni '
            'and shown in the app under Profile → Plan.',
        'The Free buyer plan needs no subscription.',
        'To subscribe to a paid buyer plan, pay through GCash and upload the '
            'receipt. This creates a Pending request.',
        'Benefits start only when an administrator approves the request. '
            'Buyer plans do not renew automatically and end when the term '
            'expires.',
      ]),
      _H('Refunds'),
      _P('Subscription payments are generally non-refundable once a '
          'subscription has been activated.'),
      _B([
        'A subscription provides access for its purchased period and does not '
            'automatically qualify for a prorated refund when you stop using '
            'the service.',
        'Refunds may be considered for duplicate payments, incorrect charges, '
            'failed activation where payment was successfully received, or '
            'other verified technical or payment errors.',
        'Refund requests must be sent to ${AppInfo.supportEmail}. BagsakAni '
            'may ask for the GCash reference number and other payment details '
            'needed to verify the transaction.',
        'Approved refunds are handled by BagsakAni administrators using the '
            'applicable payment process.',
        'Account deletion or cancellation does not by itself create a refund '
            'entitlement for an already activated subscription.',
        'Promotional and trial access has no cash value and is not '
            'refundable.',
      ]),
      _Contact.email('Refund requests', AppInfo.supportEmail),
    ],
  ),

  // 11. PAYMENT POLICY
  _PolicySection(
    id: PolicySectionId.payment,
    icon: Icons.payments_outlined,
    title: 'Payment Policy',
    summary: 'How orders and plans are paid.',
    blocks: [
      _H('Orders'),
      _B([
        'Cash on Delivery is currently the only payment method for orders.',
        'You pay the seller in cash when you receive the order by delivery, '
            'store pickup or meet-up.',
        'BagsakAni does not collect or hold payment for orders.',
        'Inspect the items and count your change before completing the '
            'payment.',
      ]),
      _H('Subscriptions'),
      _B([
        'Seller plans (Pro and Premium) and paid buyer plans are paid through '
            'GCash. The app does not charge cards or e-wallets directly.',
        'The GCash account name, number, QR code and payment instructions are '
            'shown on the payment screen when you request a plan. They are '
            'set by BagsakAni and may change, so always use the details shown '
            'there.',
        'Seller plans: choose Pro (₱99 for 30 days) or Premium (₱399 for 90 '
            'days), view the GCash details, pay, then enter the GCash '
            'reference number and the amount paid, attach the receipt and '
            'submit.',
        'Buyer plans: choose a plan, pay through GCash, upload the receipt '
            'and submit.',
        'An administrator checks the payment. The plan starts only when the '
            'request is Approved. If the payment cannot be confirmed, or the '
            'amount paid does not match the plan price, the request may be '
            'Rejected.',
      ]),
      _H('Refunds'),
      _P('Order refunds are arranged between buyer and seller because '
          'payment is made directly to the seller. Subscription refunds follow '
          'the Subscription Policy.'),
      _H('Payment security'),
      _B([
        'BagsakAni never asks for your card number, PIN, OTP or e-wallet '
            'password in chat.',
        'Only pay through the agreed method for your order or plan.',
        'Report anyone asking for payment outside an order to BagsakAni '
            'support.',
      ]),
    ],
  ),

  // 12. ACCOUNT & DATA RIGHTS
  _PolicySection(
    id: PolicySectionId.accountData,
    icon: Icons.manage_accounts_outlined,
    title: 'Account & Data Rights',
    summary: 'Correcting your data and deleting your account.',
    blocks: [
      _H('How to delete your account'),
      _B([
        'In the app, open Profile → Settings → Account & data → Delete '
            'account.',
        'Enter your password, confirm that you understand the deletion is '
            'permanent, and tap Delete my account.',
        'Orders in progress must be completed or cancelled first. Admin '
            'accounts are closed by the BagsakAni team instead.',
        'Deletion is permanent and cannot be undone.',
        'If you cannot use the app, send a request from your registered email '
            'address to $_privacyEmail. We may ask you to confirm your '
            'identity.',
      ]),
      _Contact.email(AppInfo.privacyContactTitle, _privacyEmail),
      _H('What is deleted'),
      _B(DeleteAccountScreen.deleted),
      _H('What is kept'),
      _B(DeleteAccountScreen.kept),
      _P('These records are kept only for legal, financial, security, '
          'fraud-prevention and dispute-resolution purposes. Deleting your '
          'account does not by itself entitle you to a refund of an active '
          'subscription.'),
      _H('Correcting your information'),
      _B([
        'Edit your name, phone number and photo with Edit profile.',
        'Manage your addresses during checkout.',
        'Sellers can edit shop details in their seller profile.',
        'For anything you cannot change yourself, contact $_privacyEmail.',
      ]),
    ],
  ),

  // 13. CONTACT & SUPPORT
  _PolicySection(
    id: PolicySectionId.contact,
    icon: Icons.support_agent_outlined,
    title: 'Contact & Support',
    summary: 'How to reach BagsakAni.',
    blocks: [
      _H('Support'),
      _Contact.email('Support email', AppInfo.supportEmail),
      _Contact('Support hours', AppInfo.supportHours, icon: Icons.access_time),
      _Contact('Response time', AppInfo.responseTime, icon: Icons.schedule_send_outlined),
      _H('Privacy concerns'),
      _Contact.email(AppInfo.privacyContactTitle, _privacyEmail),
      _H('Business information'),
      _Contact('App name', AppInfo.appName, icon: Icons.eco_outlined),
      _Contact(
        'Project team',
        '${AppInfo.operatorName}: ${AppInfo.teamMembers.join(', ')}',
        icon: Icons.groups_outlined,
      ),
      _Contact(
        'Registered business name',
        _orPending(AppInfo.registeredBusinessName, 'REGISTERED BUSINESS NAME'),
        icon: Icons.badge_outlined,
      ),
      _Contact(
        'DTI / SEC registration',
        _orPending(AppInfo.businessRegistration, 'DTI / SEC REGISTRATION NUMBER'),
        icon: Icons.verified_outlined,
      ),
      _Contact(
        'NPC registration',
        _orPending(AppInfo.npcRegistration, 'NPC REGISTRATION NUMBER'),
        icon: Icons.privacy_tip_outlined,
      ),
      _Contact(
        'Business address',
        _orPending(AppInfo.businessAddress, 'BUSINESS ADDRESS'),
        icon: Icons.location_on_outlined,
      ),
      _P('You can also find answers in Help from your Profile.'),
    ],
  ),
];

// KNOWLEDGE-BASE EXPORT

/// The official policies above as Markdown, one document per section, keyed
/// by section id. BagsakAni AI answers policy questions from these exact
/// words: test/policies_knowledge_base_test.dart writes them to
/// bagsakani_backend/knowledge_base/documents/public/policies/ and fails when
/// the committed files no longer match this screen. Not shown in the UI.
///
/// Placeholders for details that are not finalized yet ([INSERT ...]) become
/// "not yet published", so the assistant never repeats a placeholder.
Map<String, String> policiesAsMarkdown() {
  String clean(String text) => text.replaceAll(RegExp(r'\[INSERT [^\]]*\]'), 'not yet published');
  final docs = <String, String>{};
  for (final section in _sections) {
    final out = StringBuffer()
      ..writeln('---')
      ..writeln('title: ${section.title}')
      ..writeln('category: policies')
      ..writeln('# Generated from lib/screens/profile/policies_screen.dart. Do not edit by hand.')
      ..writeln('---')
      ..writeln()
      ..writeln('# ${section.title}')
      ..writeln()
      ..writeln(clean(section.summary))
      ..writeln()
      ..writeln('Effective: $_effectiveDate. Last updated: $_lastUpdated.');
    for (final block in section.blocks) {
      out.writeln();
      if (block is _H) {
        out.writeln('## ${clean(block.text)}');
      } else if (block is _P) {
        out.writeln(clean(block.text));
      } else if (block is _B) {
        for (final item in block.items) {
          out.writeln('- ${clean(item)}');
        }
      } else if (block is _Note) {
        out.writeln('Note: ${clean(block.text)}');
      } else if (block is _Contact) {
        out.writeln('- ${clean(block.label)}: ${clean(block.value)}');
      }
    }
    docs[section.id] = out.toString();
  }
  return docs;
}
