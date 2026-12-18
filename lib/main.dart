import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations;
import 'l10n/app_localizations.dart';
import 'package:voltsim/l10n/voltsim_localizations.dart';
import 'voltsim_host_app.dart';
import 'localization/locale_controller.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';
import 'data/volt_repository.dart';
import 'firebase_options.dart';
import 'notifications/notification_service.dart';
import 'screens/auth_gate.dart';
import 'screens/onboarding_screen.dart';
import 'screens/splash_screen.dart';
import 'supabase_config.dart';
import 'theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'notifications/push_notification_service.dart';

// Paste your values from Supabase (Connect button or Project Settings -> API).
// The anon/publishable key is designed to be public in client apps.
// Never put the service_role / secret key here.
const _supabaseUrl = kSupabaseUrl;
const _supabaseAnonKey = kSupabaseAnonKey;

// Google OAuth Web Client ID used by native Android sign-in.
const googleWebClientId =
    '348244252450-07j6nlcrvrg4s4os7puq3ctfjts682i4.apps.googleusercontent.com';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Firebase on Android only. Linux desktop remains independent.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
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
  await localeController.load();
  installVoltSimHost();
  await AppNotifications.instance.init();
  await PushNotificationService.instance.init();
  final onboardingSeen = await hasSeenOnboarding();

  runApp(VoltApp(onboardingSeen: onboardingSeen));
}

class VoltApp extends StatelessWidget {
  final bool onboardingSeen;
  const VoltApp({super.key, required this.onboardingSeen});

  @override
  Widget build(BuildContext context) {
    // Rebuilds the whole app instantly when the language changes.
    return ListenableBuilder(
      listenable: localeController,
      builder: (context, _) => MaterialApp(
        onGenerateTitle: (c) => AppLocalizations.of(c).appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: ThemeMode.dark,
        locale: localeController.locale,
        supportedLocales: kSupportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          VoltSimLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        localeResolutionCallback: (_, __) => localeController.locale,
        home: _Root(onboardingSeen: onboardingSeen),
      ),
    );
  }
}

/// Plays the logo splash once, then hands over to the auth gate.
class _Root extends StatefulWidget {
  const _Root({required this.onboardingSeen});
  final bool onboardingSeen;

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  bool _splash = true;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 400),
    child: _splash
        ? SplashScreen(
            key: const ValueKey('splash'),
            onDone: () => setState(() => _splash = false),
          )
        : AuthGate(
            key: const ValueKey('gate'),
            onboardingSeen: widget.onboardingSeen,
          ),
  );
}
