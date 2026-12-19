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

abstract class VoltSimLocalizations {
  VoltSimLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static VoltSimLocalizations of(BuildContext context) {
    return Localizations.of<VoltSimLocalizations>(context, VoltSimLocalizations)!;
  }

  static const LocalizationsDelegate<VoltSimLocalizations> delegate =
      _VoltSimLocalizationsDelegate();

  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  static const List<Locale> supportedLocales = <Locale>[
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('ja'),
    Locale('pt'),
  ];

  /// aiAddImage
  String get aiAddImage;

  /// aiAgoDays
  String aiAgoDays(int n);

  /// aiAgoHours
  String aiAgoHours(int n);

  /// aiAgoMin
  String aiAgoMin(int n);

  /// aiAgoNow
  String get aiAgoNow;

  /// aiApplied
  String get aiApplied;

  /// aiApply
  String get aiApply;

  /// aiAskHint
  String get aiAskHint;

  /// aiAskIntro
  String get aiAskIntro;

  /// aiAssumptions
  String get aiAssumptions;

  /// aiBadAnswer
  String get aiBadAnswer;

  /// aiBuildError
  String aiBuildError(String error);

  /// aiBuildFromImage
  String get aiBuildFromImage;

  /// aiBuildItInVoltSim
  String get aiBuildItInVoltSim;

  /// aiBuilding
  String get aiBuilding;

  /// aiCanSee
  String get aiCanSee;

  /// aiChooseGallery
  String get aiChooseGallery;

  /// aiCopied
  String get aiCopied;

  /// aiCopy
  String get aiCopy;

  /// aiCouldntHear
  String get aiCouldntHear;

  /// aiDeleteChatBody
  String aiDeleteChatBody(String title);

  /// aiDeleteChatTitle
  String get aiDeleteChatTitle;

  /// aiDeleteChatTooltip
  String get aiDeleteChatTooltip;

  /// aiDiffAdd
  String aiDiffAdd(String items);

  /// aiDiffMore
  String aiDiffMore(int count);

  /// aiDiffRemove
  String aiDiffRemove(String items);

  /// aiDiffWires
  String aiDiffWires(Object before, Object after);

  /// aiDismiss
  String get aiDismiss;

  /// aiDismissed
  String get aiDismissed;

  /// aiDoubleCheck
  String get aiDoubleCheck;

  /// aiEdit
  String get aiEdit;

  /// aiEngineProblem
  String aiEngineProblem(String message);

  /// aiGoodAnswer
  String get aiGoodAnswer;

  /// aiHeaderAnalog
  String get aiHeaderAnalog;

  /// aiHeaderDigital
  String get aiHeaderDigital;

  /// aiHi
  String get aiHi;

  /// aiListening
  String get aiListening;

  /// aiLoadError
  String get aiLoadError;

  /// aiMicPermission
  String get aiMicPermission;

  /// aiNewChat
  String get aiNewChat;

  /// aiNoInternet
  String get aiNoInternet;

  /// aiNoSavedChats
  String get aiNoSavedChats;

  /// aiOfflineError
  String get aiOfflineError;

  /// aiPastChats
  String get aiPastChats;

  /// aiPictureError
  String get aiPictureError;

  /// aiProposedChanges
  String get aiProposedChanges;

  /// aiProposedCircuit
  String aiProposedCircuit(int parts, int wires);

  /// aiReplacesCanvas
  String get aiReplacesCanvas;

  /// aiSend
  String get aiSend;

  /// aiSignInRequired
  String get aiSignInRequired;

  /// aiSimFound
  String get aiSimFound;

  /// aiSpeak
  String get aiSpeak;

  /// aiStatusFixing
  String get aiStatusFixing;

  /// aiStatusTesting
  String get aiStatusTesting;

  /// aiStatusTestingFixed
  String get aiStatusTestingFixed;

  /// aiStop
  String get aiStop;

  /// aiStopped
  String get aiStopped;

  /// aiSuggestCounter
  String get aiSuggestCounter;

  /// aiSuggestExplain
  String get aiSuggestExplain;

  /// aiSuggestExplainDigital
  String get aiSuggestExplainDigital;

  /// aiSuggestHalfAdder
  String get aiSuggestHalfAdder;

  /// aiSuggestLed9v
  String get aiSuggestLed9v;

  /// aiSuggestRcFilter
  String get aiSuggestRcFilter;

  /// aiSuggestWhyNot
  String get aiSuggestWhyNot;

  /// aiTakePhoto
  String get aiTakePhoto;

  /// aiTestRanClean
  String get aiTestRanClean;

  /// aiTestRanFixed
  String get aiTestRanFixed;

  /// aiThanksBad
  String get aiThanksBad;

  /// aiThanksGood
  String get aiThanksGood;

  /// aiThinking
  String get aiThinking;

  /// aiUndo
  String get aiUndo;

  /// aiUndone
  String get aiUndone;

  /// aiVoiceUnavailable
  String get aiVoiceUnavailable;

  /// commonCancel
  String get commonCancel;

  /// commonClose
  String get commonClose;

  /// commonDelete
  String get commonDelete;

  /// commonDone
  String get commonDone;

  /// commonRetry
  String get commonRetry;

  /// commonTryAgain
  String get commonTryAgain;

}

class _VoltSimLocalizationsDelegate extends LocalizationsDelegate<VoltSimLocalizations> {
  const _VoltSimLocalizationsDelegate();

  @override
  Future<VoltSimLocalizations> load(Locale locale) {
    return SynchronousFuture<VoltSimLocalizations>(lookupVoltSimLocalizations(locale));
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
    'VoltSimLocalizations.delegate failed to load unsupported locale "$locale".',
  );
}
