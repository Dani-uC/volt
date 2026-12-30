// VoltSim for desktop (Linux, Windows, macOS).
//
// This app is a thin shell. The simulator, the AI assistant and the
// circuit files all come from the shared `voltsim` package, the same code
// the phone app runs, so a fix there ships to both.
//
//   flutter run   -d linux   (from apps/voltsim_desktop)
//   flutter build linux --release
import 'dart:convert' show jsonDecode;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:voltsim/host/voltsim_host.dart';
import 'package:voltsim/l10n/voltsim_localizations.dart';
import 'package:voltsim/voltSim/circuit_file_io.dart'
    show readCircuitFileAtPath;
import 'package:voltsim/voltSim/desktop/workbench.dart'
    show voltsimDesktopTheme;
import 'package:voltsim/voltSim/desktop/ic_files.dart' show IcStore;
import 'package:voltsim/pcb/kicad_library_engine.dart' show KicadLibraryEngine;
import 'package:voltsim/voltSim/settings_drawer.dart' show SettingsDrawer;
import 'package:voltsim/voltSim/simulator_shell.dart';
import 'package:voltsim/voltSim/voltsim_screen.dart' show SimulatorMode;

import 'account/account_store.dart';
import 'account/login_screen.dart';
import 'config.dart';
import 'legal/third_party_licenses_screen.dart';

final AccountStore account = AccountStore();

/// A .voltsim file the app was started with (double-click / "Open with").
String? _startupJson;
String? _startupName;
String? _startupPath;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  for (final a in args) {
    final text = await readCircuitFileAtPath(a);
    if (text != null) {
      _startupJson = text;
      _startupName = a.split(RegExp(r'[/\\]')).last;
      _startupPath = a;
      break;
    }
  }
  try {
    // Restores the saved session from disk; needs no internet.
    await Supabase.initialize(
      url: kSupabaseUrl,
      publishableKey: kSupabaseAnonKey,
    );
  } catch (_) {
    // Offline start: AI and cloud saving simply wait for a connection.
  }
  await account.load();

  VoltSimHost.install(
    VoltSimHost(
      supabase: () => Supabase.instance.client,
      locale: _deviceLocale,
      userId: () =>
          _currentUserId() ?? account.userId, // remembered while offline
      describeError: (e) {
        final t = e.toString().toLowerCase();
        return (t.contains('socket') ||
                t.contains('host lookup') ||
                t.contains('timed out') ||
                t.contains('connection'))
            ? 'You are offline. Connect to the internet to use this.'
            : null;
      },
      // Desktop: no community sharing and no Plus screen. Past chats stay,
      // shown as a dialog instead of the phone's bottom drawer.
      features: const VoltSimFeatures(workbenchChrome: true),
      accountLabel: () => account.email,
      onAccount: _confirmSignOut,
    ),
  );
  // Custom ICs must be known before any circuit that uses them is opened.
  await IcStore.loadAll();
  KicadLibraryEngine.instance.ensureRegistered();
  SettingsDrawer.onOpenThirdPartyLicenses = ThirdPartyLicensesScreen.open;
  runApp(const VoltSimDesktopApp());
}

String? _currentUserId() {
  try {
    return Supabase.instance.client.auth.currentUser?.id;
  } catch (_) {
    return null;
  }
}

Locale _deviceLocale() {
  final device = PlatformDispatcher.instance.locale;
  for (final l in VoltSimLocalizations.supportedLocales) {
    if (l.languageCode == device.languageCode) return l;
  }
  return const Locale('en');
}

Future<void> _confirmSignOut(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Sign out?'),
      content: Text(
        'Signed in as ${account.email ?? 'your account'}. You will need '
        'internet to sign in again.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Sign out'),
        ),
      ],
    ),
  );
  if (ok == true) await account.signOut();
}

class VoltSimDesktopApp extends StatelessWidget {
  const VoltSimDesktopApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'VoltSim',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: voltsimDesktopTheme(),
      darkTheme: voltsimDesktopTheme(),
      locale: _deviceLocale(),
      supportedLocales: VoltSimLocalizations.supportedLocales,
      localizationsDelegates: const [
        VoltSimLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: ListenableBuilder(
        listenable: account,
        builder: (context, _) => account.hasAccount
            ? SimulatorShell(
                initialMode: _startupMode(),
                initialCircuitJson: _startupJson,
                initialCircuitName: _startupName,
                initialPath: _startupPath,
              )
            : LoginScreen(account: account),
      ),
    );
  }
}

SimulatorMode _startupMode() {
  final text = _startupJson;
  if (text == null) return SimulatorMode.analog;
  try {
    final d = jsonDecode(text);
    if (d is Map && d['simulator'] == 'digital') return SimulatorMode.digital;
    if (d is Map && d['simulator'] == 'circuit') return SimulatorMode.circuit;
  } catch (_) {}
  return SimulatorMode.analog;
}
