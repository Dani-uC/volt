// VoltSim for desktop (Linux, Windows).
//
// This app is a thin shell. The simulator, the AI assistant and the
// circuit files all come from the shared `voltsim` package, the same code
// the phone app runs, so a fix there ships to both.
//
//   flutter run   -d linux   (from apps/voltsim_desktop)
//   flutter build linux --release
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:voltsim/host/voltsim_host.dart';
import 'package:voltsim/l10n/voltsim_localizations.dart';
import 'package:voltsim/voltSim/simulator_shell.dart';

import 'account/account_store.dart';
import 'account/login_screen.dart';
import 'config.dart';

final AccountStore account = AccountStore();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
      // Desktop: no past-chats list, no community sharing, no Plus screen.
      features: const VoltSimFeatures(pastChats: false),
      accountLabel: () => account.email,
      onAccount: _confirmSignOut,
    ),
  );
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
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF35D6B0),
          brightness: Brightness.dark,
        ),
      ),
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
            ? const SimulatorShell()
            : LoginScreen(account: account),
      ),
    );
  }
}
