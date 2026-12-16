import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_ja.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('ja'),
    Locale('pt'),
  ];

  /// appName
  ///
  /// In en, this message translates to:
  /// **'Volt'**
  String get appName;

  /// navLearn
  ///
  /// In en, this message translates to:
  /// **'Learn'**
  String get navLearn;

  /// navLab
  ///
  /// In en, this message translates to:
  /// **'Lab'**
  String get navLab;

  /// navCommunity
  ///
  /// In en, this message translates to:
  /// **'Community'**
  String get navCommunity;

  /// navProfile
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get navProfile;

  /// commonCancel
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// settingsTitle
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// settingsPreferences
  ///
  /// In en, this message translates to:
  /// **'PREFERENCES'**
  String get settingsPreferences;

  /// settingsNotifications
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get settingsNotifications;

  /// settingsLanguage
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// settingsLanguageChoose
  ///
  /// In en, this message translates to:
  /// **'Choose language'**
  String get settingsLanguageChoose;

  /// settingsSoundTitle
  ///
  /// In en, this message translates to:
  /// **'Sound effects'**
  String get settingsSoundTitle;

  /// settingsSoundSubtitle
  ///
  /// In en, this message translates to:
  /// **'Lessons, answers and badges. VoltSim has its own switch.'**
  String get settingsSoundSubtitle;

  /// settingsCommunity
  ///
  /// In en, this message translates to:
  /// **'COMMUNITY'**
  String get settingsCommunity;

  /// settingsInstructor
  ///
  /// In en, this message translates to:
  /// **'Apply to Become a Verified Instructor'**
  String get settingsInstructor;

  /// settingsPrivacyAccount
  ///
  /// In en, this message translates to:
  /// **'PRIVACY & ACCOUNT'**
  String get settingsPrivacyAccount;

  /// settingsPrivacyPolicy
  ///
  /// In en, this message translates to:
  /// **'Privacy policy'**
  String get settingsPrivacyPolicy;

  /// settingsDeleteAccount
  ///
  /// In en, this message translates to:
  /// **'Delete account'**
  String get settingsDeleteAccount;

  /// settingsLogOut
  ///
  /// In en, this message translates to:
  /// **'Log out'**
  String get settingsLogOut;

  /// authSignInSubtitle
  ///
  /// In en, this message translates to:
  /// **'Sign in to continue your electronics learning journey.'**
  String get authSignInSubtitle;

  /// authEmail
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get authEmail;

  /// authPassword
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get authPassword;

  /// authForgotPassword
  ///
  /// In en, this message translates to:
  /// **'Forgot password?'**
  String get authForgotPassword;

  /// authLogIn
  ///
  /// In en, this message translates to:
  /// **'Log in'**
  String get authLogIn;

  /// authContinueWithGoogle
  ///
  /// In en, this message translates to:
  /// **'Continue with Google'**
  String get authContinueWithGoogle;

  /// authSignUp
  ///
  /// In en, this message translates to:
  /// **'Sign up'**
  String get authSignUp;

  /// authFullName
  ///
  /// In en, this message translates to:
  /// **'Full name'**
  String get authFullName;

  /// authConfirmPassword
  ///
  /// In en, this message translates to:
  /// **'Confirm password'**
  String get authConfirmPassword;

  /// authCreateAccount
  ///
  /// In en, this message translates to:
  /// **'Create account'**
  String get authCreateAccount;

  /// authSignUpWithGoogle
  ///
  /// In en, this message translates to:
  /// **'Sign up with Google'**
  String get authSignUpWithGoogle;

  /// authAlreadyHaveAccount
  ///
  /// In en, this message translates to:
  /// **'Already have an account?'**
  String get authAlreadyHaveAccount;

  /// authResetPassword
  ///
  /// In en, this message translates to:
  /// **'Reset password'**
  String get authResetPassword;

  /// authSendLink
  ///
  /// In en, this message translates to:
  /// **'Send link'**
  String get authSendLink;

  /// authOr
  ///
  /// In en, this message translates to:
  /// **'OR'**
  String get authOr;

  /// aiOfflineError
  ///
  /// In en, this message translates to:
  /// **'No internet connection. Check your network and try again.'**
  String get aiOfflineError;

  /// aiSignInRequired
  ///
  /// In en, this message translates to:
  /// **'Sign in to use the AI assistant.'**
  String get aiSignInRequired;

  /// commonClose
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get commonClose;

  /// commonDone
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get commonDone;

  /// commonTryAgain
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get commonTryAgain;

  /// aiHeaderDigital
  ///
  /// In en, this message translates to:
  /// **'Your VoltSim AI · Digital'**
  String get aiHeaderDigital;

  /// aiHeaderAnalog
  ///
  /// In en, this message translates to:
  /// **'Your VoltSim AI · Analog'**
  String get aiHeaderAnalog;

  /// aiPastChats
  ///
  /// In en, this message translates to:
  /// **'Past chats'**
  String get aiPastChats;

  /// aiNewChat
  ///
  /// In en, this message translates to:
  /// **'New chat'**
  String get aiNewChat;

  /// aiSuggestExplainDigital
  ///
  /// In en, this message translates to:
  /// **'Explain what my circuit does'**
  String get aiSuggestExplainDigital;

  /// aiSuggestCounter
  ///
  /// In en, this message translates to:
  /// **'Build a 2-bit binary counter'**
  String get aiSuggestCounter;

  /// aiSuggestHalfAdder
  ///
  /// In en, this message translates to:
  /// **'Build a half adder with two toggle switches and LEDs'**
  String get aiSuggestHalfAdder;

  /// aiSuggestExplain
  ///
  /// In en, this message translates to:
  /// **'Explain my circuit'**
  String get aiSuggestExplain;

  /// aiSuggestWhyNot
  ///
  /// In en, this message translates to:
  /// **'Why isn’t my circuit working?'**
  String get aiSuggestWhyNot;

  /// aiSuggestLed9v
  ///
  /// In en, this message translates to:
  /// **'Build an LED circuit powered from 9 V'**
  String get aiSuggestLed9v;

  /// aiSuggestRcFilter
  ///
  /// In en, this message translates to:
  /// **'Build a 1 kHz RC low-pass filter'**
  String get aiSuggestRcFilter;

  /// aiHi
  ///
  /// In en, this message translates to:
  /// **'Hi, I’m Volt!'**
  String get aiHi;

  /// aiAskIntro
  ///
  /// In en, this message translates to:
  /// **'Ask about your circuit, or have me build one.'**
  String get aiAskIntro;

  /// aiCanSee
  ///
  /// In en, this message translates to:
  /// **'I can see what’s on the canvas and the latest simulation results (press Run first for voltages and currents). Attach a photo of a schematic or hand-drawn diagram and I will build it in VoltSim, listing anything I had to guess.'**
  String get aiCanSee;

  /// aiBuildFromImage
  ///
  /// In en, this message translates to:
  /// **'Build from an image'**
  String get aiBuildFromImage;

  /// aiCopy
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get aiCopy;

  /// aiEdit
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get aiEdit;

  /// aiNoInternet
  ///
  /// In en, this message translates to:
  /// **'No internet connection'**
  String get aiNoInternet;

  /// aiBuildError
  ///
  /// In en, this message translates to:
  /// **'I couldn’t use that circuit, so nothing was changed: {error}'**
  String aiBuildError(String error);

  /// aiDiffAdd
  ///
  /// In en, this message translates to:
  /// **'Add: {items}'**
  String aiDiffAdd(String items);

  /// aiDiffRemove
  ///
  /// In en, this message translates to:
  /// **'Remove: {items}'**
  String aiDiffRemove(String items);

  /// aiDiffMore
  ///
  /// In en, this message translates to:
  /// **'…and {count} more changes'**
  String aiDiffMore(int count);

  /// aiDiffWires
  ///
  /// In en, this message translates to:
  /// **'Wires: {before} → {after}'**
  String aiDiffWires(Object before, Object after);

  /// aiProposedCircuit
  ///
  /// In en, this message translates to:
  /// **'Proposed circuit — {parts} parts, {wires} wires'**
  String aiProposedCircuit(int parts, int wires);

  /// aiProposedChanges
  ///
  /// In en, this message translates to:
  /// **'Proposed changes to your circuit'**
  String get aiProposedChanges;

  /// aiReplacesCanvas
  ///
  /// In en, this message translates to:
  /// **'This replaces what is on the canvas. You can undo it.'**
  String get aiReplacesCanvas;

  /// aiTestRanFixed
  ///
  /// In en, this message translates to:
  /// **'Test-ran in the simulator. Volt found a problem, fixed it, and it now runs cleanly.'**
  String get aiTestRanFixed;

  /// aiTestRanClean
  ///
  /// In en, this message translates to:
  /// **'Test-ran in the simulator: it runs cleanly.'**
  String get aiTestRanClean;

  /// aiSimFound
  ///
  /// In en, this message translates to:
  /// **'The simulator test run found'**
  String get aiSimFound;

  /// aiAssumptions
  ///
  /// In en, this message translates to:
  /// **'Assumptions'**
  String get aiAssumptions;

  /// aiDoubleCheck
  ///
  /// In en, this message translates to:
  /// **'Please double-check'**
  String get aiDoubleCheck;

  /// aiEngineProblem
  ///
  /// In en, this message translates to:
  /// **'VoltSim reported a problem with this circuit: {message}. You can undo it.'**
  String aiEngineProblem(String message);

  /// aiApply
  ///
  /// In en, this message translates to:
  /// **'Apply to canvas'**
  String get aiApply;

  /// aiDismiss
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get aiDismiss;

  /// aiBuilding
  ///
  /// In en, this message translates to:
  /// **'Building in VoltSim…'**
  String get aiBuilding;

  /// aiApplied
  ///
  /// In en, this message translates to:
  /// **'Applied'**
  String get aiApplied;

  /// aiUndo
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get aiUndo;

  /// aiUndone
  ///
  /// In en, this message translates to:
  /// **'Undone'**
  String get aiUndone;

  /// aiDismissed
  ///
  /// In en, this message translates to:
  /// **'Dismissed'**
  String get aiDismissed;

  /// aiBuildItInVoltSim
  ///
  /// In en, this message translates to:
  /// **'Build it in VoltSim'**
  String get aiBuildItInVoltSim;

  /// aiAddImage
  ///
  /// In en, this message translates to:
  /// **'Add a schematic image'**
  String get aiAddImage;

  /// aiAskHint
  ///
  /// In en, this message translates to:
  /// **'Ask Volt'**
  String get aiAskHint;

  /// aiSpeak
  ///
  /// In en, this message translates to:
  /// **'Speak'**
  String get aiSpeak;

  /// aiStop
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get aiStop;

  /// aiSend
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get aiSend;

  /// aiListening
  ///
  /// In en, this message translates to:
  /// **'Listening…'**
  String get aiListening;

  /// aiDeleteChatTitle
  ///
  /// In en, this message translates to:
  /// **'Delete this chat?'**
  String get aiDeleteChatTitle;

  /// aiDeleteChatBody
  ///
  /// In en, this message translates to:
  /// **'“{title}” and all its messages will be removed.'**
  String aiDeleteChatBody(String title);

  /// aiChooseGallery
  ///
  /// In en, this message translates to:
  /// **'Choose from gallery'**
  String get aiChooseGallery;

  /// aiTakePhoto
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get aiTakePhoto;

  /// aiMicPermission
  ///
  /// In en, this message translates to:
  /// **'Allow microphone access to talk to the assistant.'**
  String get aiMicPermission;

  /// aiCouldntHear
  ///
  /// In en, this message translates to:
  /// **'Couldn’t hear that. Please try again.'**
  String get aiCouldntHear;

  /// aiVoiceUnavailable
  ///
  /// In en, this message translates to:
  /// **'Voice input isn’t available. Check microphone and speech recognition permissions.'**
  String get aiVoiceUnavailable;

  /// aiPictureError
  ///
  /// In en, this message translates to:
  /// **'Couldn’t use that picture.'**
  String get aiPictureError;

  /// aiCopied
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get aiCopied;

  /// aiStatusTesting
  ///
  /// In en, this message translates to:
  /// **'Testing the circuit in the simulator…'**
  String get aiStatusTesting;

  /// aiStatusFixing
  ///
  /// In en, this message translates to:
  /// **'Found a problem. Volt is fixing it…'**
  String get aiStatusFixing;

  /// aiStatusTestingFixed
  ///
  /// In en, this message translates to:
  /// **'Testing the fixed circuit…'**
  String get aiStatusTestingFixed;

  /// aiThanksGood
  ///
  /// In en, this message translates to:
  /// **'Thanks for the feedback!'**
  String get aiThanksGood;

  /// aiThanksBad
  ///
  /// In en, this message translates to:
  /// **'Thanks, that helps Volt improve.'**
  String get aiThanksBad;

  /// aiGoodAnswer
  ///
  /// In en, this message translates to:
  /// **'Good answer'**
  String get aiGoodAnswer;

  /// aiBadAnswer
  ///
  /// In en, this message translates to:
  /// **'Bad answer'**
  String get aiBadAnswer;

  /// aiLoadError
  ///
  /// In en, this message translates to:
  /// **'Something went wrong while loading the circuit.'**
  String get aiLoadError;

  /// aiThinking
  ///
  /// In en, this message translates to:
  /// **'Volt is thinking…'**
  String get aiThinking;

  /// aiStopped
  ///
  /// In en, this message translates to:
  /// **'Stopped.'**
  String get aiStopped;

  /// aiNoSavedChats
  ///
  /// In en, this message translates to:
  /// **'No saved chats yet.'**
  String get aiNoSavedChats;

  /// aiDeleteChatTooltip
  ///
  /// In en, this message translates to:
  /// **'Delete chat'**
  String get aiDeleteChatTooltip;

  /// commonDelete
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get commonDelete;

  /// aiAgoNow
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get aiAgoNow;

  /// aiAgoMin
  ///
  /// In en, this message translates to:
  /// **'{n} min ago'**
  String aiAgoMin(int n);

  /// aiAgoHours
  ///
  /// In en, this message translates to:
  /// **'{n} h ago'**
  String aiAgoHours(int n);

  /// aiAgoDays
  ///
  /// In en, this message translates to:
  /// **'{n} d ago'**
  String aiAgoDays(int n);

  /// lessonAnswerToMove
  ///
  /// In en, this message translates to:
  /// **'Answer this one to move on.'**
  String get lessonAnswerToMove;

  /// lessonOutOfHeartsTitle
  ///
  /// In en, this message translates to:
  /// **'Out of hearts'**
  String get lessonOutOfHeartsTitle;

  /// lessonOutOfHeartsBody
  ///
  /// In en, this message translates to:
  /// **'You ran out of hearts. Start the lesson again?'**
  String get lessonOutOfHeartsBody;

  /// lessonLeave
  ///
  /// In en, this message translates to:
  /// **'Leave'**
  String get lessonLeave;

  /// lessonTryAgain
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get lessonTryAgain;

  /// lessonNotPassedTitle
  ///
  /// In en, this message translates to:
  /// **'Not passed yet'**
  String get lessonNotPassedTitle;

  /// lessonNotPassedBody
  ///
  /// In en, this message translates to:
  /// **'You scored {percent} out of 100. You need {passMark} to pass, and the next module stays locked until you do. Review the module and try again.'**
  String lessonNotPassedBody(int percent, int passMark);

  /// lessonQuitTitle
  ///
  /// In en, this message translates to:
  /// **'Quit lesson?'**
  String get lessonQuitTitle;

  /// lessonQuitBody
  ///
  /// In en, this message translates to:
  /// **'Your progress in this lesson will be lost.'**
  String get lessonQuitBody;

  /// lessonKeepGoing
  ///
  /// In en, this message translates to:
  /// **'Keep going'**
  String get lessonKeepGoing;

  /// lessonQuit
  ///
  /// In en, this message translates to:
  /// **'Quit'**
  String get lessonQuit;

  /// lessonCloseTooltip
  ///
  /// In en, this message translates to:
  /// **'Close lesson'**
  String get lessonCloseTooltip;

  /// lessonSaveErrPrevious
  ///
  /// In en, this message translates to:
  /// **'Finish the earlier lessons in this course first, then replay this one to earn its XP.'**
  String get lessonSaveErrPrevious;

  /// lessonSaveErrAssessment
  ///
  /// In en, this message translates to:
  /// **'Your pass couldn’t be recorded. Check your connection and take the assessment again.'**
  String get lessonSaveErrAssessment;

  /// lessonSaveErrUnpublished
  ///
  /// In en, this message translates to:
  /// **'This lesson is not published yet, so it earns no XP.'**
  String get lessonSaveErrUnpublished;

  /// lessonSaveErrOffline
  ///
  /// In en, this message translates to:
  /// **'No connection. Replay the lesson when you are online to save it.'**
  String get lessonSaveErrOffline;

  /// lessonSaveErrGeneric
  ///
  /// In en, this message translates to:
  /// **'We couldn’t save your progress. Replay the lesson to try again.'**
  String get lessonSaveErrGeneric;

  /// lessonAsk
  ///
  /// In en, this message translates to:
  /// **'Ask'**
  String get lessonAsk;

  /// lessonAskInCommunity
  ///
  /// In en, this message translates to:
  /// **'Ask in Community'**
  String get lessonAskInCommunity;

  /// lessonHint
  ///
  /// In en, this message translates to:
  /// **'Hint'**
  String get lessonHint;

  /// lessonSelectAllCorrect
  ///
  /// In en, this message translates to:
  /// **'Select all correct answers.'**
  String get lessonSelectAllCorrect;

  /// lessonSubmitCircuit
  ///
  /// In en, this message translates to:
  /// **'Submit circuit'**
  String get lessonSubmitCircuit;

  /// lessonCircuitMust
  ///
  /// In en, this message translates to:
  /// **'YOUR CIRCUIT MUST'**
  String get lessonCircuitMust;

  /// lessonBuildInVoltSim
  ///
  /// In en, this message translates to:
  /// **'BUILD IN VOLTSIM'**
  String get lessonBuildInVoltSim;

  /// lessonEditCircuit
  ///
  /// In en, this message translates to:
  /// **'EDIT CIRCUIT ({count} parts submitted)'**
  String lessonEditCircuit(int count);

  /// lessonFormula
  ///
  /// In en, this message translates to:
  /// **'FORMULA'**
  String get lessonFormula;

  /// lessonToolkitSoFar
  ///
  /// In en, this message translates to:
  /// **'Your toolkit so far'**
  String get lessonToolkitSoFar;

  /// lessonUpNext
  ///
  /// In en, this message translates to:
  /// **'UP NEXT'**
  String get lessonUpNext;

  /// lessonContinue
  ///
  /// In en, this message translates to:
  /// **'CONTINUE'**
  String get lessonContinue;

  /// lessonCheck
  ///
  /// In en, this message translates to:
  /// **'CHECK'**
  String get lessonCheck;

  /// lessonResetAnswer
  ///
  /// In en, this message translates to:
  /// **'Reset answer'**
  String get lessonResetAnswer;

  /// lessonDeleteLast
  ///
  /// In en, this message translates to:
  /// **'Delete last'**
  String get lessonDeleteLast;

  /// lessonPraise1
  ///
  /// In en, this message translates to:
  /// **'Great work!'**
  String get lessonPraise1;

  /// lessonPraise2
  ///
  /// In en, this message translates to:
  /// **'Nice one!'**
  String get lessonPraise2;

  /// lessonPraise3
  ///
  /// In en, this message translates to:
  /// **'Correct!'**
  String get lessonPraise3;

  /// lessonPraise4
  ///
  /// In en, this message translates to:
  /// **'Spot on!'**
  String get lessonPraise4;

  /// lessonNotQuite
  ///
  /// In en, this message translates to:
  /// **'Not quite'**
  String get lessonNotQuite;

  /// lessonNotMet
  ///
  /// In en, this message translates to:
  /// **'Not met: '**
  String get lessonNotMet;

  /// lessonCorrectAnswer
  ///
  /// In en, this message translates to:
  /// **'Correct answer: '**
  String get lessonCorrectAnswer;

  /// lessonNotSureWhy
  ///
  /// In en, this message translates to:
  /// **'Not sure why? '**
  String get lessonNotSureWhy;

  /// lessonCheckWhy
  ///
  /// In en, this message translates to:
  /// **'Check why…'**
  String get lessonCheckWhy;

  /// commonRetry
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get commonRetry;

  /// labTitle
  ///
  /// In en, this message translates to:
  /// **'Circuit lab'**
  String get labTitle;

  /// labLoadError
  ///
  /// In en, this message translates to:
  /// **'Couldn’t load your circuits.'**
  String get labLoadError;

  /// labSimTitle
  ///
  /// In en, this message translates to:
  /// **'Circuit simulator'**
  String get labSimTitle;

  /// labSimSubtitle
  ///
  /// In en, this message translates to:
  /// **'New circuit · build, test and explore'**
  String get labSimSubtitle;

  /// labRemoveTitle
  ///
  /// In en, this message translates to:
  /// **'Remove “{name}”?'**
  String labRemoveTitle(String name);

  /// labRemoveBody
  ///
  /// In en, this message translates to:
  /// **'This only removes it from this list. A file you saved stays where you put it.'**
  String get labRemoveBody;

  /// labRemove
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get labRemove;

  /// labRemoveFromList
  ///
  /// In en, this message translates to:
  /// **'Remove from list'**
  String get labRemoveFromList;

  /// leaderboardTitle
  ///
  /// In en, this message translates to:
  /// **'Leaderboard'**
  String get leaderboardTitle;

  /// leaderboardEmpty
  ///
  /// In en, this message translates to:
  /// **'Nobody in this league yet.'**
  String get leaderboardEmpty;

  /// leaderboardFindMe
  ///
  /// In en, this message translates to:
  /// **'Find me'**
  String get leaderboardFindMe;

  /// leaderboardXp
  ///
  /// In en, this message translates to:
  /// **'{xp} XP'**
  String leaderboardXp(Object xp);

  /// leaderboardLeagues
  ///
  /// In en, this message translates to:
  /// **'Leagues'**
  String get leaderboardLeagues;

  /// leaderboardWorldwide
  ///
  /// In en, this message translates to:
  /// **'Worldwide'**
  String get leaderboardWorldwide;

  /// leaderboardAroundYou
  ///
  /// In en, this message translates to:
  /// **'AROUND YOU'**
  String get leaderboardAroundYou;

  /// leaderboardYouAre
  ///
  /// In en, this message translates to:
  /// **'YOU ARE #{rank}'**
  String leaderboardYouAre(Object rank);

  /// leaderboardTopLeague
  ///
  /// In en, this message translates to:
  /// **'You are in the top league'**
  String get leaderboardTopLeague;

  /// leaderboardXpTo
  ///
  /// In en, this message translates to:
  /// **'{xp} XP to {league}'**
  String leaderboardXpTo(Object xp, String league);

  /// leaderboardYou
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get leaderboardYou;

  /// pathComingSoon
  ///
  /// In en, this message translates to:
  /// **'{title} is coming soon'**
  String pathComingSoon(String title);

  /// pathOpenError
  ///
  /// In en, this message translates to:
  /// **'Couldn’t open the lesson. Try again.'**
  String get pathOpenError;

  /// notifIntro
  ///
  /// In en, this message translates to:
  /// **'Stay connected with your learning journey.'**
  String get notifIntro;

  /// notifRoutine
  ///
  /// In en, this message translates to:
  /// **'YOUR LEARNING ROUTINE'**
  String get notifRoutine;

  /// notifDailyReminder
  ///
  /// In en, this message translates to:
  /// **'Daily reminder'**
  String get notifDailyReminder;

  /// notifDailyReminderSub
  ///
  /// In en, this message translates to:
  /// **'A friendly nudge to keep learning and maintain your streak.'**
  String get notifDailyReminderSub;

  /// notifReminderTime
  ///
  /// In en, this message translates to:
  /// **'Reminder time'**
  String get notifReminderTime;

  /// notifUpdates
  ///
  /// In en, this message translates to:
  /// **'UPDATES FROM VOLT'**
  String get notifUpdates;

  /// notifMessages
  ///
  /// In en, this message translates to:
  /// **'Messages from Volt'**
  String get notifMessages;

  /// notifMessagesSub
  ///
  /// In en, this message translates to:
  /// **'Announcements and personal updates, even when the app is closed.'**
  String get notifMessagesSub;

  /// notifInbox
  ///
  /// In en, this message translates to:
  /// **'YOUR INBOX'**
  String get notifInbox;

  /// notifEmptyTitle
  ///
  /// In en, this message translates to:
  /// **'Nothing here yet'**
  String get notifEmptyTitle;

  /// notifEmptySub
  ///
  /// In en, this message translates to:
  /// **'Updates and encouragement from Volt will appear here.'**
  String get notifEmptySub;

  /// notifBlocked
  ///
  /// In en, this message translates to:
  /// **'Notifications are blocked. Allow them for Volt in your phone settings.'**
  String get notifBlocked;

  /// notifNotEnabled
  ///
  /// In en, this message translates to:
  /// **'Push notifications were not enabled. Allow notifications for Volt in your phone settings and try again.'**
  String get notifNotEnabled;

  /// deleteWarning
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes your account. It cannot be undone.'**
  String get deleteWarning;

  /// deleteWhatErased
  ///
  /// In en, this message translates to:
  /// **'What will be erased'**
  String get deleteWhatErased;

  /// deleteErased1
  ///
  /// In en, this message translates to:
  /// **'Your profile, XP, streak, level, badges and league'**
  String get deleteErased1;

  /// deleteErased2
  ///
  /// In en, this message translates to:
  /// **'Lesson progress and assessment attempts'**
  String get deleteErased2;

  /// deleteErased3
  ///
  /// In en, this message translates to:
  /// **'Saved circuits and AI assistant chats'**
  String get deleteErased3;

  /// deleteErased4
  ///
  /// In en, this message translates to:
  /// **'Your community posts, comments, votes and uploaded files'**
  String get deleteErased4;

  /// deleteErased5
  ///
  /// In en, this message translates to:
  /// **'Your sign-in, so you can no longer log in with this email'**
  String get deleteErased5;

  /// deleteTypeConfirm
  ///
  /// In en, this message translates to:
  /// **'Type DELETE to confirm'**
  String get deleteTypeConfirm;

  /// deleteButton
  ///
  /// In en, this message translates to:
  /// **'Delete my account permanently'**
  String get deleteButton;

  /// deleteReadPrivacy
  ///
  /// In en, this message translates to:
  /// **'Read the Privacy Policy'**
  String get deleteReadPrivacy;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
    'de',
    'en',
    'es',
    'fr',
    'ja',
    'pt',
  ].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'de':
      return AppLocalizationsDe();
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'fr':
      return AppLocalizationsFr();
    case 'ja':
      return AppLocalizationsJa();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
