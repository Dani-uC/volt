// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'voltsim_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class VoltSimLocalizationsEn extends VoltSimLocalizations {
  VoltSimLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get aiAddImage => 'Add a schematic image';

  @override
  String aiAgoDays(int n) {
    return '$n d ago';
  }

  @override
  String aiAgoHours(int n) {
    return '$n h ago';
  }

  @override
  String aiAgoMin(int n) {
    return '$n min ago';
  }

  @override
  String get aiAgoNow => 'just now';

  @override
  String get aiApplied => 'Applied';

  @override
  String get aiApply => 'Apply to canvas';

  @override
  String get aiAskHint => 'Ask Volt';

  @override
  String get aiAskIntro => 'Ask about your circuit, or have me build one.';

  @override
  String get aiAssumptions => 'Assumptions';

  @override
  String get aiBadAnswer => 'Bad answer';

  @override
  String aiBuildError(String error) {
    return 'I couldn’t use that circuit, so nothing was changed: $error';
  }

  @override
  String get aiBuildFromImage => 'Build from an image';

  @override
  String get aiBuildItInVoltSim => 'Build it in VoltSim';

  @override
  String get aiBuilding => 'Building in VoltSim…';

  @override
  String get aiCanSee =>
      'I can see what’s on the canvas and the latest simulation results (press Run first for voltages and currents). Attach a photo of a schematic or hand-drawn diagram and I will build it in VoltSim, listing anything I had to guess.';

  @override
  String get aiChooseGallery => 'Choose from gallery';

  @override
  String get aiCopied => 'Copied';

  @override
  String get aiCopy => 'Copy';

  @override
  String get aiCouldntHear => 'Couldn’t hear that. Please try again.';

  @override
  String aiDeleteChatBody(String title) {
    return '“$title” and all its messages will be removed.';
  }

  @override
  String get aiDeleteChatTitle => 'Delete this chat?';

  @override
  String get aiDeleteChatTooltip => 'Delete chat';

  @override
  String aiDiffAdd(String items) {
    return 'Add: $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…and $count more changes';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Remove: $items';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Wires: $before → $after';
  }

  @override
  String get aiDismiss => 'Dismiss';

  @override
  String get aiDismissed => 'Dismissed';

  @override
  String get aiDoubleCheck => 'Please double-check';

  @override
  String get aiEdit => 'Edit';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSim reported a problem with this circuit: $message. You can undo it.';
  }

  @override
  String get aiGoodAnswer => 'Good answer';

  @override
  String get aiHeaderAnalog => 'Your VoltSim AI · Analog';

  @override
  String get aiHeaderDigital => 'Your VoltSim AI · Digital';

  @override
  String get aiHi => 'Hi, I’m Volt!';

  @override
  String get aiListening => 'Listening…';

  @override
  String get aiLoadError => 'Something went wrong while loading the circuit.';

  @override
  String get aiMicPermission =>
      'Allow microphone access to talk to the assistant.';

  @override
  String get aiNewChat => 'New chat';

  @override
  String get aiNoInternet => 'No internet connection';

  @override
  String get aiNoSavedChats => 'No saved chats yet.';

  @override
  String get aiOfflineError =>
      'No internet connection. Check your network and try again.';

  @override
  String get aiPastChats => 'Past chats';

  @override
  String get aiPictureError => 'Couldn’t use that picture.';

  @override
  String get aiProposedChanges => 'Proposed changes to your circuit';

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Proposed circuit — $parts parts, $wires wires';
  }

  @override
  String get aiReplacesCanvas =>
      'This replaces what is on the canvas. You can undo it.';

  @override
  String get aiSend => 'Send';

  @override
  String get aiSignInRequired => 'Sign in to use the AI assistant.';

  @override
  String get aiSimFound => 'The simulator test run found';

  @override
  String get aiSpeak => 'Speak';

  @override
  String get aiStatusFixing => 'Found a problem. Volt is fixing it…';

  @override
  String get aiStatusTesting => 'Testing the circuit in the simulator…';

  @override
  String get aiStatusTestingFixed => 'Testing the fixed circuit…';

  @override
  String get aiStop => 'Stop';

  @override
  String get aiStopped => 'Stopped.';

  @override
  String get aiSuggestCounter => 'Build a 2-bit binary counter';

  @override
  String get aiSuggestExplain => 'Explain my circuit';

  @override
  String get aiSuggestExplainDigital => 'Explain what my circuit does';

  @override
  String get aiSuggestHalfAdder =>
      'Build a half adder with two toggle switches and LEDs';

  @override
  String get aiSuggestLed9v => 'Build an LED circuit powered from 9 V';

  @override
  String get aiSuggestRcFilter => 'Build a 1 kHz RC low-pass filter';

  @override
  String get aiSuggestWhyNot => 'Why isn’t my circuit working?';

  @override
  String get aiTakePhoto => 'Take a photo';

  @override
  String get aiTestRanClean => 'Test-ran in the simulator: it runs cleanly.';

  @override
  String get aiTestRanFixed =>
      'Test-ran in the simulator. Volt found a problem, fixed it, and it now runs cleanly.';

  @override
  String get aiThanksBad => 'Thanks, that helps Volt improve.';

  @override
  String get aiThanksGood => 'Thanks for the feedback!';

  @override
  String get aiThinking => 'Volt is thinking…';

  @override
  String get aiUndo => 'Undo';

  @override
  String get aiUndone => 'Undone';

  @override
  String get aiVoiceUnavailable =>
      'Voice input isn’t available. Check microphone and speech recognition permissions.';

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonClose => 'Close';

  @override
  String get commonDelete => 'Delete';

  @override
  String get commonDone => 'Done';

  @override
  String get commonRetry => 'Retry';

  @override
  String get commonTryAgain => 'Try again';
}
