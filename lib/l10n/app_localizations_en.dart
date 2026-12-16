// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'Volt';

  @override
  String get navLearn => 'Learn';

  @override
  String get navLab => 'Lab';

  @override
  String get navCommunity => 'Community';

  @override
  String get navProfile => 'Profile';

  @override
  String get commonCancel => 'Cancel';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsPreferences => 'PREFERENCES';

  @override
  String get settingsNotifications => 'Notifications';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsLanguageChoose => 'Choose language';

  @override
  String get settingsSoundTitle => 'Sound effects';

  @override
  String get settingsSoundSubtitle =>
      'Lessons, answers and badges. VoltSim has its own switch.';

  @override
  String get settingsCommunity => 'COMMUNITY';

  @override
  String get settingsInstructor => 'Apply to Become a Verified Instructor';

  @override
  String get settingsPrivacyAccount => 'PRIVACY & ACCOUNT';

  @override
  String get settingsPrivacyPolicy => 'Privacy policy';

  @override
  String get settingsDeleteAccount => 'Delete account';

  @override
  String get settingsLogOut => 'Log out';

  @override
  String get authSignInSubtitle =>
      'Sign in to continue your electronics learning journey.';

  @override
  String get authEmail => 'Email';

  @override
  String get authPassword => 'Password';

  @override
  String get authForgotPassword => 'Forgot password?';

  @override
  String get authLogIn => 'Log in';

  @override
  String get authContinueWithGoogle => 'Continue with Google';

  @override
  String get authSignUp => 'Sign up';

  @override
  String get authFullName => 'Full name';

  @override
  String get authConfirmPassword => 'Confirm password';

  @override
  String get authCreateAccount => 'Create account';

  @override
  String get authSignUpWithGoogle => 'Sign up with Google';

  @override
  String get authAlreadyHaveAccount => 'Already have an account?';

  @override
  String get authResetPassword => 'Reset password';

  @override
  String get authSendLink => 'Send link';

  @override
  String get authOr => 'OR';

  @override
  String get aiOfflineError =>
      'No internet connection. Check your network and try again.';

  @override
  String get aiSignInRequired => 'Sign in to use the AI assistant.';

  @override
  String get commonClose => 'Close';

  @override
  String get commonDone => 'Done';

  @override
  String get commonTryAgain => 'Try again';

  @override
  String get aiHeaderDigital => 'Your VoltSim AI · Digital';

  @override
  String get aiHeaderAnalog => 'Your VoltSim AI · Analog';

  @override
  String get aiPastChats => 'Past chats';

  @override
  String get aiNewChat => 'New chat';

  @override
  String get aiSuggestExplainDigital => 'Explain what my circuit does';

  @override
  String get aiSuggestCounter => 'Build a 2-bit binary counter';

  @override
  String get aiSuggestHalfAdder =>
      'Build a half adder with two toggle switches and LEDs';

  @override
  String get aiSuggestExplain => 'Explain my circuit';

  @override
  String get aiSuggestWhyNot => 'Why isn’t my circuit working?';

  @override
  String get aiSuggestLed9v => 'Build an LED circuit powered from 9 V';

  @override
  String get aiSuggestRcFilter => 'Build a 1 kHz RC low-pass filter';

  @override
  String get aiHi => 'Hi, I’m Volt!';

  @override
  String get aiAskIntro => 'Ask about your circuit, or have me build one.';

  @override
  String get aiCanSee =>
      'I can see what’s on the canvas and the latest simulation results (press Run first for voltages and currents). Attach a photo of a schematic or hand-drawn diagram and I will build it in VoltSim, listing anything I had to guess.';

  @override
  String get aiBuildFromImage => 'Build from an image';

  @override
  String get aiCopy => 'Copy';

  @override
  String get aiEdit => 'Edit';

  @override
  String get aiNoInternet => 'No internet connection';

  @override
  String aiBuildError(String error) {
    return 'I couldn’t use that circuit, so nothing was changed: $error';
  }

  @override
  String aiDiffAdd(String items) {
    return 'Add: $items';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Remove: $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…and $count more changes';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Wires: $before → $after';
  }

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Proposed circuit — $parts parts, $wires wires';
  }

  @override
  String get aiProposedChanges => 'Proposed changes to your circuit';

  @override
  String get aiReplacesCanvas =>
      'This replaces what is on the canvas. You can undo it.';

  @override
  String get aiTestRanFixed =>
      'Test-ran in the simulator. Volt found a problem, fixed it, and it now runs cleanly.';

  @override
  String get aiTestRanClean => 'Test-ran in the simulator: it runs cleanly.';

  @override
  String get aiSimFound => 'The simulator test run found';

  @override
  String get aiAssumptions => 'Assumptions';

  @override
  String get aiDoubleCheck => 'Please double-check';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSim reported a problem with this circuit: $message. You can undo it.';
  }

  @override
  String get aiApply => 'Apply to canvas';

  @override
  String get aiDismiss => 'Dismiss';

  @override
  String get aiBuilding => 'Building in VoltSim…';

  @override
  String get aiApplied => 'Applied';

  @override
  String get aiUndo => 'Undo';

  @override
  String get aiUndone => 'Undone';

  @override
  String get aiDismissed => 'Dismissed';

  @override
  String get aiBuildItInVoltSim => 'Build it in VoltSim';

  @override
  String get aiAddImage => 'Add a schematic image';

  @override
  String get aiAskHint => 'Ask Volt';

  @override
  String get aiSpeak => 'Speak';

  @override
  String get aiStop => 'Stop';

  @override
  String get aiSend => 'Send';

  @override
  String get aiListening => 'Listening…';

  @override
  String get aiDeleteChatTitle => 'Delete this chat?';

  @override
  String aiDeleteChatBody(String title) {
    return '“$title” and all its messages will be removed.';
  }

  @override
  String get aiChooseGallery => 'Choose from gallery';

  @override
  String get aiTakePhoto => 'Take a photo';

  @override
  String get aiMicPermission =>
      'Allow microphone access to talk to the assistant.';

  @override
  String get aiCouldntHear => 'Couldn’t hear that. Please try again.';

  @override
  String get aiVoiceUnavailable =>
      'Voice input isn’t available. Check microphone and speech recognition permissions.';

  @override
  String get aiPictureError => 'Couldn’t use that picture.';

  @override
  String get aiCopied => 'Copied';

  @override
  String get aiStatusTesting => 'Testing the circuit in the simulator…';

  @override
  String get aiStatusFixing => 'Found a problem. Volt is fixing it…';

  @override
  String get aiStatusTestingFixed => 'Testing the fixed circuit…';

  @override
  String get aiThanksGood => 'Thanks for the feedback!';

  @override
  String get aiThanksBad => 'Thanks, that helps Volt improve.';

  @override
  String get aiGoodAnswer => 'Good answer';

  @override
  String get aiBadAnswer => 'Bad answer';

  @override
  String get aiLoadError => 'Something went wrong while loading the circuit.';

  @override
  String get aiThinking => 'Volt is thinking…';

  @override
  String get aiStopped => 'Stopped.';

  @override
  String get aiNoSavedChats => 'No saved chats yet.';

  @override
  String get aiDeleteChatTooltip => 'Delete chat';

  @override
  String get commonDelete => 'Delete';

  @override
  String get aiAgoNow => 'just now';

  @override
  String aiAgoMin(int n) {
    return '$n min ago';
  }

  @override
  String aiAgoHours(int n) {
    return '$n h ago';
  }

  @override
  String aiAgoDays(int n) {
    return '$n d ago';
  }

  @override
  String get lessonAnswerToMove => 'Answer this one to move on.';

  @override
  String get lessonOutOfHeartsTitle => 'Out of hearts';

  @override
  String get lessonOutOfHeartsBody =>
      'You ran out of hearts. Start the lesson again?';

  @override
  String get lessonLeave => 'Leave';

  @override
  String get lessonTryAgain => 'Try again';

  @override
  String get lessonNotPassedTitle => 'Not passed yet';

  @override
  String lessonNotPassedBody(int percent, int passMark) {
    return 'You scored $percent out of 100. You need $passMark to pass, and the next module stays locked until you do. Review the module and try again.';
  }

  @override
  String get lessonQuitTitle => 'Quit lesson?';

  @override
  String get lessonQuitBody => 'Your progress in this lesson will be lost.';

  @override
  String get lessonKeepGoing => 'Keep going';

  @override
  String get lessonQuit => 'Quit';

  @override
  String get lessonCloseTooltip => 'Close lesson';

  @override
  String get lessonSaveErrPrevious =>
      'Finish the earlier lessons in this course first, then replay this one to earn its XP.';

  @override
  String get lessonSaveErrAssessment =>
      'Your pass couldn’t be recorded. Check your connection and take the assessment again.';

  @override
  String get lessonSaveErrUnpublished =>
      'This lesson is not published yet, so it earns no XP.';

  @override
  String get lessonSaveErrOffline =>
      'No connection. Replay the lesson when you are online to save it.';

  @override
  String get lessonSaveErrGeneric =>
      'We couldn’t save your progress. Replay the lesson to try again.';

  @override
  String get lessonAsk => 'Ask';

  @override
  String get lessonAskInCommunity => 'Ask in Community';

  @override
  String get lessonHint => 'Hint';

  @override
  String get lessonSelectAllCorrect => 'Select all correct answers.';

  @override
  String get lessonSubmitCircuit => 'Submit circuit';

  @override
  String get lessonCircuitMust => 'YOUR CIRCUIT MUST';

  @override
  String get lessonBuildInVoltSim => 'BUILD IN VOLTSIM';

  @override
  String lessonEditCircuit(int count) {
    return 'EDIT CIRCUIT ($count parts submitted)';
  }

  @override
  String get lessonFormula => 'FORMULA';

  @override
  String get lessonToolkitSoFar => 'Your toolkit so far';

  @override
  String get lessonUpNext => 'UP NEXT';

  @override
  String get lessonContinue => 'CONTINUE';

  @override
  String get lessonCheck => 'CHECK';

  @override
  String get lessonResetAnswer => 'Reset answer';

  @override
  String get lessonDeleteLast => 'Delete last';

  @override
  String get lessonPraise1 => 'Great work!';

  @override
  String get lessonPraise2 => 'Nice one!';

  @override
  String get lessonPraise3 => 'Correct!';

  @override
  String get lessonPraise4 => 'Spot on!';

  @override
  String get lessonNotQuite => 'Not quite';

  @override
  String get lessonNotMet => 'Not met: ';

  @override
  String get lessonCorrectAnswer => 'Correct answer: ';

  @override
  String get lessonNotSureWhy => 'Not sure why? ';

  @override
  String get lessonCheckWhy => 'Check why…';

  @override
  String get commonRetry => 'Retry';

  @override
  String get labTitle => 'Circuit lab';

  @override
  String get labLoadError => 'Couldn’t load your circuits.';

  @override
  String get labSimTitle => 'Circuit simulator';

  @override
  String get labSimSubtitle => 'New circuit · build, test and explore';

  @override
  String labRemoveTitle(String name) {
    return 'Remove “$name”?';
  }

  @override
  String get labRemoveBody =>
      'This only removes it from this list. A file you saved stays where you put it.';

  @override
  String get labRemove => 'Remove';

  @override
  String get labRemoveFromList => 'Remove from list';

  @override
  String get leaderboardTitle => 'Leaderboard';

  @override
  String get leaderboardEmpty => 'Nobody in this league yet.';

  @override
  String get leaderboardFindMe => 'Find me';

  @override
  String leaderboardXp(Object xp) {
    return '$xp XP';
  }

  @override
  String get leaderboardLeagues => 'Leagues';

  @override
  String get leaderboardWorldwide => 'Worldwide';

  @override
  String get leaderboardAroundYou => 'AROUND YOU';

  @override
  String leaderboardYouAre(Object rank) {
    return 'YOU ARE #$rank';
  }

  @override
  String get leaderboardTopLeague => 'You are in the top league';

  @override
  String leaderboardXpTo(Object xp, String league) {
    return '$xp XP to $league';
  }

  @override
  String get leaderboardYou => 'You';

  @override
  String pathComingSoon(String title) {
    return '$title is coming soon';
  }

  @override
  String get pathOpenError => 'Couldn’t open the lesson. Try again.';

  @override
  String get notifIntro => 'Stay connected with your learning journey.';

  @override
  String get notifRoutine => 'YOUR LEARNING ROUTINE';

  @override
  String get notifDailyReminder => 'Daily reminder';

  @override
  String get notifDailyReminderSub =>
      'A friendly nudge to keep learning and maintain your streak.';

  @override
  String get notifReminderTime => 'Reminder time';

  @override
  String get notifUpdates => 'UPDATES FROM VOLT';

  @override
  String get notifMessages => 'Messages from Volt';

  @override
  String get notifMessagesSub =>
      'Announcements and personal updates, even when the app is closed.';

  @override
  String get notifInbox => 'YOUR INBOX';

  @override
  String get notifEmptyTitle => 'Nothing here yet';

  @override
  String get notifEmptySub =>
      'Updates and encouragement from Volt will appear here.';

  @override
  String get notifBlocked =>
      'Notifications are blocked. Allow them for Volt in your phone settings.';

  @override
  String get notifNotEnabled =>
      'Push notifications were not enabled. Allow notifications for Volt in your phone settings and try again.';

  @override
  String get deleteWarning =>
      'This permanently deletes your account. It cannot be undone.';

  @override
  String get deleteWhatErased => 'What will be erased';

  @override
  String get deleteErased1 =>
      'Your profile, XP, streak, level, badges and league';

  @override
  String get deleteErased2 => 'Lesson progress and assessment attempts';

  @override
  String get deleteErased3 => 'Saved circuits and AI assistant chats';

  @override
  String get deleteErased4 =>
      'Your community posts, comments, votes and uploaded files';

  @override
  String get deleteErased5 =>
      'Your sign-in, so you can no longer log in with this email';

  @override
  String get deleteTypeConfirm => 'Type DELETE to confirm';

  @override
  String get deleteButton => 'Delete my account permanently';

  @override
  String get deleteReadPrivacy => 'Read the Privacy Policy';
}
