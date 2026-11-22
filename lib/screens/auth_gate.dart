import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/volt_repository.dart';
import 'auth_screen.dart';
import 'home_shell.dart';
import 'onboarding_screen.dart';

/// Decides what to show:
///  - signed in                      -> HomeShell
///  - signed out, first launch       -> OnboardingScreen, then the login screen
///  - signed out, onboarding already seen -> LoginScreen
/// It listens to auth changes, so login, logout, and a session restored on
/// app start all switch screens automatically.
class AuthGate extends StatefulWidget {
  final bool onboardingSeen;
  const AuthGate({super.key, required this.onboardingSeen});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late bool _onboardingSeen = widget.onboardingSeen;

  @override
  void initState() {
    super.initState();
    DevSession.active.addListener(_onDevSessionChanged);
  }

  @override
  void dispose() {
    DevSession.active.removeListener(_onDevSessionChanged);
    super.dispose();
  }

  // Leaving the dev session replays onboarding, so you can preview it.
  void _onDevSessionChanged() {
    if (DevSession.active.value || !mounted) return;
    resetOnboarding();
    setState(() => _onboardingSeen = false);
  }

  @override
  Widget build(BuildContext context) {
    final auth = Supabase.instance.client.auth;
    return ValueListenableBuilder<bool>(
      valueListenable: DevSession.active,
      builder: (context, devActive, _) {
        // Dev login: go straight in, no Supabase session needed.
        if (devActive) return const HomeShell();
        return StreamBuilder<AuthState>(
          stream: auth.onAuthStateChange,
          builder: (context, snapshot) {
            final session = snapshot.data?.session ?? auth.currentSession;
            if (session != null) return const HomeShell();
            if (!_onboardingSeen) {
              return OnboardingScreen(
                onDone: () => setState(() => _onboardingSeen = true),
              );
            }
            return const LoginScreen();
          },
        );
      },
    );
  }
}
