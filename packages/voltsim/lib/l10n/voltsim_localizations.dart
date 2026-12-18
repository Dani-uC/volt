import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'voltsim_localizations_de.dart';
import 'voltsim_localizations_en.dart';
import 'voltsim_localizations_es.dart';
import 'voltsim_localizations_fr.dart';
import 'voltsim_localizations_ja.dart';
import 'voltsim_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of VoltSimLocalizations
/// returned by `VoltSimLocalizations.of(context)`.
///
/// Applications need to include `VoltSimLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/voltsim_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: VoltSimLocalizations.localizationsDelegates,
///   supportedLocales: VoltSimLocalizations.supportedLocales,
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
/// be consistent with the languages listed in the VoltSimLocalizations.supportedLocales
/// property.
abstract class VoltSimLocalizations {
  VoltSimLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static VoltSimLocalizations of(BuildContext context) {
    return Localizations.of<VoltSimLocalizations>(
      context,
      VoltSimLocalizations,
    )!;
  }

  static const LocalizationsDelegate<VoltSimLocalizations> delegate =
      _VoltSimLocalizationsDelegate();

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

  /// aiAddImage
  ///
  /// In en, this message translates to:
  /// **'Add a schematic image'**
  String get aiAddImage;

  /// aiAgoDays
  ///
  /// In en, this message translates to:
  /// **'{n} d ago'**
  String aiAgoDays(int n);

  /// aiAgoHours
  ///
  /// In en, this message translates to:
  /// **'{n} h ago'**
  String aiAgoHours(int n);

  /// aiAgoMin
  ///
  /// In en, this message translates to:
  /// **'{n} min ago'**
  String aiAgoMin(int n);

  /// aiAgoNow
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get aiAgoNow;

  /// aiApplied
  ///
  /// In en, this message translates to:
  /// **'Applied'**
  String get aiApplied;

  /// aiApply
  ///
  /// In en, this message translates to:
  /// **'Apply to canvas'**
  String get aiApply;

  /// aiAskHint
  ///
  /// In en, this message translates to:
  /// **'Ask Volt'**
  String get aiAskHint;

  /// aiAskIntro
  ///
  /// In en, this message translates to:
  /// **'Ask about your circuit, or have me build one.'**
  String get aiAskIntro;

  /// aiAssumptions
  ///
  /// In en, this message translates to:
  /// **'Assumptions'**
  String get aiAssumptions;

  /// aiBadAnswer
  ///
  /// In en, this message translates to:
  /// **'Bad answer'**
  String get aiBadAnswer;

  /// aiBuildError
  ///
  /// In en, this message translates to:
  /// **'I couldn’t use that circuit, so nothing was changed: {error}'**
  String aiBuildError(String error);

  /// aiBuildFromImage
  ///
  /// In en, this message translates to:
  /// **'Build from an image'**
  String get aiBuildFromImage;

  /// aiBuildItInVoltSim
  ///
  /// In en, this message translates to:
  /// **'Build it in VoltSim'**
  String get aiBuildItInVoltSim;

  /// aiBuilding
  ///
  /// In en, this message translates to:
  /// **'Building in VoltSim…'**
  String get aiBuilding;

  /// aiCanSee
  ///
  /// In en, this message translates to:
  /// **'I can see what’s on the canvas and the latest simulation results (press Run first for voltages and currents). Attach a photo of a schematic or hand-drawn diagram and I will build it in VoltSim, listing anything I had to guess.'**
  String get aiCanSee;

  /// aiChooseGallery
  ///
  /// In en, this message translates to:
  /// **'Choose from gallery'**
  String get aiChooseGallery;

  /// aiCopied
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get aiCopied;

  /// aiCopy
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get aiCopy;

  /// aiCouldntHear
  ///
  /// In en, this message translates to:
  /// **'Couldn’t hear that. Please try again.'**
  String get aiCouldntHear;

  /// aiDeleteChatBody
  ///
  /// In en, this message translates to:
  /// **'“{title}” and all its messages will be removed.'**
  String aiDeleteChatBody(String title);

