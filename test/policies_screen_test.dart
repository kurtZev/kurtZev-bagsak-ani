import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bagsak_ani/config/app_info.dart';
import 'package:bagsak_ani/screens/profile/policies_screen.dart';
import 'package:bagsak_ani/screens/support/help_center_screen.dart';
import 'package:bagsak_ani/widgets/contact_row.dart';
import 'package:bagsak_ani/screens/profile/settings_screen.dart';
import 'package:bagsak_ani/theme/app_colors.dart';
import 'package:bagsak_ani/theme/theme_controller.dart';

import 'responsive_overflow_test.dart' show hostApp, pumpAtWidth;

const _allSections = [
  PolicySectionId.privacy,
  PolicySectionId.terms,
  PolicySectionId.seller,
  PolicySectionId.buyer,
  PolicySectionId.marketplace,
  PolicySectionId.aiScanner,
  PolicySectionId.location,
  PolicySectionId.messaging,
  PolicySectionId.reviews,
  PolicySectionId.subscription,
  PolicySectionId.payment,
  PolicySectionId.accountData,
  PolicySectionId.contact,
];

const _titles = [
  'Privacy Policy',
  'Terms & Conditions',
  'Seller Policy',
  'Buyer Policy',
  'Marketplace & Product Policy',
  'AI Freshness Scanner Policy',
  'Location Policy',
  'Messaging Policy',
  'Reviews & Ratings Policy',
  'Subscription Policy',
  'Payment Policy',
  'Account & Data Rights',
  'Contact & Support',
];

Finder _section(String id) => find.byKey(ValueKey('policy-section-$id'));

