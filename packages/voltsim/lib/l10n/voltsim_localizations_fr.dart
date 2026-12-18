// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'voltsim_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class VoltSimLocalizationsFr extends VoltSimLocalizations {
  VoltSimLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get aiAddImage => 'Ajouter une image de schéma';

  @override
  String aiAgoDays(int n) {
    return 'il y a $n j';
  }

  @override
  String aiAgoHours(int n) {
    return 'il y a $n h';
  }

  @override
  String aiAgoMin(int n) {
    return 'il y a $n min';
  }

  @override
  String get aiAgoNow => 'à l’instant';

  @override
  String get aiApplied => 'Appliqué';

  @override
  String get aiApply => 'Appliquer au canevas';

  @override
  String get aiAskHint => 'Demander à Volt';

  @override
  String get aiAskIntro =>
      'Posez-moi des questions sur votre circuit, ou demandez-moi d’en construire un.';

  @override
  String get aiAssumptions => 'Hypothèses';

  @override
  String get aiBadAnswer => 'Mauvaise réponse';

  @override
  String aiBuildError(String error) {
    return 'Je n’ai pas pu utiliser ce circuit, donc rien n’a été modifié : $error';
  }

  @override
  String get aiBuildFromImage => 'Construire à partir d’une image';

  @override
  String get aiBuildItInVoltSim => 'Construire dans VoltSim';

  @override
  String get aiBuilding => 'Construction dans VoltSim…';

  @override
  String get aiCanSee =>
      'Je vois ce qui est sur le canevas et les derniers résultats de simulation (appuyez d’abord sur Exécuter pour les tensions et courants). Joignez une photo d’un schéma ou d’un dessin à la main et je le construirai dans VoltSim en listant tout ce que j’ai dû deviner.';

  @override
  String get aiChooseGallery => 'Choisir dans la galerie';

  @override
  String get aiCopied => 'Copié';

  @override
  String get aiCopy => 'Copier';

  @override
  String get aiCouldntHear => 'Je n’ai pas entendu. Veuillez réessayer.';

  @override
  String aiDeleteChatBody(String title) {
    return '« $title » et tous ses messages seront supprimés.';
  }

  @override
  String get aiDeleteChatTitle => 'Supprimer cette conversation ?';

  @override
  String get aiDeleteChatTooltip => 'Supprimer la conversation';

  @override
  String aiDiffAdd(String items) {
    return 'Ajouter : $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…et $count autres modifications';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Supprimer : $items';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Fils : $before → $after';
  }

  @override
  String get aiDismiss => 'Ignorer';

  @override
  String get aiDismissed => 'Ignoré';

  @override
  String get aiDoubleCheck => 'À vérifier';

  @override
  String get aiEdit => 'Modifier';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSim a signalé un problème avec ce circuit : $message. Vous pouvez annuler.';
  }

  @override
  String get aiGoodAnswer => 'Bonne réponse';

  @override
  String get aiHeaderAnalog => 'Votre IA VoltSim · Analogique';

  @override
  String get aiHeaderDigital => 'Votre IA VoltSim · Numérique';

  @override
  String get aiHi => 'Salut, je suis Volt !';

  @override
  String get aiListening => 'À l’écoute…';

  @override
  String get aiLoadError =>
      'Une erreur s’est produite lors du chargement du circuit.';

  @override
  String get aiMicPermission =>
      'Autorisez l’accès au micro pour parler à l’assistant.';

  @override
  String get aiNewChat => 'Nouvelle conversation';

  @override
  String get aiNoInternet => 'Pas de connexion Internet';

  @override
  String get aiNoSavedChats => 'Aucune conversation enregistrée.';

  @override
  String get aiOfflineError =>
      'Pas de connexion Internet. Vérifiez votre réseau et réessayez.';

  @override
  String get aiPastChats => 'Conversations passées';

  @override
  String get aiPictureError => 'Impossible d’utiliser cette image.';

  @override
  String get aiProposedChanges => 'Modifications proposées pour votre circuit';

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Circuit proposé — $parts composants, $wires fils';
  }

  @override
  String get aiReplacesCanvas =>
      'Cela remplace ce qui est sur le canevas. Vous pouvez annuler.';

  @override
  String get aiSend => 'Envoyer';

  @override
  String get aiSignInRequired => 'Connectez-vous pour utiliser l’assistant IA.';

  @override
  String get aiSimFound => 'Le test dans le simulateur a détecté';

  @override
  String get aiSpeak => 'Parler';

  @override
  String get aiStatusFixing => 'Problème détecté. Volt le corrige…';

  @override
  String get aiStatusTesting => 'Test du circuit dans le simulateur…';

  @override
  String get aiStatusTestingFixed => 'Test du circuit corrigé…';

  @override
  String get aiStop => 'Arrêter';

  @override
  String get aiStopped => 'Arrêté.';

  @override
  String get aiSuggestCounter => 'Construire un compteur binaire 2 bits';

  @override
  String get aiSuggestExplain => 'Expliquer mon circuit';

  @override
  String get aiSuggestExplainDigital => 'Expliquer ce que fait mon circuit';

  @override
  String get aiSuggestHalfAdder =>
      'Construire un demi-additionneur avec deux interrupteurs et des LED';

  @override
  String get aiSuggestLed9v => 'Construire un circuit LED alimenté en 9 V';

  @override
  String get aiSuggestRcFilter => 'Construire un filtre passe-bas RC à 1 kHz';

  @override
  String get aiSuggestWhyNot => 'Pourquoi mon circuit ne fonctionne-t-il pas ?';

  @override
  String get aiTakePhoto => 'Prendre une photo';

  @override
  String get aiTestRanClean =>
      'Testé dans le simulateur : il fonctionne sans erreur.';

  @override
  String get aiTestRanFixed =>
      'Testé dans le simulateur. Volt a trouvé un problème, l’a corrigé, et le circuit fonctionne maintenant sans erreur.';

  @override
  String get aiThanksBad => 'Merci, cela aide Volt à s’améliorer.';

  @override
  String get aiThanksGood => 'Merci pour votre retour !';

  @override
  String get aiThinking => 'Volt réfléchit…';

  @override
  String get aiUndo => 'Annuler';

  @override
  String get aiUndone => 'Annulé';

  @override
  String get aiVoiceUnavailable =>
      'La saisie vocale n’est pas disponible. Vérifiez les autorisations du micro et de la reconnaissance vocale.';

  @override
  String get commonCancel => 'Annuler';

  @override
  String get commonClose => 'Fermer';

  @override
  String get commonDelete => 'Supprimer';

  @override
  String get commonDone => 'Terminé';

  @override
  String get commonRetry => 'Réessayer';

  @override
  String get commonTryAgain => 'Réessayer';
}
