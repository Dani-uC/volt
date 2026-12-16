// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class AppLocalizationsDe extends AppLocalizations {
  AppLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get appName => 'Volt';

  @override
  String get navLearn => 'Lernen';

  @override
  String get navLab => 'Labor';

  @override
  String get navCommunity => 'Community';

  @override
  String get navProfile => 'Profil';

  @override
  String get commonCancel => 'Abbrechen';

  @override
  String get settingsTitle => 'Einstellungen';

  @override
  String get settingsPreferences => 'PRÄFERENZEN';

  @override
  String get settingsNotifications => 'Benachrichtigungen';

  @override
  String get settingsLanguage => 'Sprache';

  @override
  String get settingsLanguageChoose => 'Sprache wählen';

  @override
  String get settingsSoundTitle => 'Soundeffekte';

  @override
  String get settingsSoundSubtitle =>
      'Lektionen, Antworten und Abzeichen. VoltSim hat einen eigenen Schalter.';

  @override
  String get settingsCommunity => 'COMMUNITY';

  @override
  String get settingsInstructor => 'Als verifizierter Instruktor bewerben';

  @override
  String get settingsPrivacyAccount => 'DATENSCHUTZ & KONTO';

  @override
  String get settingsPrivacyPolicy => 'Datenschutzerklärung';

  @override
  String get settingsDeleteAccount => 'Konto löschen';

  @override
  String get settingsLogOut => 'Abmelden';

  @override
  String get authSignInSubtitle =>
      'Melde dich an, um deine Elektronik-Lernreise fortzusetzen.';

  @override
  String get authEmail => 'E-Mail';

  @override
  String get authPassword => 'Passwort';

  @override
  String get authForgotPassword => 'Passwort vergessen?';

  @override
  String get authLogIn => 'Anmelden';

  @override
  String get authContinueWithGoogle => 'Weiter mit Google';

  @override
  String get authSignUp => 'Registrieren';

  @override
  String get authFullName => 'Vollständiger Name';

  @override
  String get authConfirmPassword => 'Passwort bestätigen';

  @override
  String get authCreateAccount => 'Konto erstellen';

  @override
  String get authSignUpWithGoogle => 'Mit Google registrieren';

  @override
  String get authAlreadyHaveAccount => 'Du hast bereits ein Konto?';

  @override
  String get authResetPassword => 'Passwort zurücksetzen';

  @override
  String get authSendLink => 'Link senden';

  @override
  String get authOr => 'ODER';

  @override
  String get aiOfflineError =>
      'Keine Internetverbindung. Prüfe dein Netzwerk und versuche es erneut.';

  @override
  String get aiSignInRequired =>
      'Melde dich an, um den KI-Assistenten zu nutzen.';

  @override
  String get commonClose => 'Schließen';

  @override
  String get commonDone => 'Fertig';

  @override
  String get commonTryAgain => 'Erneut versuchen';

  @override
  String get aiHeaderDigital => 'Deine VoltSim-KI · Digital';

  @override
  String get aiHeaderAnalog => 'Deine VoltSim-KI · Analog';

  @override
  String get aiPastChats => 'Frühere Chats';

  @override
  String get aiNewChat => 'Neuer Chat';

  @override
  String get aiSuggestExplainDigital => 'Erkläre, was meine Schaltung macht';

  @override
  String get aiSuggestCounter => 'Baue einen 2-Bit-Binärzähler';

  @override
  String get aiSuggestHalfAdder =>
      'Baue einen Halbaddierer mit zwei Kippschaltern und LEDs';

  @override
  String get aiSuggestExplain => 'Erkläre meine Schaltung';

  @override
  String get aiSuggestWhyNot => 'Warum funktioniert meine Schaltung nicht?';

  @override
  String get aiSuggestLed9v => 'Baue eine LED-Schaltung mit 9 V Versorgung';

  @override
  String get aiSuggestRcFilter => 'Baue einen RC-Tiefpass mit 1 kHz';

  @override
  String get aiHi => 'Hallo, ich bin Volt!';

  @override
  String get aiAskIntro =>
      'Frag mich zu deiner Schaltung oder lass mich eine bauen.';

  @override
  String get aiCanSee =>
      'Ich sehe, was auf der Zeichenfläche ist, und die neuesten Simulationsergebnisse (drücke zuerst Start für Spannungen und Ströme). Hänge ein Foto eines Schaltplans oder einer Handzeichnung an, dann baue ich ihn in VoltSim und liste alles auf, was ich raten musste.';

  @override
  String get aiBuildFromImage => 'Aus Bild bauen';

  @override
  String get aiCopy => 'Kopieren';

  @override
  String get aiEdit => 'Bearbeiten';

  @override
  String get aiNoInternet => 'Keine Internetverbindung';

  @override
  String aiBuildError(String error) {
    return 'Ich konnte diese Schaltung nicht verwenden, daher wurde nichts geändert: $error';
  }

  @override
  String aiDiffAdd(String items) {
    return 'Hinzufügen: $items';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Entfernen: $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…und $count weitere Änderungen';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Leitungen: $before → $after';
  }

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Vorgeschlagene Schaltung — $parts Bauteile, $wires Leitungen';
  }

  @override
  String get aiProposedChanges =>
      'Vorgeschlagene Änderungen an deiner Schaltung';

  @override
  String get aiReplacesCanvas =>
      'Dies ersetzt den Inhalt der Zeichenfläche. Du kannst es rückgängig machen.';

  @override
  String get aiTestRanFixed =>
      'Im Simulator getestet. Volt hat ein Problem gefunden und behoben; die Schaltung läuft jetzt fehlerfrei.';

  @override
  String get aiTestRanClean => 'Im Simulator getestet: läuft fehlerfrei.';

  @override
  String get aiSimFound => 'Der Simulatortest hat Folgendes gefunden';

  @override
  String get aiAssumptions => 'Annahmen';

  @override
  String get aiDoubleCheck => 'Bitte prüfen';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSim hat ein Problem mit dieser Schaltung gemeldet: $message. Du kannst es rückgängig machen.';
  }

  @override
  String get aiApply => 'Auf Zeichenfläche anwenden';

  @override
  String get aiDismiss => 'Verwerfen';

  @override
  String get aiBuilding => 'Wird in VoltSim gebaut…';

  @override
  String get aiApplied => 'Angewendet';

  @override
  String get aiUndo => 'Rückgängig';

  @override
  String get aiUndone => 'Rückgängig gemacht';

  @override
  String get aiDismissed => 'Verworfen';

  @override
  String get aiBuildItInVoltSim => 'In VoltSim bauen';

  @override
  String get aiAddImage => 'Schaltplanbild hinzufügen';

  @override
  String get aiAskHint => 'Volt fragen';

  @override
  String get aiSpeak => 'Sprechen';

  @override
  String get aiStop => 'Stopp';

  @override
  String get aiSend => 'Senden';

  @override
  String get aiListening => 'Ich höre zu…';

  @override
  String get aiDeleteChatTitle => 'Diesen Chat löschen?';

  @override
  String aiDeleteChatBody(String title) {
    return '„$title“ und alle Nachrichten werden entfernt.';
  }

  @override
  String get aiChooseGallery => 'Aus Galerie wählen';

  @override
  String get aiTakePhoto => 'Foto aufnehmen';

  @override
  String get aiMicPermission =>
      'Erlaube den Mikrofonzugriff, um mit dem Assistenten zu sprechen.';

  @override
  String get aiCouldntHear =>
      'Das habe ich nicht verstanden. Bitte versuche es erneut.';

  @override
  String get aiVoiceUnavailable =>
      'Spracheingabe ist nicht verfügbar. Prüfe die Berechtigungen für Mikrofon und Spracherkennung.';

  @override
  String get aiPictureError => 'Dieses Bild konnte nicht verwendet werden.';

  @override
  String get aiCopied => 'Kopiert';

  @override
  String get aiStatusTesting => 'Schaltung wird im Simulator getestet…';

  @override
  String get aiStatusFixing => 'Problem gefunden. Volt behebt es…';

  @override
  String get aiStatusTestingFixed => 'Korrigierte Schaltung wird getestet…';

  @override
  String get aiThanksGood => 'Danke für dein Feedback!';

  @override
  String get aiThanksBad => 'Danke, das hilft Volt, besser zu werden.';

  @override
  String get aiGoodAnswer => 'Gute Antwort';

  @override
  String get aiBadAnswer => 'Schlechte Antwort';

  @override
  String get aiLoadError =>
      'Beim Laden der Schaltung ist etwas schiefgelaufen.';

  @override
  String get aiThinking => 'Volt denkt nach…';

  @override
  String get aiStopped => 'Gestoppt.';

  @override
  String get aiNoSavedChats => 'Noch keine gespeicherten Chats.';

  @override
  String get aiDeleteChatTooltip => 'Chat löschen';

  @override
  String get commonDelete => 'Löschen';

  @override
  String get aiAgoNow => 'gerade eben';

  @override
  String aiAgoMin(int n) {
    return 'vor $n Min.';
  }

  @override
  String aiAgoHours(int n) {
    return 'vor $n Std.';
  }

  @override
  String aiAgoDays(int n) {
    return 'vor $n T.';
  }

  @override
  String get lessonAnswerToMove => 'Beantworte diese Frage, um weiterzumachen.';

  @override
  String get lessonOutOfHeartsTitle => 'Keine Herzen mehr';

  @override
  String get lessonOutOfHeartsBody =>
      'Du hast keine Herzen mehr. Lektion neu starten?';

  @override
  String get lessonLeave => 'Verlassen';

  @override
  String get lessonTryAgain => 'Erneut versuchen';

  @override
  String get lessonNotPassedTitle => 'Noch nicht bestanden';

  @override
  String lessonNotPassedBody(int percent, int passMark) {
    return 'Du hast $percent von 100 Punkten erreicht. Zum Bestehen brauchst du $passMark; das nächste Modul bleibt bis dahin gesperrt. Wiederhole das Modul und versuche es erneut.';
  }

  @override
  String get lessonQuitTitle => 'Lektion beenden?';

  @override
  String get lessonQuitBody =>
      'Dein Fortschritt in dieser Lektion geht verloren.';

  @override
  String get lessonKeepGoing => 'Weitermachen';

  @override
  String get lessonQuit => 'Beenden';

  @override
  String get lessonCloseTooltip => 'Lektion schließen';

  @override
  String get lessonSaveErrPrevious =>
      'Schließe zuerst die früheren Lektionen dieses Kurses ab und wiederhole dann diese, um die XP zu erhalten.';

  @override
  String get lessonSaveErrAssessment =>
      'Dein Bestehen konnte nicht gespeichert werden. Prüfe deine Verbindung und wiederhole die Bewertung.';

  @override
  String get lessonSaveErrUnpublished =>
      'Diese Lektion ist noch nicht veröffentlicht und bringt daher keine XP.';

  @override
  String get lessonSaveErrOffline =>
      'Keine Verbindung. Wiederhole die Lektion, wenn du online bist, um sie zu speichern.';

  @override
  String get lessonSaveErrGeneric =>
      'Dein Fortschritt konnte nicht gespeichert werden. Wiederhole die Lektion, um es erneut zu versuchen.';

  @override
  String get lessonAsk => 'Fragen';

  @override
  String get lessonAskInCommunity => 'In der Community fragen';

  @override
  String get lessonHint => 'Hinweis';

  @override
  String get lessonSelectAllCorrect => 'Wähle alle richtigen Antworten aus.';

  @override
  String get lessonSubmitCircuit => 'Schaltung abgeben';

  @override
  String get lessonCircuitMust => 'DEINE SCHALTUNG MUSS';

  @override
  String get lessonBuildInVoltSim => 'IN VOLTSIM BAUEN';

  @override
  String lessonEditCircuit(int count) {
    return 'SCHALTUNG BEARBEITEN ($count Bauteile abgegeben)';
  }

  @override
  String get lessonFormula => 'FORMEL';

  @override
  String get lessonToolkitSoFar => 'Dein Werkzeugkasten bisher';

  @override
  String get lessonUpNext => 'ALS NÄCHSTES';

  @override
  String get lessonContinue => 'WEITER';

  @override
  String get lessonCheck => 'PRÜFEN';

  @override
  String get lessonResetAnswer => 'Antwort zurücksetzen';

  @override
  String get lessonDeleteLast => 'Letztes löschen';

  @override
  String get lessonPraise1 => 'Gut gemacht!';

  @override
  String get lessonPraise2 => 'Sehr gut!';

  @override
  String get lessonPraise3 => 'Richtig!';

  @override
  String get lessonPraise4 => 'Genau!';

  @override
  String get lessonNotQuite => 'Nicht ganz';

  @override
  String get lessonNotMet => 'Nicht erfüllt: ';

  @override
  String get lessonCorrectAnswer => 'Richtige Antwort: ';

  @override
  String get lessonNotSureWhy => 'Nicht sicher, warum? ';

  @override
  String get lessonCheckWhy => 'Warum ansehen…';

  @override
  String get commonRetry => 'Wiederholen';

  @override
  String get labTitle => 'Schaltungslabor';

  @override
  String get labLoadError => 'Deine Schaltungen konnten nicht geladen werden.';

  @override
  String get labSimTitle => 'Schaltungssimulator';

  @override
  String get labSimSubtitle => 'Neue Schaltung · bauen, testen und erkunden';

  @override
  String labRemoveTitle(String name) {
    return '„$name“ entfernen?';
  }

  @override
  String get labRemoveBody =>
      'Dadurch wird es nur aus dieser Liste entfernt. Eine gespeicherte Datei bleibt dort, wo du sie abgelegt hast.';

  @override
  String get labRemove => 'Entfernen';

  @override
  String get labRemoveFromList => 'Aus Liste entfernen';

  @override
  String get leaderboardTitle => 'Bestenliste';

  @override
  String get leaderboardEmpty => 'Noch niemand in dieser Liga.';

  @override
  String get leaderboardFindMe => 'Mich finden';

  @override
  String leaderboardXp(Object xp) {
    return '$xp XP';
  }

  @override
  String get leaderboardLeagues => 'Ligen';

  @override
  String get leaderboardWorldwide => 'Weltweit';

  @override
  String get leaderboardAroundYou => 'IN DEINER NÄHE';

  @override
  String leaderboardYouAre(Object rank) {
    return 'DU BIST #$rank';
  }

  @override
  String get leaderboardTopLeague => 'Du bist in der obersten Liga';

  @override
  String leaderboardXpTo(Object xp, String league) {
    return '$xp XP bis $league';
  }

  @override
  String get leaderboardYou => 'Du';

  @override
  String pathComingSoon(String title) {
    return '$title kommt bald';
  }

  @override
  String get pathOpenError =>
      'Die Lektion konnte nicht geöffnet werden. Versuche es erneut.';

  @override
  String get notifIntro => 'Bleib mit deiner Lernreise verbunden.';

  @override
  String get notifRoutine => 'DEINE LERNROUTINE';

  @override
  String get notifDailyReminder => 'Tägliche Erinnerung';

  @override
  String get notifDailyReminderSub =>
      'Ein freundlicher Anstoß, weiterzulernen und deine Serie zu halten.';

  @override
  String get notifReminderTime => 'Erinnerungszeit';

  @override
  String get notifUpdates => 'NEUIGKEITEN VON VOLT';

  @override
  String get notifMessages => 'Nachrichten von Volt';

  @override
  String get notifMessagesSub =>
      'Ankündigungen und persönliche Neuigkeiten, auch wenn die App geschlossen ist.';

  @override
  String get notifInbox => 'DEIN POSTEINGANG';

  @override
  String get notifEmptyTitle => 'Noch nichts hier';

  @override
  String get notifEmptySub =>
      'Neuigkeiten und Ermutigung von Volt erscheinen hier.';

  @override
  String get notifBlocked =>
      'Benachrichtigungen sind blockiert. Erlaube sie für Volt in den Telefoneinstellungen.';

  @override
  String get notifNotEnabled =>
      'Push-Benachrichtigungen wurden nicht aktiviert. Erlaube Benachrichtigungen für Volt in den Telefoneinstellungen und versuche es erneut.';

  @override
  String get deleteWarning =>
      'Dadurch wird dein Konto dauerhaft gelöscht. Das kann nicht rückgängig gemacht werden.';

  @override
  String get deleteWhatErased => 'Was gelöscht wird';

  @override
  String get deleteErased1 =>
      'Dein Profil, XP, Serie, Level, Abzeichen und Liga';

  @override
  String get deleteErased2 => 'Lektionsfortschritt und Bewertungsversuche';

  @override
  String get deleteErased3 =>
      'Gespeicherte Schaltungen und KI-Assistenten-Chats';

  @override
  String get deleteErased4 =>
      'Deine Community-Beiträge, Kommentare, Stimmen und hochgeladenen Dateien';

  @override
  String get deleteErased5 =>
      'Dein Zugang – du kannst dich mit dieser E-Mail nicht mehr anmelden';

  @override
  String get deleteTypeConfirm => 'Gib zur Bestätigung DELETE ein';

  @override
  String get deleteButton => 'Mein Konto endgültig löschen';

  @override
  String get deleteReadPrivacy => 'Datenschutzerklärung lesen';
}
