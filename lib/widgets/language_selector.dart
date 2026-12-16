import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../localization/locale_controller.dart';
import '../theme/app_theme.dart';

/// Settings row that shows the current language (in its own language) and opens
/// a picker. Choosing a language applies instantly and is persisted.
class LanguageSettingsTile extends StatelessWidget {
  const LanguageSettingsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: localeController,
      builder: (context, _) {
        final current = kVoltLanguages.firstWhere(
          (l) => l.code == localeController.languageCode,
          orElse: () => kVoltLanguages.first,
        );
        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: panelDecoration(radius: 16),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => showLanguagePicker(context),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    const Icon(Icons.language_rounded,
                        size: 20, color: AppColors.textSecondary),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(l10n.settingsLanguage,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                    Text(current.nativeName,
                        style: const TextStyle(
                            fontSize: 13, color: AppColors.textMuted)),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right_rounded,
                        size: 20, color: AppColors.textMuted),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

Future<void> showLanguagePicker(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final l10n = AppLocalizations.of(sheetContext);
      return SafeArea(
        child: ListenableBuilder(
          listenable: localeController,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(l10n.settingsLanguageChoose,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
              for (final lang in kVoltLanguages)
                ListTile(
                  // Native names, never translated.
                  title: Text(lang.nativeName),
                  trailing: lang.code == localeController.languageCode
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () async {
                    await localeController.setLocale(lang.locale);
                    if (sheetContext.mounted) Navigator.pop(sheetContext);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );
}
