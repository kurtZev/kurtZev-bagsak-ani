import 'package:bagsak_ani/localization/l10n.dart';
/// Business, contact and legal details shown in the app — the one place to
/// change them. Policies & Legal and the Help Center both read from here.
///
/// A `null` value means the owner has not supplied it yet. Screens then show
/// the matching [AppInfo.pending] marker (e.g. `[INSERT MINIMUM AGE]`) so the
/// gap stays visible and searchable — never a made-up value.
class AppInfo {
  const AppInfo._();

  // BUSINESS IDENTITY

  /// The app / project name. No registered business name has been finalized.
  static const String appName = 'BagsakAni';

  /// Not finalized yet.
  static const String? registeredBusinessName = null;

  /// The project team operating BagsakAni. This is not a claim of a
  /// registered business entity.
  static const String operatorName = 'BagsakAni Team';
  static const List<String> teamMembers = [
    'Kurt Adriann Bendol',
    'Precious Porlas',
    'Krystyll Mae Bayson',
    'Juliana Bayson',
    'John Chriastian Ballador',
    'Christian John Alpas II',
  ];

  /// DTI / SEC registration number. Not yet available.
  static const String? businessRegistration = null;

  /// Not finalized yet.
  static const String? businessAddress = null;

  // CONTACT

  /// A mailbox BagsakAni controls. bagsakani.com is NOT registered (checked
  /// 2026-12-10): anyone could buy it and read refund requests sent there.
  static const String supportEmail = 'sptech.corp@gmail.com';

  /// Subject prefilled when the user taps an email address.
  static const String supportEmailSubject = 'BagsakAni Support Request';

  /// Not shown anywhere until an official number exists.
  static const String? supportPhone = null;

  /// Not shown anywhere until an official page is confirmed.
  static const String? facebookUrl = null;

  static String get supportHours => l10n.everyDay800AmTo;
  static String get responseTime => l10n.within12BusinessDays;

  // PRIVACY (Data Privacy Act of 2012)

  /// Privacy and data requests use the support address until a dedicated
  /// privacy address exists.
  static const String privacyEmail = supportEmail;

  /// No Data Protection Officer has been designated, so only the title is
  /// shown — never a person's name.
  static String get privacyContactTitle => l10n.dataProtectionOfficerPrivacyContact;
  static const String? dpoName = null;

  /// National Privacy Commission registration. Not yet available.
  static const String? npcRegistration = null;

  // POLICY DETAILS

  /// Update both whenever the policy text changes.
  static String get policiesEffectiveDate => l10n.october62026;
  static String get policiesLastUpdated => l10n.october72026;

  /// Accounts are for adults only; sign-up checks the birth date.
  static const int minimumAge = 18;

  static String get dataRetention =>
      l10n.weRetainAccountAndPersonalInformation;

  static String get transactionRecordRetention =>
      l10n.orderSubscriptionAndPaymentRecordsAre;

  /// BagsakAni charges no percentage commission on product sales.
  static const int sellerCommissionPercent = 0;

  static String get governingLaw => l10n.republicOfThePhilippines;

  /// The marker shown in place of a value that has not been supplied yet.
  static String pending(String what) => '[INSERT $what]';
}