  /// aiDeleteChatTitle
  ///
  /// In en, this message translates to:
  /// **'Delete this chat?'**
  String get aiDeleteChatTitle;

  /// aiDeleteChatTooltip
  ///
  /// In en, this message translates to:
  /// **'Delete chat'**
  String get aiDeleteChatTooltip;

  /// aiDiffAdd
  ///
  /// In en, this message translates to:
  /// **'Add: {items}'**
  String aiDiffAdd(String items);

  /// aiDiffMore
  ///
  /// In en, this message translates to:
  /// **'…and {count} more changes'**
  String aiDiffMore(int count);

  /// aiDiffRemove
  ///
  /// In en, this message translates to:
  /// **'Remove: {items}'**
  String aiDiffRemove(String items);

  /// aiDiffWires
  ///
  /// In en, this message translates to:
  /// **'Wires: {before} → {after}'**
  String aiDiffWires(Object before, Object after);

  /// aiDismiss
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get aiDismiss;

  /// aiDismissed
  ///
  /// In en, this message translates to:
  /// **'Dismissed'**
  String get aiDismissed;

  /// aiDoubleCheck
  ///
  /// In en, this message translates to:
  /// **'Please double-check'**
  String get aiDoubleCheck;

  /// aiEdit
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get aiEdit;

  /// aiEngineProblem
  ///
  /// In en, this message translates to:
  /// **'VoltSim reported a problem with this circuit: {message}. You can undo it.'**
  String aiEngineProblem(String message);

  /// aiGoodAnswer
  ///
  /// In en, this message translates to:
  /// **'Good answer'**
  String get aiGoodAnswer;

  /// aiHeaderAnalog
  ///
  /// In en, this message translates to:
  /// **'Your VoltSim AI · Analog'**
  String get aiHeaderAnalog;

  /// aiHeaderDigital
  ///
  /// In en, this message translates to:
  /// **'Your VoltSim AI · Digital'**
  String get aiHeaderDigital;

  /// aiHi
  ///
  /// In en, this message translates to:
  /// **'Hi, I’m Volt!'**
  String get aiHi;

  /// aiListening
  ///
  /// In en, this message translates to:
  /// **'Listening…'**
  String get aiListening;

  /// aiLoadError
  ///
  /// In en, this message translates to:
  /// **'Something went wrong while loading the circuit.'**
  String get aiLoadError;

  /// aiMicPermission
  ///
  /// In en, this message translates to:
  /// **'Allow microphone access to talk to the assistant.'**
  String get aiMicPermission;

  /// aiNewChat
  ///
  /// In en, this message translates to:
  /// **'New chat'**
  String get aiNewChat;

  /// aiNoInternet
  ///
  /// In en, this message translates to:
  /// **'No internet connection'**
  String get aiNoInternet;

  /// aiNoSavedChats
  ///
  /// In en, this message translates to:
  /// **'No saved chats yet.'**
  String get aiNoSavedChats;

  /// aiOfflineError
  ///
  /// In en, this message translates to:
  /// **'No internet connection. Check your network and try again.'**
  String get aiOfflineError;

  /// aiPastChats
  ///
  /// In en, this message translates to:
  /// **'Past chats'**
  String get aiPastChats;

  /// aiPictureError
  ///
  /// In en, this message translates to:
  /// **'Couldn’t use that picture.'**
  String get aiPictureError;

  /// aiProposedChanges
  ///
  /// In en, this message translates to:
  /// **'Proposed changes to your circuit'**
  String get aiProposedChanges;

  /// aiProposedCircuit
  ///
  /// In en, this message translates to:
  /// **'Proposed circuit — {parts} parts, {wires} wires'**
  String aiProposedCircuit(int parts, int wires);

  /// aiReplacesCanvas
  ///
  /// In en, this message translates to:
  /// **'This replaces what is on the canvas. You can undo it.'**
  String get aiReplacesCanvas;

  /// aiSend
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get aiSend;

  /// aiSignInRequired
  ///
  /// In en, this message translates to:
  /// **'Sign in to use the AI assistant.'**
  String get aiSignInRequired;

