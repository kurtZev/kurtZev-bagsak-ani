import 'package:flutter/material.dart';

import '../generated/app_localizations.dart';
import 'locale_storage.dart';

/// One language the app can be shown in.
class AppLanguage {
  final String code;

  /// The language's own name for itself, shown in the picker so a person
  /// can always find their language whatever the app is set to.
  final String nativeName;

  /// The English name, shown under the native name.
  final String englishName;

  const AppLanguage(this.code, this.nativeName, this.englishName);

  Locale get locale => Locale(code);
}

/// Holds the chosen app language (English by default), remembers it between
/// launches and hands out the matching [AppLocalizations].
///
/// Like the theme, this is app-wide state that does not belong to an
/// account: switching language never signs anyone out, never clears the
/// cart and is shared by buyer and seller mode.
class LocaleController extends ChangeNotifier {
  LocaleController({LocaleStorage storage = const LocaleStorage()}) : _storage = storage;

  final LocaleStorage _storage;

  static const AppLanguage english = AppLanguage('en', 'English', 'English');
  static const AppLanguage filipino = AppLanguage('fil', 'Filipino (Tagalog)', 'Filipino (Tagalog)');
  static const AppLanguage hiligaynon = AppLanguage('hil', 'Hiligaynon (Ilonggo)', 'Hiligaynon (Ilonggo)');

  static const List<AppLanguage> languages = [english, filipino, hiligaynon];

  AppLanguage _language = english;
  AppLocalizations _strings = lookupAppLocalizations(const Locale('en'));

  AppLanguage get language => _language;
  Locale get locale => _language.locale;

  /// The UI text for the current language.
  AppLocalizations get strings => _strings;

  /// Reads the saved choice. Call once before `runApp` so the first frame is
  /// already in the right language.
  Future<void> load() async {
    final saved = await _storage.read();
    _apply(_byCode(saved) ?? english);
  }

  Future<void> setLanguage(AppLanguage language) async {
    if (language.code == _language.code) return;
    _apply(language);
    notifyListeners();
    await _storage.write(language.code);
  }

  static AppLanguage? _byCode(String? code) {
    for (final l in languages) {
      if (l.code == code) return l;
    }
    return null;
  }

  void _apply(AppLanguage language) {
    _language = language;
    _strings = lookupAppLocalizations(language.locale);
  }
}

final LocaleController localeController = LocaleController();
