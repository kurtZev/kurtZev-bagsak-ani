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

  /// Not yet confirmed to receive mail.
  static const String supportEmail = 'support@bagsakani.com';

  /// Subject prefilled when the user taps an email address.
  static const String supportEmailSubject = 'BagsakAni Support Request';

  /// Not shown anywhere until an official number exists.
  static const String? supportPhone = null;

  /// Not shown anywhere until an official page is confirmed.
  static const String? facebookUrl = null;

  static const String supportHours = 'Every day, 8:00 AM to 6:00 PM';
  static const String responseTime = 'Within 1–2 business days';

  // PRIVACY (Data Privacy Act of 2012)

  /// Privacy and data requests use the support address until a dedicated
  /// privacy address exists.
  static const String privacyEmail = supportEmail;

  /// No Data Protection Officer has been designated, so only the title is
  /// shown — never a person's name.
  static const String privacyContactTitle = 'Data Protection Officer / Privacy Contact';
  static const String? dpoName = null;

  /// National Privacy Commission registration. Not yet available.
  static const String? npcRegistration = null;

  // POLICY DETAILS

  /// Update both whenever the policy text changes.
  static const String policiesEffectiveDate = 'October 6, 2026';
  static const String policiesLastUpdated = 'October 6, 2026';

  /// Accounts are for adults only; sign-up checks the birth date.
  static const int minimumAge = 18;

  static const String dataRetention =
      'We retain account and personal information for as long as necessary '
      'to provide the service and maintain your account. After account '
      'deletion, personal information will generally be deleted or anonymized '
      'within 30 days, unless retention is required for legal, financial, '
      'security, fraud-prevention, dispute-resolution, or legitimate '
      'business-record purposes.';

  static const String transactionRecordRetention =
      'Order, subscription and payment records are kept separately and are '
      'not automatically deleted after 30 days. They may be retained for '
      'accounting, dispute, fraud-prevention or legal purposes.';

  /// BagsakAni charges no percentage commission on product sales.
  static const int sellerCommissionPercent = 0;

  static const String governingLaw = 'Republic of the Philippines';

  /// The marker shown in place of a value that has not been supplied yet.
  static String pending(String what) => '[INSERT $what]';
}
