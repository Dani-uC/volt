// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'voltsim_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class VoltSimLocalizationsDe extends VoltSimLocalizations {
  VoltSimLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get aiAddImage => 'Schaltplanbild hinzufügen';

  @override
  String aiAgoDays(int n) {
    return 'vor $n T.';
  }

  @override
  String aiAgoHours(int n) {
    return 'vor $n Std.';
  }

  @override
  String aiAgoMin(int n) {
    return 'vor $n Min.';
  }

  @override
  String get aiAgoNow => 'gerade eben';

  @override
  String get aiApplied => 'Angewendet';

  @override
  String get aiApply => 'Auf Zeichenfläche anwenden';

  @override
  String get aiAskHint => 'Volt fragen';

  @override
  String get aiAskIntro =>
      'Frag mich zu deiner Schaltung oder lass mich eine bauen.';

  @override
  String get aiAssumptions => 'Annahmen';

  @override
  String get aiBadAnswer => 'Schlechte Antwort';

  @override
  String aiBuildError(String error) {
    return 'Ich konnte diese Schaltung nicht verwenden, daher wurde nichts geändert: $error';
  }

  @override
  String get aiBuildFromImage => 'Aus Bild bauen';

  @override
  String get aiBuildItInVoltSim => 'In VoltSim bauen';

  @override
  String get aiBuilding => 'Wird in VoltSim gebaut…';

  @override
  String get aiCanSee =>
      'Ich sehe, was auf der Zeichenfläche ist, und die neuesten Simulationsergebnisse (drücke zuerst Start für Spannungen und Ströme). Hänge ein Foto eines Schaltplans oder einer Handzeichnung an, dann baue ich ihn in VoltSim und liste alles auf, was ich raten musste.';

  @override
  String get aiChooseGallery => 'Aus Galerie wählen';

  @override
  String get aiCopied => 'Kopiert';

  @override
  String get aiCopy => 'Kopieren';

  @override
  String get aiCouldntHear =>
      'Das habe ich nicht verstanden. Bitte versuche es erneut.';

  @override
  String aiDeleteChatBody(String title) {
    return '„$title“ und alle Nachrichten werden entfernt.';
  }

  @override
  String get aiDeleteChatTitle => 'Diesen Chat löschen?';

  @override
  String get aiDeleteChatTooltip => 'Chat löschen';

  @override
  String aiDiffAdd(String items) {
    return 'Hinzufügen: $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…und $count weitere Änderungen';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Entfernen: $items';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Leitungen: $before → $after';
  }

  @override
  String get aiDismiss => 'Verwerfen';

  @override
  String get aiDismissed => 'Verworfen';

  @override
  String get aiDoubleCheck => 'Bitte prüfen';

  @override
  String get aiEdit => 'Bearbeiten';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSim hat ein Problem mit dieser Schaltung gemeldet: $message. Du kannst es rückgängig machen.';
  }

  @override
  String get aiGoodAnswer => 'Gute Antwort';

  @override
  String get aiHeaderAnalog => 'Deine VoltSim-KI · Analog';

  @override
  String get aiHeaderDigital => 'Deine VoltSim-KI · Digital';

  @override
  String get aiHi => 'Hallo, ich bin Volt!';

  @override
  String get aiListening => 'Ich höre zu…';

  @override
  String get aiLoadError =>
      'Beim Laden der Schaltung ist etwas schiefgelaufen.';

  @override
  String get aiMicPermission =>
      'Erlaube den Mikrofonzugriff, um mit dem Assistenten zu sprechen.';

  @override
  String get aiNewChat => 'Neuer Chat';

  @override
  String get aiNoInternet => 'Keine Internetverbindung';

  @override
  String get aiNoSavedChats => 'Noch keine gespeicherten Chats.';

  @override
  String get aiOfflineError =>
      'Keine Internetverbindung. Prüfe dein Netzwerk und versuche es erneut.';

  @override
  String get aiPastChats => 'Frühere Chats';

  @override
  String get aiPictureError => 'Dieses Bild konnte nicht verwendet werden.';

  @override
  String get aiProposedChanges =>
      'Vorgeschlagene Änderungen an deiner Schaltung';

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Vorgeschlagene Schaltung — $parts Bauteile, $wires Leitungen';
  }

  @override
  String get aiReplacesCanvas =>
      'Dies ersetzt den Inhalt der Zeichenfläche. Du kannst es rückgängig machen.';

  @override
  String get aiSend => 'Senden';

  @override
  String get aiSignInRequired =>
      'Melde dich an, um den KI-Assistenten zu nutzen.';

  @override
  String get aiSimFound => 'Der Simulatortest hat Folgendes gefunden';

  @override
  String get aiSpeak => 'Sprechen';

  @override
  String get aiStatusFixing => 'Problem gefunden. Volt behebt es…';

  @override
  String get aiStatusTesting => 'Schaltung wird im Simulator getestet…';

  @override
  String get aiStatusTestingFixed => 'Korrigierte Schaltung wird getestet…';

  @override
  String get aiStop => 'Stopp';

  @override
  String get aiStopped => 'Gestoppt.';

  @override
  String get aiSuggestCounter => 'Baue einen 2-Bit-Binärzähler';

  @override
  String get aiSuggestExplain => 'Erkläre meine Schaltung';

  @override
  String get aiSuggestExplainDigital => 'Erkläre, was meine Schaltung macht';

  @override
  String get aiSuggestHalfAdder =>
      'Baue einen Halbaddierer mit zwei Kippschaltern und LEDs';

  @override
  String get aiSuggestLed9v => 'Baue eine LED-Schaltung mit 9 V Versorgung';

  @override
  String get aiSuggestRcFilter => 'Baue einen RC-Tiefpass mit 1 kHz';

  @override
  String get aiSuggestWhyNot => 'Warum funktioniert meine Schaltung nicht?';

  @override
  String get aiTakePhoto => 'Foto aufnehmen';

  @override
  String get aiTestRanClean => 'Im Simulator getestet: läuft fehlerfrei.';

  @override
  String get aiTestRanFixed =>
      'Im Simulator getestet. Volt hat ein Problem gefunden und behoben; die Schaltung läuft jetzt fehlerfrei.';

  @override
  String get aiThanksBad => 'Danke, das hilft Volt, besser zu werden.';

  @override
  String get aiThanksGood => 'Danke für dein Feedback!';

  @override
  String get aiThinking => 'Volt denkt nach…';

  @override
  String get aiUndo => 'Rückgängig';

  @override
  String get aiUndone => 'Rückgängig gemacht';

  @override
  String get aiVoiceUnavailable =>
      'Spracheingabe ist nicht verfügbar. Prüfe die Berechtigungen für Mikrofon und Spracherkennung.';

  @override
  String get commonCancel => 'Abbrechen';

  @override
  String get commonClose => 'Schließen';

  @override
  String get commonDelete => 'Löschen';

  @override
  String get commonDone => 'Fertig';

  @override
  String get commonRetry => 'Wiederholen';

  @override
  String get commonTryAgain => 'Erneut versuchen';
}
