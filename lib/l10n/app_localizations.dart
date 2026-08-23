import 'package:flutter/widgets.dart';

class AppLocalizations {
  final Locale locale;
  const AppLocalizations(this.locale);

  static const delegate = _AppLocalizationsDelegate();

  static const supportedLocales = [
    Locale('en'),
    Locale('fr'),
    Locale('es'),
    Locale('pt'),
    Locale('de'),
    Locale('zh'),
    Locale('ja'),
    Locale('ko'),
    Locale('ar'),
  ];

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations)!;

  bool get isFr => locale.languageCode == 'fr';

  String _pick(String en, String fr) => isFr ? fr : en;

  String get learningPath => _pick('Learning path', 'Parcours d’apprentissage');
  String get circuitLab => _pick('Circuit lab', 'Laboratoire de circuits');
  String get newCircuit => _pick('New circuit', 'Nouveau circuit');
  String get importCircuit => _pick('Import circuit', 'Importer un circuit');
  String get savedCircuits => _pick('SAVED CIRCUITS', 'CIRCUITS ENREGISTRÉS');
  String get leaderboard => _pick('Leaderboard', 'Classement');
  String get profile => _pick('Profile', 'Profil');
  String get settings => _pick('Settings', 'Paramètres');
  String get preferences => _pick('PREFERENCES', 'PRÉFÉRENCES');
  String get app => _pick('APP', 'APPLICATION');
  String get notifications => _pick('Notifications', 'Notifications');
  String get progressStats => _pick('Progress stats', 'Statistiques de progression');
  String get offlineLessons => _pick('Offline lessons', 'Leçons hors ligne');
  String get language => _pick('Language', 'Langue');
  String get aboutVolt => _pick('About Volt', 'À propos de Volt');
  String get badges => _pick('BADGES', 'BADGES');
  String get firstSpark => _pick('First Spark', 'Première étincelle');
  String get sevenDayStreak => _pick('7-Day Streak', 'Série de 7 jours');
  String get logicMaster => _pick('Logic Master', 'Maître de la logique');
  String get you => _pick('You', 'Vous');
  String get english => 'English';
  String get french => 'Français';

  String lessonsComplete(int completed, int total) =>
      _pick('$completed of $total lessons complete',
            '$completed leçons sur $total terminées');

  String levelDigitalLogic(int level) =>
      _pick('Level $level · Digital Logic',
            'Niveau $level · Logique numérique');

  String get circuitSimulator =>
      _pick('Circuit simulator', 'Simulateur de circuits');

  String get circuitSimulatorDescription => _pick(
    'Build, test and understand circuits with an interactive workspace. Start with DC analysis, then explore digital logic and transient behaviour.',
    'Construisez, testez et comprenez les circuits dans un espace de travail interactif. Commencez par l’analyse CC, puis explorez la logique numérique et les régimes transitoires.',
  );

  String get settingsTooltip => settings;
  String get learn => _pick('Learn', 'Apprendre');
  String get lab => _pick('Lab', 'Labo');
  String get ranks => _pick('Ranks', 'Classement');
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) =>
      AppLocalizations.supportedLocales
          .any((supported) => supported.languageCode == locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      AppLocalizations(locale);

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) =>
      false;
}