  /// aiSimFound
  ///
  /// In en, this message translates to:
  /// **'The simulator test run found'**
  String get aiSimFound;

  /// aiSpeak
  ///
  /// In en, this message translates to:
  /// **'Speak'**
  String get aiSpeak;

  /// aiStatusFixing
  ///
  /// In en, this message translates to:
  /// **'Found a problem. Volt is fixing it…'**
  String get aiStatusFixing;

  /// aiStatusTesting
  ///
  /// In en, this message translates to:
  /// **'Testing the circuit in the simulator…'**
  String get aiStatusTesting;

  /// aiStatusTestingFixed
  ///
  /// In en, this message translates to:
  /// **'Testing the fixed circuit…'**
  String get aiStatusTestingFixed;

  /// aiStop
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get aiStop;

  /// aiStopped
  ///
  /// In en, this message translates to:
  /// **'Stopped.'**
  String get aiStopped;

  /// aiSuggestCounter
  ///
  /// In en, this message translates to:
  /// **'Build a 2-bit binary counter'**
  String get aiSuggestCounter;

  /// aiSuggestExplain
  ///
  /// In en, this message translates to:
  /// **'Explain my circuit'**
  String get aiSuggestExplain;

  /// aiSuggestExplainDigital
  ///
  /// In en, this message translates to:
  /// **'Explain what my circuit does'**
  String get aiSuggestExplainDigital;

  /// aiSuggestHalfAdder
  ///
  /// In en, this message translates to:
  /// **'Build a half adder with two toggle switches and LEDs'**
  String get aiSuggestHalfAdder;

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

  /// aiSuggestWhyNot
  ///
  /// In en, this message translates to:
  /// **'Why isn’t my circuit working?'**
  String get aiSuggestWhyNot;

  /// aiTakePhoto
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get aiTakePhoto;

  /// aiTestRanClean
  ///
  /// In en, this message translates to:
  /// **'Test-ran in the simulator: it runs cleanly.'**
  String get aiTestRanClean;

  /// aiTestRanFixed
  ///
  /// In en, this message translates to:
  /// **'Test-ran in the simulator. Volt found a problem, fixed it, and it now runs cleanly.'**
  String get aiTestRanFixed;

  /// aiThanksBad
  ///
  /// In en, this message translates to:
  /// **'Thanks, that helps Volt improve.'**
  String get aiThanksBad;

  /// aiThanksGood
  ///
  /// In en, this message translates to:
  /// **'Thanks for the feedback!'**
  String get aiThanksGood;

  /// aiThinking
  ///
  /// In en, this message translates to:
  /// **'Volt is thinking…'**
  String get aiThinking;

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

  /// aiVoiceUnavailable
  ///
  /// In en, this message translates to:
  /// **'Voice input isn’t available. Check microphone and speech recognition permissions.'**
  String get aiVoiceUnavailable;

  /// commonCancel
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// commonClose
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get commonClose;

  /// commonDelete
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get commonDelete;

  /// commonDone
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get commonDone;

  /// commonRetry
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get commonRetry;

  /// commonTryAgain
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get commonTryAgain;
}

class _VoltSimLocalizationsDelegate
    extends LocalizationsDelegate<VoltSimLocalizations> {
  const _VoltSimLocalizationsDelegate();

  @override
  Future<VoltSimLocalizations> load(Locale locale) {
    return SynchronousFuture<VoltSimLocalizations>(
      lookupVoltSimLocalizations(locale),
    );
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
  bool shouldReload(_VoltSimLocalizationsDelegate old) => false;
}

VoltSimLocalizations lookupVoltSimLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'de':
      return VoltSimLocalizationsDe();
    case 'en':
      return VoltSimLocalizationsEn();
    case 'es':
      return VoltSimLocalizationsEs();
    case 'fr':
      return VoltSimLocalizationsFr();
    case 'ja':
      return VoltSimLocalizationsJa();
    case 'pt':
      return VoltSimLocalizationsPt();
  }

  throw FlutterError(
    'VoltSimLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
