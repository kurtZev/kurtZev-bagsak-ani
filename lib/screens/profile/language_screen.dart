import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';

import 'package:bagsak_ani/theme/app_tokens.dart';
import 'package:bagsak_ani/localization/l10n.dart';

/// Settings → Language: English, Filipino or Hiligaynon.
///
/// The choice applies at once across the whole app (buyer and seller mode
/// alike), is saved on the phone, and never signs anyone out or touches the
/// cart. Language names are always written in their own language so anyone
/// can find theirs.
class LanguageScreen extends StatefulWidget {
  const LanguageScreen({super.key});

  @override
  State<LanguageScreen> createState() => _LanguageScreenState();
}

class _LanguageScreenState extends State<LanguageScreen> {
  String? _switchingTo;

  Future<void> _choose(AppLanguage language) async {
    if (_switchingTo != null || language.code == localeController.language.code) return;
    setState(() => _switchingTo = language.code);
    try {
      await localeController.setLanguage(language);
    } finally {
      if (mounted) setState(() => _switchingTo = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: localeController,
      builder: (context, _) {
        final current = localeController.language.code;
        return Scaffold(
          backgroundColor: AppColors.primaryBackground,
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  children: [
                    Container(
                      color: AppColors.surface,
                      padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.lg, AppSpace.sm),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.maybePop(context),
                            icon: Icon(Icons.arrow_back_rounded, color: AppColors.primaryGreen, size: 26),
                            tooltip: l10n.back,
                          ),
                          const SizedBox(width: AppSpace.xxs),
                          Expanded(
                            child: Text(
                              l10n.language,
                              style: context.text.titleLarge!.copyWith(color: AppColors.primaryGreen),
                            ),
                          ),
                          if (_switchingTo != null)
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primaryGreen),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: AppSpace.xs, bottom: AppSpace.md),
                            child: Text(
                              l10n.chooseTheLanguageForBagsakaniProduct,
                              style: TextStyle(color: AppColors.secondaryText, fontSize: AppTextSize.body),
                            ),
                          ),
                          for (final language in LocaleController.languages)
                            _option(language, selected: language.code == current),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _option(AppLanguage language, {required bool selected}) {
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      label: language.nativeName,
      child: Material(
        color: AppColors.surface,
        child: InkWell(
          key: ValueKey('language-${language.code}'),
          onTap: () => _choose(language),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.border))),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  Icon(Icons.translate_rounded, color: AppColors.primaryGreen, size: 24),
                  const SizedBox(width: AppSpace.lg),
                  Expanded(
                    child: Text(
                      language.nativeName,
                      style: TextStyle(
                        color: AppColors.primaryText,
                        fontSize: AppTextSize.bodyLarge,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                  Icon(
                    selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                    color: selected ? AppColors.primaryGreen : AppColors.secondaryText,
                    size: 22,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
