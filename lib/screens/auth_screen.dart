import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import 'auth_errors.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Deep link used to return to the app after Google sign-in on mobile.
/// Must match the scheme in AndroidManifest.xml / Info.plist and be listed
/// under Supabase -> Authentication -> URL Configuration -> Redirect URLs.
const _oauthRedirect = 'com.troonics.volt://login-callback';

void _snack(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

const _googleLogoSvg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48">
  <path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>
  <path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.76 7.18l7.73 6c4.51-4.18 7.07-10.34 7.07-17.65z"/>
  <path fill="#FBBC05" d="M10.53 28.59A14.4 14.4 0 0 1 9.75 24c0-1.59.27-3.13.76-4.59l-7.98-6.19A23.9 23.9 0 0 0 0 24c0 3.87.93 7.52 2.56 10.78l7.97-6.19z"/>
  <path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.91-5.8l-7.73-6c-2.15 1.45-4.92 2.3-8.18 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.97 6.19C6.51 42.62 14.62 48 24 48z"/>
</svg>
''';

class _GoogleLogo extends StatelessWidget {
  const _GoogleLogo();

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      _googleLogoSvg,
      width: 24,
      height: 24,
    );
  }
}

Future<void> _signInWithGoogle(BuildContext context) async {
  try {
    // Keep the existing browser-based flow for web and other platforms.
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      await supabase.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: kIsWeb ? null : _oauthRedirect,
      );
      return;
    }

    // Native Android Google account picker.
    final googleUser = await GoogleSignIn.instance.authenticate();

    // Obtain Google's ID token.
    final googleAuthentication = googleUser.authentication;
    final idToken = googleAuthentication.idToken;

    if (idToken == null) {
      throw const AuthException('Google did not return an ID token.');
    }

    // Obtain the Google access token required for Supabase authentication.
    const scopes = ['email'];

    final authorization =
        await googleUser.authorizationClient.authorizationForScopes(scopes) ??
        await googleUser.authorizationClient.authorizeScopes(scopes);

    final accessToken = authorization.accessToken;

    if (accessToken.isEmpty) {
      throw const AuthException('Google did not return an access token.');
    }

    // Exchange Google's credentials for a Supabase session.
    await supabase.auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: idToken,
      accessToken: accessToken,
    );
  } on GoogleSignInException catch (e) {
    // Closing the account picker is not an authentication error.
    if (e.code != GoogleSignInExceptionCode.canceled && context.mounted) {
      _snack(context, e.description ?? 'Google sign-in failed.');
    }
  } catch (e) {
    if (context.mounted) {
      _snack(context, describeAuthError(e).message);
    }
  }
}

/// Inline error banner shown above the submit button.
class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner(this.failure);
  final AuthFailure failure;

  @override
  Widget build(BuildContext context) {
    final offline = failure.kind == AuthFailureKind.offline;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.danger.withAlpha(28),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.danger.withAlpha(120)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            offline ? Icons.wifi_off_rounded : Icons.error_outline_rounded,
            color: AppColors.danger,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              failure.message,
              style: const TextStyle(color: AppColors.danger, fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }
}

const _buttonSpinner = SizedBox(
  width: 22,
  height: 22,
  child: CircularProgressIndicator(strokeWidth: 2.5),
);

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final formKey = GlobalKey<FormState>();
  final email = TextEditingController();
  final password = TextEditingController();
  bool obscure = true;
  bool loading = false;
  AuthFailure? failure;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> login() async {
    if (!formKey.currentState!.validate()) return;
    // Offline dev login: skips Supabase entirely (see DevSession).
    if (kEnableDevLogin &&
        DevSession.matches(email.text.trim(), password.text)) {
      DevSession.active.value = true;
      return;
    }
    setState(() {
      loading = true;
      failure = null;
    });
    try {
      // On success AuthGate sees the new session and swaps in HomeShell.
      // The session is stored on the device and restored on the next launch
      // until the user logs out.
      await supabase.auth.signInWithPassword(
        email: email.text.trim(),
        password: password.text,
      );
    } catch (e) {
      if (mounted) setState(() => failure = describeAuthError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => _AuthScaffold(
    child: Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Brand(),
          const SizedBox(height: 42),
          Text(
            'Welcome back',
            style: Theme.of(
              context,
            ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const Text('Sign in to continue your electronics learning journey.'),
          const SizedBox(height: 28),
          _Field(
            controller: email,
            label: 'Email',
            hint: 'you@example.com',
            icon: Icons.email_outlined,
            keyboardType: TextInputType.emailAddress,
            validator: (v) =>
                v == null || !v.contains('@') ? 'Enter a valid email' : null,
          ),
          const SizedBox(height: 16),
          _Field(
            controller: password,
            label: 'Password',
            hint: 'Enter your password',
            icon: Icons.lock_outline_rounded,
            obscure: obscure,
            suffix: IconButton(
              icon: Icon(
                obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              onPressed: () => setState(() => obscure = !obscure),
            ),
            validator: (v) =>
                v == null || v.isEmpty ? 'Enter your password' : null,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {},
              child: const Text('Forgot password?'),
            ),
          ),
          const SizedBox(height: 8),
          if (failure != null) _ErrorBanner(failure!),
          SizedBox(
            height: 54,
            child: FilledButton(
              onPressed: loading ? null : login,
              child: loading ? _buttonSpinner : const Text('Log in'),
            ),
          ),
          const SizedBox(height: 22),
          const _OrDivider(),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: () => _signInWithGoogle(context),
            icon: const _GoogleLogo(),
            label: const Text('Continue with Google'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text("Don't have an account?"),
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SignUpScreen()),
                ),
                child: const Text('Sign up'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class SignUpScreen extends StatefulWidget {
  const SignUpScreen({super.key});
  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(),
      email = TextEditingController(),
      password = TextEditingController(),
      confirm = TextEditingController();
  bool obscure = true, obscureConfirm = true, terms = false, loading = false;
  AuthFailure? failure;

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  Future<void> signUp() async {
    if (!formKey.currentState!.validate()) return;
    if (!terms) {
      _snack(context, 'Please accept the Terms of Service and Privacy Policy.');
      return;
    }
    setState(() {
      loading = true;
      failure = null;
    });
    try {
      final res = await supabase.auth.signUp(
        email: email.text.trim(),
        password: password.text,
        // Read by the handle_new_user() trigger to fill profiles.display_name.
        data: {'full_name': name.text.trim()},
      );
      if (!mounted) return;
      if (res.session != null) {
        // Signed in straight away: drop this screen so AuthGate's HomeShell shows.
        Navigator.of(context).popUntil((r) => r.isFirst);
      } else {
        // Email confirmation is enabled in Supabase: no session until they confirm.
        _snack(
          context,
          'Check your email to confirm your account, then log in.',
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) setState(() => failure = describeAuthError(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Form(
              key: formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Brand(),
                  const SizedBox(height: 30),
                  Text(
                    'Create your account',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Create your profile and keep your learning progress synced.',
                  ),
                  const SizedBox(height: 26),
                  _Field(
                    controller: name,
                    label: 'Full name',
                    hint: 'Your name',
                    icon: Icons.person_outline_rounded,
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Enter your name'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  _Field(
                    controller: email,
                    label: 'Email',
                    hint: 'you@example.com',
                    icon: Icons.email_outlined,
                    keyboardType: TextInputType.emailAddress,
                    validator: (v) => v == null || !v.contains('@')
                        ? 'Enter a valid email'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  _Field(
                    controller: password,
                    label: 'Password',
                    hint: 'At least 8 characters',
                    icon: Icons.lock_outline_rounded,
                    obscure: obscure,
                    suffix: IconButton(
                      icon: Icon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () => setState(() => obscure = !obscure),
                    ),
                    validator: (v) => v == null || v.length < 8
                        ? 'Use at least 8 characters'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  _Field(
                    controller: confirm,
                    label: 'Confirm password',
                    hint: 'Repeat your password',
                    icon: Icons.verified_user_outlined,
                    obscure: obscureConfirm,
                    suffix: IconButton(
                      icon: Icon(
                        obscureConfirm
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setState(() => obscureConfirm = !obscureConfirm),
                    ),
                    validator: (v) =>
                        v != password.text ? 'Passwords do not match' : null,
                  ),
                  CheckboxListTile(
                    value: terms,
                    onChanged: (v) => setState(() => terms = v ?? false),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text(
                      'I agree to the Terms of Service and Privacy Policy.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (failure != null) _ErrorBanner(failure!),
                  SizedBox(
                    height: 54,
                    child: FilledButton(
                      onPressed: loading ? null : signUp,
                      child: loading
                          ? _buttonSpinner
                          : const Text('Create account'),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const _OrDivider(),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: () => _signInWithGoogle(context),
                    icon: const _GoogleLogo(),
                    label: const Text('Sign up with Google'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('Already have an account?'),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Log in'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _AuthScaffold extends StatelessWidget {
  final Widget child;
  const _AuthScaffold({required this.child});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class _Brand extends StatelessWidget {
  const _Brand();
  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: AppColors.accent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 26),
      ),
      const SizedBox(width: 12),
      const Text(
        'VOLT',
        style: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w800,
          letterSpacing: 3,
        ),
      ),
    ],
  );
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final String label, hint;
  final IconData icon;
  final TextInputType? keyboardType;
  final bool obscure;
  final Widget? suffix;
  final String? Function(String?)? validator;
  const _Field({
    required this.controller,
    required this.label,
    required this.hint,
    required this.icon,
    this.keyboardType,
    this.obscure = false,
    this.suffix,
    this.validator,
  });
  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    keyboardType: keyboardType,
    obscureText: obscure,
    validator: validator,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon),
      suffixIcon: suffix,
    ),
  );
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();
  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(child: Divider()),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Text('OR', style: Theme.of(context).textTheme.labelSmall),
      ),
      const Expanded(child: Divider()),
    ],
  );
}
