import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../generated/app_localizations.dart';
import 'locale_provider.dart';

export '../generated/app_localizations.dart';
export 'locale_provider.dart' show localeController, LocaleController, AppLanguage;

/// The UI text for the language the person picked in Settings → Language.
///
/// Screens, dialogs, services and models all read their words through this
/// (`l10n.save`, `l10n.itemsInCart(3)`), so text produced outside a widget —
/// an order status, a validation error, a notification — follows the same
/// choice. A language change rebuilds every screen (see `MyApp`).
AppLocalizations get l10n => localeController.strings;

/// The delegates and locales [MaterialApp] needs for the app's three
/// languages.
class AppLocalization {
  AppLocalization._();

  static const List<Locale> supportedLocales = AppLocalizations.supportedLocales;

  /// Flutter's own widgets (date pickers, text-field menus, back-button
  /// tooltips) ship Filipino text but not Hiligaynon, so Hiligaynon borrows
  /// the Filipino set for those rather than failing to load.
  static const List<LocalizationsDelegate<dynamic>> delegates = [
    AppLocalizations.delegate,
    _BorrowedDelegate<MaterialLocalizations>(GlobalMaterialLocalizations.delegate),
    _BorrowedDelegate<WidgetsLocalizations>(GlobalWidgetsLocalizations.delegate),
    _BorrowedDelegate<CupertinoLocalizations>(GlobalCupertinoLocalizations.delegate),
  ];

  static const Map<String, String> _borrowFrom = {'hil': 'fil'};

  static Locale _resolve(Locale locale) {
    final borrowed = _borrowFrom[locale.languageCode];
    return borrowed == null ? locale : Locale(borrowed);
  }
}

class _BorrowedDelegate<T> extends LocalizationsDelegate<T> {
  const _BorrowedDelegate(this.inner);

  final LocalizationsDelegate<T> inner;

  @override
  bool isSupported(Locale locale) => inner.isSupported(AppLocalization._resolve(locale));

  @override
  Future<T> load(Locale locale) => inner.load(AppLocalization._resolve(locale));

  @override
  bool shouldReload(covariant LocalizationsDelegate<T> old) => false;

  @override
  Type get type => T;
}
