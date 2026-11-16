import 'package:material_ui/material_ui.dart';
import '../l10n/app_localizations.dart';
import '../localization/locale_controller.dart';
import '../theme/app_theme.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverAppBar(
          pinned: true,
          title: const Text('Profile'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton(
                tooltip: AppLocalizations.of(context).settingsTooltip,
                icon: const Icon(Icons.settings_outlined),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const SettingsScreen(),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Container(
                padding: const EdgeInsets.all(20),
                decoration: panelDecoration(
                  color: AppColors.surfaceElevated,
                  radius: 24,
                ),
                child: Column(
                  children: [
                    Container(
                      width: 78,
                      height: 78,
                      decoration: const BoxDecoration(
                        color: AppColors.accentTint,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.person_rounded,
                          color: AppColors.accent, size: 39),
                    ),
                    const SizedBox(height: 14),
                    const Text('Daniel',
                        style: TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    const Text(
                      'Level 6 · Digital Logic',
                      style: TextStyle(
                          color: AppColors.textSecondary, fontSize: 13),
                    ),
                    const SizedBox(height: 18),
                    const Row(
                      children: [
                        Expanded(
                          child: _StatChip(
                              label: 'XP',
                              value: '4,290',
                              color: AppColors.accent),
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: _StatChip(
                              label: 'Streak',
                              value: '12d',
                              color: AppColors.amber),
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: _StatChip(
                              label: 'Circuits',
                              value: '18',
                              color: AppColors.blue),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              Text('BADGES', style: Theme.of(context).textTheme.labelSmall),
              const SizedBox(height: 12),
              const Row(
                children: [
                  Expanded(
                    child: _Badge(
                        icon: Icons.bolt_rounded,
                        label: 'First Spark',
                        earned: true),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: _Badge(
                        icon: Icons.whatshot_rounded,
                        label: '7-Day Streak',
                        earned: true),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: _Badge(
                        icon: Icons.memory_rounded,
                        label: 'Logic Master',
                        earned: false),
                  ),
                ],
              ),
            ]),
          ),
        ),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(value,
              style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: color)),
          const SizedBox(height: 3),
          Text(label,
              style: const TextStyle(
                  fontSize: 10, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool earned;

  const _Badge({
    required this.icon,
    required this.label,
    required this.earned,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(color: earned ? AppColors.surfaceElevated : AppColors.surface, borderRadius: BorderRadius.circular(18), border: Border(bottom: BorderSide(color: earned ? AppColors.accent : AppColors.border, width: 3))),
      child: Column(
        children: [
          Icon(icon,
              size: 26,
              color: earned ? AppColors.accent : AppColors.textMuted),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: earned ? AppColors.textPrimary : AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}


class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context).settings),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          _SettingsGroupTitle(AppLocalizations.of(context).preferences),
          SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.notifications_none_rounded,
            label: AppLocalizations.of(context).notifications,
          ),
          _SettingsTile(
            icon: Icons.bar_chart_rounded,
            label: AppLocalizations.of(context).progressStats,
          ),
          _SettingsTile(
            icon: Icons.download_outlined,
            label: AppLocalizations.of(context).offlineLessons,
          ),
          const _LanguageTile(),
          const SizedBox(height: 22),
          _SettingsGroupTitle(AppLocalizations.of(context).app),
          SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.info_outline_rounded,
            label: AppLocalizations.of(context).aboutVolt,
          ),
        ],
      ),
    );
  }
}


class _LanguageTile extends StatelessWidget {
  const _LanguageTile();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isFrench = Localizations.localeOf(context).languageCode == 'fr';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: const Border(
          bottom: BorderSide(color: AppColors.border, width: 2),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              backgroundColor: AppColors.surfaceElevated,
              builder: (sheetContext) {
                return SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                        child: Text(
                          l10n.language,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      ListTile(
                        leading: Icon(
                          isFrench
                              ? Icons.radio_button_off
                              : Icons.radio_button_checked,
                          color: isFrench
                              ? AppColors.textMuted
                              : AppColors.accent,
                        ),
                        title: Text(l10n.english),
                        onTap: () {
                          localeController.setLocale(const Locale('en'));
                          Navigator.pop(sheetContext);
                        },
                      ),
                      ListTile(
                        leading: Icon(
                          isFrench
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                          color: isFrench
                              ? AppColors.accent
                              : AppColors.textMuted,
                        ),
                        title: Text(l10n.french),
                        onTap: () {
                          localeController.setLocale(const Locale('fr'));
                          Navigator.pop(sheetContext);
                        },
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                );
              },
            );
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                const Icon(
                  Icons.language_rounded,
                  size: 20,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    l10n.language,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  isFrench ? l10n.french : l10n.english,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 5),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsGroupTitle extends StatelessWidget {
  final String title;
  const _SettingsGroupTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: Theme.of(context).textTheme.labelSmall,
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String label;

  const _SettingsTile({
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: panelDecoration(radius: 16),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {},
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(icon, size: 20, color: AppColors.textSecondary),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(label,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                const Icon(Icons.chevron_right_rounded,
                    size: 20, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
