import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';
import 'data/volt_repository.dart';
import 'screens/auth_gate.dart';
import 'screens/onboarding_screen.dart';
import 'l10n/app_localizations.dart';
import 'localization/locale_controller.dart';
import 'theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Paste your values from Supabase (Connect button or Project Settings -> API).
// The anon/publishable key is designed to be public in client apps.
// Never put the service_role / secret key here.
const _supabaseUrl = 'https://pubcsgtmyaechclyybxw.supabase.co';
const _supabaseAnonKey = 'sb_publishable_wjuZBiHtjNl57wstC6yzNA_jYE3vToA';

// Google OAuth Web Client ID used by native Android sign-in.
const googleWebClientId =
    '348244252450-07j6nlcrvrg4s4os7puq3ctfjts682i4.apps.googleusercontent.com';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize native Google Sign-In once on Android.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await GoogleSignIn.instance.initialize(serverClientId: googleWebClientId);
  }

  // The Supabase session is persisted on the device and restored here, so a
  // user stays logged in across launches until they log out themselves.
  await Supabase.initialize(
  url: _supabaseUrl,
  publishableKey: _supabaseAnonKey,
);
  // Same for the offline dev session.
  await DevSession.restore();
  final onboardingSeen = await hasSeenOnboarding();

  runApp(VoltApp(onboardingSeen: onboardingSeen));
}

class VoltApp extends StatefulWidget {
  final bool onboardingSeen;
  const VoltApp({super.key, required this.onboardingSeen});

  @override
  State<VoltApp> createState() => _VoltAppState();
}

class _VoltAppState extends State<VoltApp> {
  @override
  void initState() {
    super.initState();
    localeController.addListener(_localeChanged);
  }

  void _localeChanged() => setState(() {});

  @override
  void dispose() {
    localeController.removeListener(_localeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Volt',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.dark,
      locale: localeController.locale,
      localizationsDelegates: const [AppLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: AuthGate(onboardingSeen: widget.onboardingSeen),
    );
  }
}