Future<void> _tapHeader(WidgetTester tester, String id) async {
  await tester.scrollUntilVisible(_section(id), 200);
  final header = find.descendant(of: _section(id), matching: find.byType(InkWell));
  await tester.ensureVisible(header.first);
  await tester.pumpAndSettle();
  await tester.tap(header.first);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await themeController.setDark(false);
  });

  tearDown(() => themeController.setDark(false));

  testWidgets('shows the header, every section and the notice', (tester) async {
    await pumpAtWidth(tester, hostApp(const PoliciesScreen()), width: 360, height: 640);

    expect(find.text('Please review our policies and terms before using BagsakAni.'),
        findsOneWidget);
    expect(find.textContaining('Last updated:'), findsOneWidget);

    for (var i = 0; i < _allSections.length; i++) {
      await tester.scrollUntilVisible(_section(_allSections[i]), 200);
      expect(
        find.descendant(of: _section(_allSections[i]), matching: find.text(_titles[i])),
        findsOneWidget,
      );
    }

    await tester.scrollUntilVisible(find.byKey(const ValueKey('policies-disclaimer')), 300);
    expect(find.textContaining('provided for informational purposes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every section expands and collapses without overflow on a small phone',
      (tester) async {
    await pumpAtWidth(tester, hostApp(const PoliciesScreen()), width: 320, height: 568);

    for (final id in _allSections) {
      await _tapHeader(tester, id);
      expect(
        tester.widget<Semantics>(find
                .descendant(of: _section(id), matching: find.byType(Semantics))
                .first)
            .properties
            .expanded,
        isTrue,
        reason: '$id should be open',
      );
      expect(tester.takeException(), isNull, reason: '$id overflowed');

      await _tapHeader(tester, id);
      expect(
        tester.widget<Semantics>(find
                .descendant(of: _section(id), matching: find.byType(Semantics))
                .first)
            .properties
            .expanded,
        isFalse,
        reason: '$id should be closed',
      );
    }
  });

  testWidgets('opens on the requested section', (tester) async {
    await pumpAtWidth(
      tester,
      hostApp(const PoliciesScreen(initialSectionId: PolicySectionId.aiScanner)),
      width: 360,
    );

    await tester.scrollUntilVisible(find.textContaining('NOT a guarantee'), 300);
    expect(find.textContaining('NOT a guarantee'), findsOneWidget);
    // Collapsed sections do not render their body.
    expect(find.text('Information we collect'), findsNothing);
  });

  testWidgets('Contact & Support shows the AppInfo values and flags missing ones',
      (tester) async {
    await pumpAtWidth(
      tester,
      hostApp(const PoliciesScreen(initialSectionId: PolicySectionId.contact)),
      width: 320,
      height: 568,
    );

    await tester.scrollUntilVisible(find.text(AppInfo.pending('BUSINESS ADDRESS')), 300);
    expect(find.text(AppInfo.supportEmail), findsNWidgets(2)); // support + privacy
    expect(find.text(AppInfo.privacyContactTitle), findsOneWidget);
    expect(find.text(AppInfo.supportHours), findsOneWidget);
    expect(find.text(AppInfo.responseTime), findsOneWidget);
    expect(find.textContaining(AppInfo.operatorName), findsOneWidget);
    // Not supplied yet: shown as a marker, never invented.
    expect(find.text(AppInfo.pending('DTI / SEC REGISTRATION NUMBER')), findsOneWidget);
    expect(find.text(AppInfo.pending('NPC REGISTRATION NUMBER')), findsOneWidget);
    // The old catch-all placeholders are gone.
    expect(find.textContaining('[INSERT OFFICIAL'), findsNothing);
    expect(find.textContaining('[INSERT PRIVACY CONTACT]'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('policy details show the supplied values, not markers', (tester) async {
    await pumpAtWidth(tester, hostApp(const PoliciesScreen()), width: 360);
    expect(find.text('Effective date: ${AppInfo.policiesEffectiveDate}'), findsOneWidget);
    expect(find.text('Last updated: ${AppInfo.policiesLastUpdated}'), findsOneWidget);

    // A tall window builds a whole open section at once.
    Future<void> open(String id) =>
        pumpAtWidth(tester, hostApp(PoliciesScreen(key: ValueKey(id), initialSectionId: id)), width: 360, height: 20000);

    const expected = {
      PolicySectionId.privacy: ['within 30 days', 'not automatically deleted after 30 days'],
      PolicySectionId.terms: ['at least 18 years old', 'Republic of the Philippines'],
      PolicySectionId.seller: ['percentage commission'],
      PolicySectionId.marketplace: ['Illegal drugs, controlled substances', 'agricultural goods'],
      PolicySectionId.subscription: ['generally non-refundable', 'no cash value'],
      PolicySectionId.payment: ['Premium (₱399 for 90 days)', 'amount paid'],
      PolicySectionId.accountData: [
        'Account & data → Delete account',
        'cannot be undone',
        'shown as "Deleted user"',
        'GCash payment records',
      ],
    };
    for (final entry in expected.entries) {
      await open(entry.key);
      for (final text in entry.value) {
        expect(find.textContaining(text), findsWidgets, reason: '${entry.key}: $text');
      }
    }

    // Only the business-identity items the owner has not supplied stay flagged.
    for (final id in _allSections.where((id) => id != PolicySectionId.contact)) {
      await open(id);
      expect(find.textContaining('[INSERT'), findsNothing, reason: id);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('email rows copy the address', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await pumpAtWidth(
      tester,
      hostApp(const PoliciesScreen(initialSectionId: PolicySectionId.contact)),
      width: 360,
    );

    final copy = find.byTooltip('Copy Support email');
    await tester.scrollUntilVisible(find.text('Support hours'), 200);
    await tester.ensureVisible(copy);
    await tester.pumpAndSettle();
    await tester.tap(copy);
    await tester.pump();
    expect(copied, AppInfo.supportEmail);
  });

  test('email rows open the mail app with the support subject', () {
    final row = ContactRow.email(label: 'Support email', email: AppInfo.supportEmail);
    expect(row.uri.toString(),
        'mailto:${AppInfo.supportEmail}?subject=BagsakAni%20Support%20Request');
    expect(ContactRow.phone(label: 'Phone', phone: '+639000000000').uri!.scheme, 'tel');
  });

  testWidgets('account deletion names the privacy contact', (tester) async {
    await pumpAtWidth(
      tester,
      hostApp(const PoliciesScreen(initialSectionId: PolicySectionId.accountData)),
      width: 360,
    );

    await tester.scrollUntilVisible(find.textContaining('registered email address to'), 300);
    expect(find.textContaining('to ${AppInfo.privacyEmail}. We may ask'), findsOneWidget);
  });

  testWidgets('Help Center contact dialog uses the same AppInfo values', (tester) async {
    await pumpAtWidth(tester, hostApp(const HelpCenterScreen()), width: 320, height: 568);

    expect(find.textContaining(AppInfo.supportHours), findsOneWidget);
    await tester.ensureVisible(find.text('Contact support'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Contact support'));
    await tester.pumpAndSettle();

    expect(find.text(AppInfo.supportEmail), findsOneWidget);
    expect(find.text(AppInfo.responseTime), findsOneWidget);
    expect(find.byTooltip('Copy Support email'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Settings opens Policies & Legal and Back returns', (tester) async {
    await pumpAtWidth(tester, hostApp(const SettingsScreen()), width: 360, height: 800);

    await tester.ensureVisible(find.text('Policies & Legal'));
    await tester.tap(find.text('Policies & Legal'));
    await tester.pumpAndSettle();
    expect(find.byType(PoliciesScreen), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(PoliciesScreen), findsNothing);
    expect(find.text('Settings'), findsOneWidget);

    await tester.ensureVisible(find.text('Terms and Conditions'));
    await tester.tap(find.text('Terms and Conditions'));
    await tester.pumpAndSettle();
    expect(find.text('Eligibility'), findsOneWidget);
  });

  testWidgets('large text in dark mode: every section and the help dialog fit a small phone',
      (tester) async {
    await themeController.setDark(true);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await pumpAtWidth(tester, hostApp(const PoliciesScreen()), width: 320, height: 568);
    for (final id in _allSections) {
      await _tapHeader(tester, id);
      expect(tester.takeException(), isNull, reason: '$id overflowed at 2x text');
      await _tapHeader(tester, id);
    }

    await pumpAtWidth(tester, hostApp(const HelpCenterScreen()), width: 320, height: 568);
    await tester.ensureVisible(find.text('Contact support'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Contact support'));
    await tester.pumpAndSettle();
    expect(find.text(AppInfo.supportEmail), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('follows the dark palette', (tester) async {
    await themeController.setDark(true);
    await pumpAtWidth(
      tester,
      hostApp(const PoliciesScreen(initialSectionId: PolicySectionId.privacy)),
      width: 360,
    );

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, AppPalette.dark.primaryBackground);

    final title = tester.widget<Text>(find
        .descendant(of: _section(PolicySectionId.privacy), matching: find.text('Privacy Policy')));
    expect(title.style?.color, AppPalette.dark.primaryText);
    expect(tester.takeException(), isNull);
  });
}
