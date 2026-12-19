import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../voltSim/circuit_model.dart';

/// Everything VoltSim needs from the app that hosts it.
///
/// VoltSim itself is a shared package. The phone app (`volt`) and the
/// desktop app (`voltsim_desktop`) each create one [VoltSimHost] at startup
/// and call [VoltSimHost.install]. VoltSim never imports app code; it only
/// talks to this class. That is what lets both apps share one simulator.
class VoltSimHost {
  const VoltSimHost({
    required this.supabase,
    required this.locale,
    required this.userId,
    this.describeError,
    this.cloudBlockedReason,
    this.aiBlockedReason,
    this.onUpgrade,
    this.shareCircuit,
    this.shareBlockedReason,
    this.accountLabel,
    this.onAccount,
    this.features = const VoltSimFeatures(),
  });

  /// The app's Supabase client (AI calls, AI credits, cloud circuits).
  final SupabaseClient Function() supabase;

  /// Current UI language.
  final Locale Function() locale;

  /// Signed-in user id, or null when signed out. On desktop this still
  /// returns the remembered user while offline.
  final String? Function() userId;

  /// Friendly text for a network/auth error. Optional.
  final String? Function(Object error)? describeError;

  /// A message when cloud saving cannot be used right now (for example a
  /// dev session), or null when it can.
  final String? Function()? cloudBlockedReason;

  /// A message when the AI assistant cannot be used (for example a dev
  /// session), or null when it can.
  final String? Function()? aiBlockedReason;

  /// Opens the app's upgrade / Plus screen. Null hides the upgrade button.
  final Future<void> Function(BuildContext context)? onUpgrade;

  /// Shares a circuit to the community feed (phone app only). Null hides
  /// the "Share to community" button.
  final Future<void> Function(
    BuildContext context, {
    required CircuitBoard board,
    required String name,
    required String simulator,
    Uint8List? picture,
  })?
  shareCircuit;

  /// A message when sharing is not possible right now, else null.
  final String? Function()? shareBlockedReason;

  /// Text for the account entry in the desktop File menu (usually the
  /// email). Null hides the entry.
  final String? Function()? accountLabel;

  /// Opens the account / sign-out dialog (desktop).
  final Future<void> Function(BuildContext context)? onAccount;

  final VoltSimFeatures features;

  static VoltSimHost? _instance;

  /// The installed host. Throws a clear error if the app forgot to install.
  static VoltSimHost get instance {
    final h = _instance;
    if (h == null) {
      throw StateError(
        'VoltSimHost is not installed. Call VoltSimHost.install(...) in main().',
      );
    }
    return h;
  }

  static bool get isInstalled => _instance != null;

  static void install(VoltSimHost host) => _instance = host;
}

/// Switches that differ between phone and desktop.
class VoltSimFeatures {
  const VoltSimFeatures({
    this.pastChats = true,
    this.workbenchChrome = false,
  });

  /// The "past chats" list in the AI assistant.
  final bool pastChats;

  /// Reserved: lets an app force the desktop workbench layout.
  final bool workbenchChrome;
}

/// Short helpers so VoltSim code reads cleanly.
extension VoltSimHostShortcuts on VoltSimHost {
  SupabaseClient get client => supabase();
  String get languageCode => locale().languageCode;
}
