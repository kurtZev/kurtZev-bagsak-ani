import 'package:flutter/material.dart';

import '../../config/app_info.dart';
import '../../theme/app_colors.dart';
import '../../widgets/contact_row.dart';
import 'delete_account_screen.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';
/// Policy dates live in [AppInfo].
String get _effectiveDate => AppInfo.policiesEffectiveDate;
String get _lastUpdated => AppInfo.policiesLastUpdated;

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
                        tooltip: l10n.back,
                      ),

                      const SizedBox(width: AppSpace.xxs),

                      Expanded(
                        child: Text(
                          l10n.policiesLegal,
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
            l10n.policiesLegal,
            style: TextStyle(
              color: AppColors.primaryText,
              fontSize: AppTextSize.headline,
              fontWeight: FontWeight.w800,
            ),
          ),

          const SizedBox(height: AppSpace.sm),

          Text(
            l10n.pleaseReviewOurPoliciesAndTerms,
            style: TextStyle(
              color: AppColors.secondaryText,
              fontSize: AppTextSize.body,
              height: 1.4,
            ),
          ),

          const SizedBox(height: AppSpace.md),

          _DateLine(icon: Icons.event_available_outlined, text: l10n.effectiveDate(_effectiveDate)),
          const SizedBox(height: AppSpace.xs),
          _DateLine(icon: Icons.update_rounded, text: l10n.lastUpdated(_lastUpdated)),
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
              l10n.thesePoliciesAreProvidedForInformational,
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
                          l10n.effectiveDateLastUpdated(_effectiveDate, _lastUpdated),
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
    title: l10n.privacyPolicy,
    summary: l10n.whatWeCollectWhyAndHow,
    blocks: [
      _P(l10n.bagsakaniCollectsOnlyTheInformationNeeded),
      _H(l10n.informationWeCollect),
      _B([
        l10n.accountYourNameEmailAddressPassword,
        l10n.addressesSavedDeliveryAddressesRecipientName,
        l10n.locationYourDeviceLocationOnlyWhen,
        l10n.sellerInformationShopNameOwnerName,
        l10n.productsListingsPhotosPricesStockUnits,
        l10n.cartAndOrdersItemsInYour,
        l10n.subscriptionsPlanRequestsThePaymentMethod,
        l10n.messagesChatMessagesAndImagesYou,
        l10n.reviewsRatingsWrittenReviewsAndReview,
        l10n.deviceAndNotificationsAPushNotification,
        l10n.aiFreshnessScannerProductPhotosYou,
      ]),
      _H(l10n.howWeUseIt),
      _B([
        l10n.toCreateAndSecureYourAccount,
        l10n.toShowProductsStoresAndSellers,
        l10n.toProcessOrdersAndLetBuyers,
        l10n.toReviewSellerApplicationsAndSubscription,
        l10n.toSendOrderChatAndAccount,
        l10n.toRunTheAiFreshnessScanner,
        l10n.toKeepTheMarketplaceSafeAnd,
      ]),
      _H(l10n.storageAndProtection),
      _P(l10n.yourInformationIsStoredOnBagsakani),
      _H(l10n.whoWeShareItWith),
      _B([
        l10n.otherUsersOnlyAsNeededSellers,
        l10n.googleGeminiAiReceivesTheProduct,
        l10n.googleFirebaseCloudMessagingIsUsed,
        l10n.mapServicesSuchAsOpenstreetmapSupply,
        l10n.cloudHostingAndDatabaseProvidersThat,
        l10n.authoritiesWhenRequiredByLaw,
      ]),
      _P(l10n.bagsakaniDoesNotSellYourPersonal),
      _H(l10n.dataRetention),
      _P(AppInfo.dataRetention),
      _P(AppInfo.transactionRecordRetention),
      _H(l10n.yourRights),
      _P(l10n.youMayHaveRightsUnderThe),
      _H(l10n.privacyContact),
      _Contact.email(AppInfo.privacyContactTitle, _privacyEmail),
    ],
  ),

  // 2. TERMS & CONDITIONS
  _PolicySection(
    id: PolicySectionId.terms,
    icon: Icons.description_outlined,
    title: l10n.termsConditions,
    summary: l10n.theRulesForUsingBagsakani,
    blocks: [
      _P(l10n.byCreatingAnAccountOrUsing),
      _H(l10n.eligibility),
      _B([
        l10n.youMustBeAtLeastYears(AppInfo.minimumAge),
        l10n.youMustGiveAccurateInformationAnd,
        l10n.sellingRequiresAnApprovedSellerApplication,
      ]),
      _H(l10n.yourAccount),
      _B([
        l10n.keepYourPasswordPrivateYouAre,
        l10n.onePersonOrBusinessShouldNot,
        l10n.tellUsRightAwayIfYou,
      ]),
      _H(l10n.buyersAndSellers),
      _P(l10n.bagsakaniIsAMarketplaceThatConnects),
      _H(l10n.listingsPricesAndAvailability),
      _B([
        l10n.productDescriptionsPhotosPricesUnitsAnd,
        l10n.pricesAreSetBySellersAn,
      ]),
      _H(l10n.ordersAndCancellation),
      _B([
        l10n.ordersMoveThroughPreOrderAwaiting,
        l10n.aBuyerCanCancelInThe,
      ]),
      _H(l10n.deliveryPickupAndMeetUp),
      _P(l10n.eachOrderUsesOneOfThree),
      _H(l10n.paymentSubscriptionsAndRefunds),
      _P(l10n.ordersArePaidByCashOn),
      _H(l10n.prohibitedActivities),
      _B([
        l10n.sellingIllegalUnsafeCounterfeitOrMisrepresented,
        l10n.fraudScamsFakeOrdersOrFake,
        l10n.harassmentThreatsHateSpeechOrSpam,
        l10n.misusingAnotherPersonSInformationOr,
        l10n.interferingWithTheAppItsServers,
      ]),
      _H(l10n.suspensionAndTermination),
      _P(l10n.bagsakaniMayRemoveContentRestrictFeatures),
      _H(l10n.intellectualProperty),
      _P(l10n.theBagsakaniNameLogoAndApp),
      _H(l10n.limitationOfLiability),
      _P(l10n.bagsakaniProvidesTheAppAsIs),
      _H(l10n.governingLaw),
      _P(l10n.thesePoliciesAndTheUseOf(AppInfo.governingLaw)),
      _H(l10n.changesToTheseTerms),
      _P(l10n.weMayUpdateTheseTermsThe),
    ],
  ),

  // 3. SELLER POLICY
  _PolicySection(
    id: PolicySectionId.seller,
    icon: Icons.storefront_outlined,
    title: l10n.sellerPolicy,
    summary: l10n.whatWeExpectFromEverySeller,
    blocks: [
      _P(l10n.sellersApplyThroughBecomeASeller),
      _H(l10n.sellersMust),
      _B([
        l10n.provideAccurateProductNamesDescriptionsCategories,
        l10n.useGenuinePhotosOfTheActual,
        l10n.keepStockAccurateAndMarkItems,
        l10n.fulfilConfirmedOrdersOrTellThe,
        l10n.giveAccurateShopPickupMeetUp,
        l10n.makeSureEveryProductIsLegal,
      ]),
      _H(l10n.sellersMustNot),
      _B([
        l10n.listProhibitedOrIllegalProducts,
        l10n.createFakeOrdersOrManipulateRatings,
        l10n.scamBuyersAskForPaymentOutside,
        l10n.misuseBuyerContactOrAddressDetails,
      ]),
      _H(l10n.fees),
      _B([
        l10n.bagsakaniDoesNotCurrentlyChargeSellers(AppInfo.sellerCommissionPercent),
        l10n.sellersAreResponsibleForAnyApplicable,
        l10n.bagsakaniSCurrentMonetizationComesFrom,
        l10n.ifACommissionIsIntroducedIn,
      ]),
      _H(l10n.enforcement),
      _P(l10n.violationsMayLeadToListingRemoval),
    ],
  ),

  // 4. BUYER POLICY
  _PolicySection(
    id: PolicySectionId.buyer,
    icon: Icons.shopping_bag_outlined,
    title: l10n.buyerPolicy,
    summary: l10n.orderingFairlyAndSafely,
    blocks: [
      _H(l10n.buyersMust),
      _B([
        l10n.giveAnAccurateNamePhoneNumber,
        l10n.placeOnlyGenuineOrdersTheyIntend,
        l10n.followTheSellerSDeliveryPickup,
        l10n.communicateRespectfullyWithSellers,
        l10n.inspectProductsOnReceiptEspeciallyFresh,
        l10n.reportSuspiciousListingsMessagesOrSellers,
      ]),
      _H(l10n.buyersMustNot),
      _B([
        l10n.placeFakeOrPrankOrders,
        l10n.repeatedlyOrderAndFailToShow,
      ]),
      _H(l10n.cancellationsAndRefunds),
      _B([
        l10n.openTheOrderInMyOrders,
        l10n.onceTheSellerHasMarkedThe,
        l10n.paymentIsCashOnDeliveryTo,
        l10n.ifASellerDoesNotResolve,
      ]),
    ],
  ),

  // 5. PRODUCT & MARKETPLACE POLICY
  _PolicySection(
    id: PolicySectionId.marketplace,
    icon: Icons.inventory_2_outlined,
    title: l10n.marketplaceProductPolicy,
    summary: l10n.whatMayAndMayNotBe,
    blocks: [
      _H(l10n.notAllowedOnBagsakani),
      _B([
        l10n.productsThatAreIllegalOrRestricted,
        l10n.unsafeProductsIncludingSpoiledContaminatedOr,
        l10n.fakeOrCounterfeitProducts,
        l10n.listingsWithMisleadingDescriptionsPhotosWeights,
        l10n.itemsUnrelatedToTheListingS,
      ]),
      _H(l10n.prohibitedItems),
      _P(l10n.bagsakaniProhibitsListingsInvolving),
      _B([
        l10n.illegalDrugsControlledSubstancesAndDrug,
        l10n.firearmsAmmunitionExplosivesAndOtherProhibited,
        l10n.stolenGoodsOrGoodsThatThe,
        l10n.counterfeitFakeOrUnauthorizedBrandedProducts,
        l10n.productsThatInfringeCopyrightsTrademarksPatents,
        l10n.humanOrgansHumanRemainsOrProducts,
        l10n.childSexualAbuseMaterialOrAny,
        l10n.pornographicOrSexuallyExplicitProductsOr,
        l10n.adultSexualServices,
        l10n.productsOrServicesThatFacilitateProstitution,
        l10n.hazardousToxicRadioactiveOrOtherwiseDangerously,
        l10n.illegalPesticidesChemicalsOrAgriculturalSubstances,
        l10n.productsProhibitedFromSaleUnderApplicable,
        l10n.wildlifeEndangeredSpeciesOrProductsMade,
        l10n.itemsObtainedThroughFraudTheftOr,
        l10n.gamblingRelatedGoodsOrIllegalGambling,
        l10n.personalInformationStolenAccountsPasswordsOr,
        l10n.malwareHackingToolsOrServicesIntended,
        l10n.fakeGovernmentDocumentsIdsLicensesCertificates,
        l10n.productsMakingFraudulentDeceptiveOrMedically,
        l10n.recalledOrDangerouslyDefectiveProductsWhen,
        l10n.anyOtherProductOrServiceThat,
      ]),
      _P(l10n.forAgriculturalProductsSellersMustComply),
      _H(l10n.sellerResponsibility),
      _P(l10n.sellersAreResponsibleForMakingSure),
      _H(l10n.removalOfListings),
      _P(l10n.bagsakaniMayRemoveOrHideListings),
    ],
  ),

  // 6. AI FRESHNESS SCANNER POLICY
  _PolicySection(
    id: PolicySectionId.aiScanner,
    icon: Icons.document_scanner_outlined,
    title: l10n.aiFreshnessScannerPolicy,
    summary: l10n.whatAnAiFreshnessResultDoes,
    blocks: [
      _Note(
        l10n.theAiFreshnessScannerIsAn,
        important: true,
      ),
      _H(l10n.howItWorks),
      _P(l10n.sellersCanScanAProductPhoto),
      _H(l10n.possibleResults),
      _B([
        l10n.freshLooksFreshInThePhoto,
        l10n.moderatelyFreshAcceptableWithSomeVisible,
        l10n.notFreshVisibleSignsOfPoor,
        l10n.needsReviewTheAiCouldNot,
        l10n.invalidImageNoProductCouldBe,
      ]),
      _P(l10n.onlyAFreshResultGivesA),
      _H(l10n.limitsOfTheAssessment),
      _B([
        l10n.itJudgesOnlyWhatIsVisible,
        l10n.resultsCanBeWrongBecauseOf,
        l10n.buyersAndSellersShouldAlwaysInspect,
        l10n.doNotRelyOnlyOnAn,
      ]),
      _P(l10n.bagsakaniIsNotResponsibleForDecisions),
    ],
  ),

  // 7. LOCATION POLICY
  _PolicySection(
    id: PolicySectionId.location,
    icon: Icons.location_on_outlined,
    title: l10n.locationPolicy,
    summary: l10n.whenAndWhyBagsakaniUsesLocation,
    blocks: [
      _H(l10n.weUseLocationTo),
      _B([
        l10n.showNearbySellersAndShopsOn,
        l10n.letSellersPinTheirShopAnd,
        l10n.letBuyersPinAnExactDelivery,
        l10n.showDistanceAndDirectionsToA,
        l10n.makeTheMarketplaceMoreRelevantTo,
      ]),
      _H(l10n.yourControl),
      _B([
        l10n.deviceLocationIsRequestedOnlyWhen,
        l10n.youCanDenyOrTurnOff,
        l10n.aSellerSShopLocationIs,
      ]),
    ],
  ),

  // 8. MESSAGING POLICY
  _PolicySection(
    id: PolicySectionId.messaging,
    icon: Icons.chat_bubble_outline,
    title: l10n.messagingPolicy,
    summary: l10n.acceptableUseOfBuyerSellerChat,
    blocks: [
      _H(l10n.useChatFor),
      _B([
        l10n.questionsAboutProductsStockAndPrices,
        l10n.arrangingOrdersDeliveryPickupAndMeet,
        l10n.sharingProductOrOrderPhotos,
      ]),
      _H(l10n.notAllowed),
      _B([
        l10n.harassmentThreatsInsultsOrHateSpeech,
        l10n.scamsPhishingLinksOrRequestsFor,
        l10n.spamOrUnrelatedAdvertising,
        l10n.illegalActivity,
        l10n.sharingSensitivePersonalInformationThatThe,
      ]),
      _P(l10n.ifYouReportAProblemTo),
    ],
  ),

  // 9. REVIEWS & RATINGS POLICY
  _PolicySection(
    id: PolicySectionId.reviews,
    icon: Icons.star_outline_rounded,
    title: l10n.reviewsRatingsPolicy,
    summary: l10n.keepingReviewsHonestAndHelpful,
    blocks: [
      _B([
        l10n.reviewsCanOnlyBeWrittenFor,
        l10n.reviewsMustDescribeYourGenuineExperience,
        l10n.noFakeReviewsPaidReviewsOr,
        l10n.noReviewManipulationSuchAsPressuring,
        l10n.noHarassmentAbusiveLanguageOrPersonal,
        l10n.noFalseOrMisleadingClaims,
        l10n.reviewPhotosMustBeYourOwn,
      ]),
      _P(l10n.bagsakaniMayRemoveReviewsThatBreak),
    ],
  ),

  // 10. SUBSCRIPTION POLICY
  _PolicySection(
    id: PolicySectionId.subscription,
    icon: Icons.workspace_premium_outlined,
    title: l10n.subscriptionPolicy,
    summary: l10n.sellerPlansLimitsApprovalAndExpiry,
    blocks: [
      _P(l10n.browsingOrderingAndChattingDoNot),
      _H(l10n.proTrial),
      _B([
        l10n.n14DaysGivenOncePerAccount,
        l10n.upTo50ProductsAnd3,
        l10n.n30AiFreshnessScansForThe,
      ]),
      _H(l10n.free2),
      _B([
        l10n.appliesAfterTheTrialOrWhen,
        l10n.upTo10ProductsAnd3,
        l10n.n5AiFreshnessScansPerCalendar,
      ]),
      _H(l10n.pro99For30Days),
      _B([
        l10n.upTo50ProductsAnd10,
        l10n.n30AiFreshnessScansPer30,
        l10n.n1ProductPromotionAnd1Featured,
        l10n.advancedAnalyticsPriorityListingPrioritySupport,
      ]),
      _H(l10n.premium399For90Days),
      _B([
        l10n.upTo100ProductsAnd20,
        l10n.n150AiFreshnessScansPer90,
        l10n.n3ProductPromotionsAnd3Featured,
        l10n.upTo10AdditionalStoreLocations,
        l10n.premiumSellerBadgePlusEverythingIn,
      ]),
      _H(l10n.includedOnEveryPlan),
      _P(l10n.basicSalesSummaryRemindersNewHarvest),
      _H(l10n.requestingApprovalAndActivation),
      _B([
        l10n.chooseProOrPremiumPayThrough,
        l10n.anAdministratorReviewsTheRequestAnd,
        l10n.benefitsStartOnlyWhenTheRequest,
        l10n.whileARequestIsPendingYour,
      ]),
      _H(l10n.expiryRenewalAndCancellation),
      _B([
        l10n.plansDoNotRenewAutomaticallyWhen,
        l10n.toContinueSubmitANewRequest,
        l10n.cancellingWithdrawsAnyPendingRequestAnd,
        l10n.onFreeYouCannotAddProducts,
        l10n.aiScansThatFailWithAn,
        l10n.aRequestSubmittedBeforeAPrice,
      ]),
      _H(l10n.buyerPlans),
      _B([
        l10n.buyerPlansTheirPricesTermsAnd,
        l10n.theFreeBuyerPlanNeedsNo,
        l10n.toSubscribeToAPaidBuyer,
        l10n.benefitsStartOnlyWhenAnAdministrator,
      ]),
      _H(l10n.refunds),
      _P(l10n.subscriptionPaymentsAreGenerallyNonRefundable),
      _B([
        l10n.aSubscriptionProvidesAccessForIts,
        l10n.refundsMayBeConsideredForDuplicate,
        l10n.refundRequestsMustBeSentTo(AppInfo.supportEmail),
        l10n.approvedRefundsAreHandledByBagsakani,
        l10n.accountDeletionOrCancellationDoesNot,
        l10n.promotionalAndTrialAccessHasNo,
      ]),
      _Contact.email(l10n.refundRequests, AppInfo.supportEmail),
    ],
  ),

  // 11. PAYMENT POLICY
  _PolicySection(
    id: PolicySectionId.payment,
    icon: Icons.payments_outlined,
    title: l10n.paymentPolicy,
    summary: l10n.howOrdersAndPlansArePaid,
    blocks: [
      _H(l10n.orders),
      _B([
        l10n.cashOnDeliveryIsCurrentlyThe,
        l10n.youPayTheSellerInCash,
        l10n.bagsakaniDoesNotCollectOrHold,
        l10n.inspectTheItemsAndCountYour,
      ]),
      _H(l10n.subscriptions),
      _B([
        l10n.sellerPlansProAndPremiumAnd,
        l10n.theGcashAccountNameNumberQr,
        l10n.sellerPlansChoosePro99For,
        l10n.buyerPlansChooseAPlanPay,
        l10n.anAdministratorChecksThePaymentThe,
      ]),
      _H(l10n.refunds),
      _P(l10n.orderRefundsAreArrangedBetweenBuyer),
      _H(l10n.paymentSecurity),
      _B([
        l10n.bagsakaniNeverAsksForYourCard,
        l10n.onlyPayThroughTheAgreedMethod,
        l10n.reportAnyoneAskingForPaymentOutside,
      ]),
    ],
  ),

  // 12. ACCOUNT & DATA RIGHTS
  _PolicySection(
    id: PolicySectionId.accountData,
    icon: Icons.manage_accounts_outlined,
    title: l10n.accountDataRights,
    summary: l10n.correctingYourDataAndDeletingYour,
    blocks: [
      _H(l10n.howToDeleteYourAccount),
      _B([
        l10n.inTheAppOpenProfileSettings,
        l10n.enterYourPasswordConfirmThatYou,
        l10n.ordersInProgressMustBeCompleted,
        l10n.deletionIsPermanentAndCannotBe,
        l10n.ifYouCannotUseTheApp(_privacyEmail),
      ]),
      _Contact.email(AppInfo.privacyContactTitle, _privacyEmail),
      _H(l10n.whatIsDeleted),
      _B(DeleteAccountScreen.deleted),
      _H(l10n.whatIsKept),
      _B(DeleteAccountScreen.kept),
      _P(l10n.theseRecordsAreKeptOnlyFor2),
      _H(l10n.correctingYourInformation),
      _B([
        l10n.editYourNamePhoneNumberAnd,
        l10n.manageYourAddressesDuringCheckout,
        l10n.sellersCanEditShopDetailsIn,
        l10n.forAnythingYouCannotChangeYourself(_privacyEmail),
      ]),
    ],
  ),

  // 13. CONTACT & SUPPORT
  _PolicySection(
    id: PolicySectionId.contact,
    icon: Icons.support_agent_outlined,
    title: l10n.contactSupport2,
    summary: l10n.howToReachBagsakani,
    blocks: [
      _H(l10n.support),
      _Contact.email(l10n.supportEmail, AppInfo.supportEmail),
      _Contact(l10n.supportHours, AppInfo.supportHours, icon: Icons.access_time),
      _Contact(l10n.responseTime, AppInfo.responseTime, icon: Icons.schedule_send_outlined),
      _H(l10n.privacyConcerns),
      _Contact.email(AppInfo.privacyContactTitle, _privacyEmail),
      _H(l10n.businessInformation),
      _Contact(l10n.appName, AppInfo.appName, icon: Icons.eco_outlined),
      _Contact(
        l10n.projectTeam,
        '${AppInfo.operatorName}: ${AppInfo.teamMembers.join(', ')}',
        icon: Icons.groups_outlined,
      ),
      _Contact(
        l10n.registeredBusinessName,
        _orPending(AppInfo.registeredBusinessName, 'REGISTERED BUSINESS NAME'),
        icon: Icons.badge_outlined,
      ),
      _Contact(
        l10n.dtiSecRegistration,
        _orPending(AppInfo.businessRegistration, 'DTI / SEC REGISTRATION NUMBER'),
        icon: Icons.verified_outlined,
      ),
      _Contact(
        l10n.npcRegistration,
        _orPending(AppInfo.npcRegistration, 'NPC REGISTRATION NUMBER'),
        icon: Icons.privacy_tip_outlined,
      ),
      _Contact(
        l10n.businessAddress,
        _orPending(AppInfo.businessAddress, 'BUSINESS ADDRESS'),
        icon: Icons.location_on_outlined,
      ),
      _P(l10n.youCanAlsoFindAnswersIn),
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
        out.writeln(l10n.note(clean(block.text)));
      } else if (block is _Contact) {
        out.writeln('- ${clean(block.label)}: ${clean(block.value)}');
      }
    }
    docs[section.id] = out.toString();
  }
  return docs;
}
