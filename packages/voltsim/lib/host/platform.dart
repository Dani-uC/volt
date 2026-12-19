import 'package:flutter/foundation.dart';

/// True on Windows, Linux and macOS (not web). Desktop gets dialogs and
/// popups where the phone uses bottom sheets, and no camera.
bool get isDesktopPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

/// speech_to_text has no Linux support.
bool get voiceInputSupported =>
    kIsWeb || defaultTargetPlatform != TargetPlatform.linux;

/// True on macOS, where shortcuts use Cmd instead of Ctrl.
bool get isMacPlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// Rewrites "Ctrl+S" style hints for the current platform (Cmd on macOS).
String wbKeys(String text) {
  if (!isMacPlatform) return text;
  return text
      .replaceAll('Ctrl+Alt+', '\u2325\u2318')
      .replaceAll('Ctrl+', '\u2318')
      .replaceAll('Ctrl ', '\u2318');
}
