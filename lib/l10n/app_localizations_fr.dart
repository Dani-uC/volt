// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get appName => 'Volt';

  @override
  String get navLearn => 'Apprendre';

  @override
  String get navLab => 'Labo';

  @override
  String get navCommunity => 'Communauté';

  @override
  String get navProfile => 'Profil';

  @override
  String get commonCancel => 'Annuler';

  @override
  String get settingsTitle => 'Paramètres';

  @override
  String get settingsPreferences => 'PRÉFÉRENCES';

  @override
  String get settingsNotifications => 'Notifications';

  @override
  String get settingsLanguage => 'Langue';

  @override
  String get settingsLanguageChoose => 'Choisir la langue';

  @override
  String get settingsSoundTitle => 'Effets sonores';

  @override
  String get settingsSoundSubtitle =>
      'Leçons, réponses et badges. VoltSim a son propre interrupteur.';

  @override
  String get settingsCommunity => 'COMMUNAUTÉ';

  @override
  String get settingsInstructor => 'Devenir instructeur vérifié';

  @override
  String get settingsPrivacyAccount => 'CONFIDENTIALITÉ ET COMPTE';

  @override
  String get settingsPrivacyPolicy => 'Politique de confidentialité';

  @override
  String get settingsDeleteAccount => 'Supprimer le compte';

  @override
  String get settingsLogOut => 'Se déconnecter';

  @override
  String get authSignInSubtitle =>
      'Connectez-vous pour poursuivre votre apprentissage de l’électronique.';

  @override
  String get authEmail => 'E-mail';

  @override
  String get authPassword => 'Mot de passe';

  @override
  String get authForgotPassword => 'Mot de passe oublié ?';

  @override
  String get authLogIn => 'Se connecter';

  @override
  String get authContinueWithGoogle => 'Continuer avec Google';

  @override
  String get authSignUp => 'S’inscrire';

  @override
  String get authFullName => 'Nom complet';

  @override
  String get authConfirmPassword => 'Confirmer le mot de passe';

  @override
  String get authCreateAccount => 'Créer un compte';

  @override
  String get authSignUpWithGoogle => 'S’inscrire avec Google';

  @override
  String get authAlreadyHaveAccount => 'Vous avez déjà un compte ?';

  @override
  String get authResetPassword => 'Réinitialiser le mot de passe';

  @override
  String get authSendLink => 'Envoyer le lien';

  @override
  String get authOr => 'OU';

  @override
  String get aiOfflineError =>
      'Pas de connexion Internet. Vérifiez votre réseau et réessayez.';

  @override
  String get aiSignInRequired => 'Connectez-vous pour utiliser l’assistant IA.';

  @override
  String get commonClose => 'Fermer';

  @override
  String get commonDone => 'Terminé';

  @override
  String get commonTryAgain => 'Réessayer';

  @override
  String get aiHeaderDigital => 'Votre IA VoltSim · Numérique';

  @override
  String get aiHeaderAnalog => 'Votre IA VoltSim · Analogique';

  @override
  String get aiPastChats => 'Conversations passées';

  @override
  String get aiNewChat => 'Nouvelle conversation';

  @override
  String get aiSuggestExplainDigital => 'Expliquer ce que fait mon circuit';

  @override
  String get aiSuggestCounter => 'Construire un compteur binaire 2 bits';

  @override
  String get aiSuggestHalfAdder =>
      'Construire un demi-additionneur avec deux interrupteurs et des LED';

  @override
  String get aiSuggestExplain => 'Expliquer mon circuit';

  @override
  String get aiSuggestWhyNot => 'Pourquoi mon circuit ne fonctionne-t-il pas ?';

  @override
  String get aiSuggestLed9v => 'Construire un circuit LED alimenté en 9 V';

  @override
  String get aiSuggestRcFilter => 'Construire un filtre passe-bas RC à 1 kHz';

  @override
  String get aiHi => 'Salut, je suis Volt !';

  @override
  String get aiAskIntro =>
      'Posez-moi des questions sur votre circuit, ou demandez-moi d’en construire un.';

  @override
  String get aiCanSee =>
      'Je vois ce qui est sur le canevas et les derniers résultats de simulation (appuyez d’abord sur Exécuter pour les tensions et courants). Joignez une photo d’un schéma ou d’un dessin à la main et je le construirai dans VoltSim en listant tout ce que j’ai dû deviner.';

  @override
  String get aiBuildFromImage => 'Construire à partir d’une image';

  @override
  String get aiCopy => 'Copier';

  @override
  String get aiEdit => 'Modifier';

  @override
  String get aiNoInternet => 'Pas de connexion Internet';

  @override
  String aiBuildError(String error) {
    return 'Je n’ai pas pu utiliser ce circuit, donc rien n’a été modifié : $error';
  }

  @override
  String aiDiffAdd(String items) {
    return 'Ajouter : $items';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Supprimer : $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…et $count autres modifications';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Fils : $before → $after';
  }

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Circuit proposé — $parts composants, $wires fils';
  }

  @override
  String get aiProposedChanges => 'Modifications proposées pour votre circuit';

  @override
  String get aiReplacesCanvas =>
      'Cela remplace ce qui est sur le canevas. Vous pouvez annuler.';

  @override
  String get aiTestRanFixed =>
      'Testé dans le simulateur. Volt a trouvé un problème, l’a corrigé, et le circuit fonctionne maintenant sans erreur.';

  @override
  String get aiTestRanClean =>
      'Testé dans le simulateur : il fonctionne sans erreur.';

  @override
  String get aiSimFound => 'Le test dans le simulateur a détecté';

  @override
  String get aiAssumptions => 'Hypothèses';

  @override
  String get aiDoubleCheck => 'À vérifier';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSim a signalé un problème avec ce circuit : $message. Vous pouvez annuler.';
  }

  @override
  String get aiApply => 'Appliquer au canevas';

  @override
  String get aiDismiss => 'Ignorer';

  @override
  String get aiBuilding => 'Construction dans VoltSim…';

  @override
  String get aiApplied => 'Appliqué';

  @override
  String get aiUndo => 'Annuler';

  @override
  String get aiUndone => 'Annulé';

  @override
  String get aiDismissed => 'Ignoré';

  @override
  String get aiBuildItInVoltSim => 'Construire dans VoltSim';

  @override
  String get aiAddImage => 'Ajouter une image de schéma';

  @override
  String get aiAskHint => 'Demander à Volt';

  @override
  String get aiSpeak => 'Parler';

  @override
  String get aiStop => 'Arrêter';

  @override
  String get aiSend => 'Envoyer';

  @override
  String get aiListening => 'À l’écoute…';

  @override
  String get aiDeleteChatTitle => 'Supprimer cette conversation ?';

  @override
  String aiDeleteChatBody(String title) {
    return '« $title » et tous ses messages seront supprimés.';
  }

  @override
  String get aiChooseGallery => 'Choisir dans la galerie';

  @override
  String get aiTakePhoto => 'Prendre une photo';

  @override
  String get aiMicPermission =>
      'Autorisez l’accès au micro pour parler à l’assistant.';

  @override
  String get aiCouldntHear => 'Je n’ai pas entendu. Veuillez réessayer.';

  @override
  String get aiVoiceUnavailable =>
      'La saisie vocale n’est pas disponible. Vérifiez les autorisations du micro et de la reconnaissance vocale.';

  @override
  String get aiPictureError => 'Impossible d’utiliser cette image.';

  @override
  String get aiCopied => 'Copié';

  @override
  String get aiStatusTesting => 'Test du circuit dans le simulateur…';

  @override
  String get aiStatusFixing => 'Problème détecté. Volt le corrige…';

  @override
  String get aiStatusTestingFixed => 'Test du circuit corrigé…';

  @override
  String get aiThanksGood => 'Merci pour votre retour !';

  @override
  String get aiThanksBad => 'Merci, cela aide Volt à s’améliorer.';

  @override
  String get aiGoodAnswer => 'Bonne réponse';

  @override
  String get aiBadAnswer => 'Mauvaise réponse';

  @override
  String get aiLoadError =>
      'Une erreur s’est produite lors du chargement du circuit.';

  @override
  String get aiThinking => 'Volt réfléchit…';

  @override
  String get aiStopped => 'Arrêté.';

  @override
  String get aiNoSavedChats => 'Aucune conversation enregistrée.';

  @override
  String get aiDeleteChatTooltip => 'Supprimer la conversation';

  @override
  String get commonDelete => 'Supprimer';

  @override
  String get aiAgoNow => 'à l’instant';

  @override
  String aiAgoMin(int n) {
    return 'il y a $n min';
  }

  @override
  String aiAgoHours(int n) {
    return 'il y a $n h';
  }

  @override
  String aiAgoDays(int n) {
    return 'il y a $n j';
  }

  @override
  String get lessonAnswerToMove => 'Répondez pour continuer.';

  @override
  String get lessonOutOfHeartsTitle => 'Plus de cœurs';

  @override
  String get lessonOutOfHeartsBody =>
      'Vous n’avez plus de cœurs. Recommencer la leçon ?';

  @override
  String get lessonLeave => 'Quitter';

  @override
  String get lessonTryAgain => 'Réessayer';

  @override
  String get lessonNotPassedTitle => 'Pas encore réussi';

  @override
  String lessonNotPassedBody(int percent, int passMark) {
    return 'Votre score est de $percent sur 100. Il faut $passMark pour réussir, et le module suivant reste verrouillé tant que ce n’est pas le cas. Révisez le module et réessayez.';
  }

  @override
  String get lessonQuitTitle => 'Quitter la leçon ?';

  @override
  String get lessonQuitBody =>
      'Votre progression dans cette leçon sera perdue.';

  @override
  String get lessonKeepGoing => 'Continuer';

  @override
  String get lessonQuit => 'Quitter';

  @override
  String get lessonCloseTooltip => 'Fermer la leçon';

  @override
  String get lessonSaveErrPrevious =>
      'Terminez d’abord les leçons précédentes de ce cours, puis rejouez celle-ci pour gagner ses XP.';

  @override
  String get lessonSaveErrAssessment =>
      'Votre réussite n’a pas pu être enregistrée. Vérifiez votre connexion et repassez l’évaluation.';

  @override
  String get lessonSaveErrUnpublished =>
      'Cette leçon n’est pas encore publiée, elle ne rapporte donc pas d’XP.';

  @override
  String get lessonSaveErrOffline =>
      'Pas de connexion. Rejouez la leçon une fois en ligne pour l’enregistrer.';

  @override
  String get lessonSaveErrGeneric =>
      'Impossible d’enregistrer votre progression. Rejouez la leçon pour réessayer.';

  @override
  String get lessonAsk => 'Demander';

  @override
  String get lessonAskInCommunity => 'Demander à la communauté';

  @override
  String get lessonHint => 'Indice';

  @override
  String get lessonSelectAllCorrect =>
      'Sélectionnez toutes les bonnes réponses.';

  @override
  String get lessonSubmitCircuit => 'Envoyer le circuit';

  @override
  String get lessonCircuitMust => 'VOTRE CIRCUIT DOIT';

  @override
  String get lessonBuildInVoltSim => 'CONSTRUIRE DANS VOLTSIM';

  @override
  String lessonEditCircuit(int count) {
    return 'MODIFIER LE CIRCUIT ($count composants envoyés)';
  }

  @override
  String get lessonFormula => 'FORMULE';

  @override
  String get lessonToolkitSoFar => 'Votre boîte à outils jusqu’ici';

  @override
  String get lessonUpNext => 'À SUIVRE';

  @override
  String get lessonContinue => 'CONTINUER';

  @override
  String get lessonCheck => 'VÉRIFIER';

  @override
  String get lessonResetAnswer => 'Réinitialiser la réponse';

  @override
  String get lessonDeleteLast => 'Supprimer le dernier';

  @override
  String get lessonPraise1 => 'Beau travail !';

  @override
  String get lessonPraise2 => 'Bien joué !';

  @override
  String get lessonPraise3 => 'Correct !';

  @override
  String get lessonPraise4 => 'Exactement !';

  @override
  String get lessonNotQuite => 'Pas tout à fait';

  @override
  String get lessonNotMet => 'Non satisfait : ';

  @override
  String get lessonCorrectAnswer => 'Bonne réponse : ';

  @override
  String get lessonNotSureWhy => 'Pas sûr de comprendre ? ';

  @override
  String get lessonCheckWhy => 'Voir pourquoi…';

  @override
  String get commonRetry => 'Réessayer';

  @override
  String get labTitle => 'Labo de circuits';

  @override
  String get labLoadError => 'Impossible de charger vos circuits.';

  @override
  String get labSimTitle => 'Simulateur de circuits';

  @override
  String get labSimSubtitle =>
      'Nouveau circuit · construisez, testez et explorez';

  @override
  String labRemoveTitle(String name) {
    return 'Retirer « $name » ?';
  }

  @override
  String get labRemoveBody =>
      'Cela le retire seulement de cette liste. Un fichier enregistré reste là où vous l’avez placé.';

  @override
  String get labRemove => 'Retirer';

  @override
  String get labRemoveFromList => 'Retirer de la liste';

  @override
  String get leaderboardTitle => 'Classement';

  @override
  String get leaderboardEmpty => 'Personne dans cette ligue pour l’instant.';

  @override
  String get leaderboardFindMe => 'Me trouver';

  @override
  String leaderboardXp(Object xp) {
    return '$xp XP';
  }

  @override
  String get leaderboardLeagues => 'Ligues';

  @override
  String get leaderboardWorldwide => 'Monde';

  @override
  String get leaderboardAroundYou => 'AUTOUR DE VOUS';

  @override
  String leaderboardYouAre(Object rank) {
    return 'VOUS ÊTES N°$rank';
  }

  @override
  String get leaderboardTopLeague => 'Vous êtes dans la ligue supérieure';

  @override
  String leaderboardXpTo(Object xp, String league) {
    return '$xp XP pour atteindre $league';
  }

  @override
  String get leaderboardYou => 'Vous';

  @override
  String pathComingSoon(String title) {
    return '$title arrive bientôt';
  }

  @override
  String get pathOpenError => 'Impossible d’ouvrir la leçon. Réessayez.';

  @override
  String get notifIntro => 'Restez connecté à votre parcours d’apprentissage.';

  @override
  String get notifRoutine => 'VOTRE ROUTINE D’APPRENTISSAGE';

  @override
  String get notifDailyReminder => 'Rappel quotidien';

  @override
  String get notifDailyReminderSub =>
      'Un petit rappel pour continuer à apprendre et garder votre série.';

  @override
  String get notifReminderTime => 'Heure du rappel';

  @override
  String get notifUpdates => 'NOUVEAUTÉS DE VOLT';

  @override
  String get notifMessages => 'Messages de Volt';

  @override
  String get notifMessagesSub =>
      'Annonces et actualités personnelles, même lorsque l’application est fermée.';

  @override
  String get notifInbox => 'VOTRE BOÎTE DE RÉCEPTION';

  @override
  String get notifEmptyTitle => 'Rien ici pour l’instant';

  @override
  String get notifEmptySub =>
      'Les nouveautés et encouragements de Volt apparaîtront ici.';

  @override
  String get notifBlocked =>
      'Les notifications sont bloquées. Autorisez-les pour Volt dans les réglages de votre téléphone.';

  @override
  String get notifNotEnabled =>
      'Les notifications push n’ont pas été activées. Autorisez les notifications pour Volt dans les réglages de votre téléphone, puis réessayez.';

  @override
  String get deleteWarning =>
      'Cela supprime définitivement votre compte. Cette action est irréversible.';

  @override
  String get deleteWhatErased => 'Ce qui sera effacé';

  @override
  String get deleteErased1 =>
      'Votre profil, vos XP, série, niveau, badges et ligue';

  @override
  String get deleteErased2 =>
      'La progression des leçons et les tentatives d’évaluation';

  @override
  String get deleteErased3 =>
      'Les circuits enregistrés et les conversations avec l’assistant IA';

  @override
  String get deleteErased4 =>
      'Vos publications, commentaires, votes et fichiers téléversés de la communauté';

  @override
  String get deleteErased5 =>
      'Votre connexion : vous ne pourrez plus vous connecter avec cet e-mail';

  @override
  String get deleteTypeConfirm => 'Saisissez DELETE pour confirmer';

  @override
  String get deleteButton => 'Supprimer définitivement mon compte';

  @override
  String get deleteReadPrivacy => 'Lire la politique de confidentialité';
}
