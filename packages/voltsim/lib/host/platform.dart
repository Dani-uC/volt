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
