import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/volt_repository.dart';
import '../legal/privacy_policy_screen.dart';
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
          _Reveal(
            index: 1,
            child: Text(
              'Welcome back',
              style: Theme.of(context)
                  .textTheme
                  .headlineMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 8),
          const _Reveal(
            index: 2,
            child: Text('Sign in to continue your electronics learning journey.'),
          ),
          const SizedBox(height: 28),
          _Reveal(index: 3, child: _Field(
            controller: email,
            label: 'Email',
            hint: 'you@example.com',
            icon: Icons.email_outlined,
            keyboardType: TextInputType.emailAddress,
            validator: (v) =>
                v == null || !v.contains('@') ? 'Enter a valid email' : null,
          )),
          const SizedBox(height: 16),
          _Reveal(index: 4, child: _Field(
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
          )),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => _forgotPassword(context, email.text.trim()),
              child: const Text('Forgot password?'),
            ),
          ),
          const SizedBox(height: 8),
          if (failure != null) _ErrorBanner(failure!),
          _Reveal(
            index: 5,
            child: SizedBox(
              height: 54,
              child: FilledButton(
                onPressed: loading ? null : login,
                child: loading ? _buttonSpinner : const Text('Log in'),
              ),
            ),
          ),
          const SizedBox(height: 22),
          const _OrDivider(),
          const SizedBox(height: 18),
          _Reveal(
            index: 6,
            child: OutlinedButton.icon(
              onPressed: () => _signInWithGoogle(context),
              icon: const _GoogleLogo(),
              label: const Text('Continue with Google'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text("Don't have an account?"),
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SignUpScreen()),
                ),
                child: Text('Sign up'),
              ),
            ],
          ),
          const _PrivacyFooter(),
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
  bool obscure = true, obscureConfirm = true, agreed = false, loading = false;
  bool agreeError = false;
  AuthFailure? failure;

  @override
  void initState() {
    super.initState();
    password.addListener(() => setState(() {}));
    confirm.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    password.dispose();
    confirm.dispose();
    super.dispose();
  }

  Future<void> signUp() async {
    final valid = formKey.currentState!.validate();
    if (!agreed) setState(() => agreeError = true);
    if (!valid || !agreed) return;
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
  Widget build(BuildContext context) => _AuthScaffold(
    showBack: true,
    child: Form(
      key: formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Brand(),
          const SizedBox(height: 30),
          _Reveal(
            index: 1,
            child: Text(
              'Create your account',
              style: Theme.of(context)
                  .textTheme
                  .headlineMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 8),
          const _Reveal(
            index: 2,
            child: Text(
              'Join learners worldwide. Your progress stays synced across devices.',
            ),
          ),
          const SizedBox(height: 26),
          _Reveal(
            index: 3,
            child: _Field(
              controller: name,
              label: 'Full name',
              hint: 'Your name',
              icon: Icons.person_outline_rounded,
              keyboardType: TextInputType.name,
              validator: (v) =>
                  v == null || v.trim().isEmpty ? 'Enter your name' : null,
            ),
          ),
          const SizedBox(height: 16),
          _Reveal(
            index: 4,
            child: _Field(
              controller: email,
              label: 'Email',
              hint: 'you@example.com',
              icon: Icons.email_outlined,
              keyboardType: TextInputType.emailAddress,
              validator: (v) {
                final t = (v ?? '').trim();
                final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]{2,}$').hasMatch(t);
                return ok ? null : 'Enter a valid email address';
              },
            ),
          ),
          const SizedBox(height: 16),
          _Reveal(
            index: 5,
            child: _Field(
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
          ),
          const SizedBox(height: 10),
          _Reveal(index: 6, child: _StrengthMeter(password: password.text)),
          const SizedBox(height: 16),
          _Reveal(
            index: 7,
            child: _Field(
              controller: confirm,
              label: 'Confirm password',
              hint: 'Repeat your password',
              icon: Icons.verified_user_outlined,
              obscure: obscureConfirm,
              suffix: confirm.text.isNotEmpty && confirm.text == password.text
                  ? const Icon(Icons.check_circle_rounded,
                      color: AppColors.accent)
                  : IconButton(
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
          ),
          const SizedBox(height: 10),
          _Reveal(
            index: 8,
            child: _AgreeRow(
              value: agreed,
              error: agreeError && !agreed,
              onChanged: (v) => setState(() {
                agreed = v;
                if (v) agreeError = false;
              }),
            ),
          ),
          const SizedBox(height: 8),
          if (failure != null) _ErrorBanner(failure!),
          _Reveal(
            index: 9,
            child: SizedBox(
              height: 54,
              child: FilledButton(
                onPressed: loading ? null : signUp,
                child: loading ? _buttonSpinner : const Text('Create account'),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const _OrDivider(),
          const SizedBox(height: 16),
          _Reveal(
            index: 10,
            child: OutlinedButton.icon(
              onPressed: agreed
                  ? () => _signInWithGoogle(context)
                  : () {
                      setState(() => agreeError = true);
                      _snack(context,
                          'Please confirm you are 13+ and accept the Privacy Policy first.');
                    },
              icon: const _GoogleLogo(),
              label: const Text('Sign up with Google'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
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
          const _PrivacyFooter(),
        ],
      ),
    ),
  );
}

/// "I am 13 or older and agree to the Privacy Policy" with a tappable link.
class _AgreeRow extends StatefulWidget {
  const _AgreeRow({
    required this.value,
    required this.error,
    required this.onChanged,
  });
  final bool value, error;
  final ValueChanged<bool> onChanged;

  @override
  State<_AgreeRow> createState() => _AgreeRowState();
}

class _AgreeRowState extends State<_AgreeRow> {
  late final TapGestureRecognizer _tap = TapGestureRecognizer()
    ..onTap = () => PrivacyPolicyScreen.open(context);

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: widget.error ? AppColors.danger : Colors.transparent,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: widget.value,
            onChanged: (v) => widget.onChanged(v ?? false),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: GestureDetector(
                onTap: () => widget.onChanged(!widget.value),
                child: Text.rich(
                  TextSpan(
                    style: const TextStyle(fontSize: 13.5, height: 1.4),
                    children: [
                      const TextSpan(text: 'I am 13 or older and I agree to the '),
                      TextSpan(
                        text: 'Privacy Policy',
                        recognizer: _tap,
                        style: const TextStyle(
                          color: AppColors.accent,
                          fontWeight: FontWeight.w800,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                      const TextSpan(text: '.'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Four-segment password strength bar with a label and a hint.
class _StrengthMeter extends StatelessWidget {
  const _StrengthMeter({required this.password});
  final String password;

  static int score(String p) {
    if (p.isEmpty) return 0;
    var s = 0;
    if (p.length >= 8) s++;
    if (RegExp(r'[a-z]').hasMatch(p) && RegExp(r'[A-Z]').hasMatch(p)) s++;
    if (RegExp(r'\d').hasMatch(p)) s++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(p) || p.length >= 12) s++;
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final s = score(password);
    const labels = ['', 'Weak', 'Fair', 'Good', 'Strong'];
    final colors = [
      Colors.transparent,
      AppColors.danger,
      const Color(0xFFFFB54D),
      const Color(0xFF9ADB5B),
      AppColors.accent,
    ];
    final color = colors[s];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 0; i < 4; i++)
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  height: 5,
                  margin: EdgeInsets.only(right: i == 3 ? 0 : 6),
                  decoration: BoxDecoration(
                    color: i < s ? color : AppColors.border,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Text(
            password.isEmpty
                ? 'Use 8+ characters with upper and lower case, a number and a symbol.'
                : labels[s],
            key: ValueKey(password.isEmpty ? 'hint' : s),
            style: TextStyle(
              fontSize: 12,
              color: password.isEmpty ? AppColors.textMuted : color,
              fontWeight: password.isEmpty ? FontWeight.w400 : FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }
}

class _AuthScaffold extends StatelessWidget {
  final Widget child;
  final bool showBack;
  const _AuthScaffold({required this.child, this.showBack = false});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        const Positioned.fill(child: _AuthBackdrop()),
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(24, showBack ? 56 : 28, 24, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: child,
              ),
            ),
          ),
        ),
        if (showBack)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Slowly drifting glow orbs over the app background.
class _AuthBackdrop extends StatefulWidget {
  const _AuthBackdrop();
  @override
  State<_AuthBackdrop> createState() => _AuthBackdropState();
}

class _AuthBackdropState extends State<_AuthBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) => CustomPaint(painter: _OrbPainter(_c.value)),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  _OrbPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    void orb(double fx, double fy, double r, Color c, double phase) {
      final a = (t + phase) * 2 * math.pi;
      final dx = math.cos(a) * size.width * 0.06;
      final dy = math.sin(a * 0.8) * size.height * 0.04;
      final center = Offset(size.width * fx + dx, size.height * fy + dy);
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [c.withValues(alpha: 0.30), c.withValues(alpha: 0)],
        ).createShader(Rect.fromCircle(center: center, radius: r));
      canvas.drawCircle(center, r, paint);
    }

    orb(0.12, 0.10, size.width * 0.75, AppColors.accent, 0.0);
    orb(0.95, 0.45, size.width * 0.65, const Color(0xFF4C8DFF), 0.33);
    orb(0.20, 0.95, size.width * 0.70, const Color(0xFF8A5CFF), 0.66);

    // Faint circuit-board grid.
    final grid = Paint()
      ..color = AppColors.accent.withValues(alpha: 0.035)
      ..strokeWidth = 1;
    const step = 36.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
  }

  @override
  bool shouldRepaint(_OrbPainter old) => old.t != t;
}

/// Fades and slides its child up, a beat after the previous [index].
class _Reveal extends StatefulWidget {
  const _Reveal({required this.index, required this.child});
  final int index;
  final Widget child;
  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(Duration(milliseconds: 70 * widget.index), () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: _shown ? 1 : 0,
    duration: const Duration(milliseconds: 450),
    curve: Curves.easeOut,
    child: AnimatedSlide(
      offset: _shown ? Offset.zero : const Offset(0, 0.12),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      child: widget.child,
    ),
  );
}

/// Logo with a gently pulsing glow.
class _Brand extends StatefulWidget {
  const _Brand();
  @override
  State<_Brand> createState() => _BrandState();
}

class _BrandState extends State<_Brand> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      AnimatedBuilder(
        animation: _c,
        builder: (_, child) => Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: AppColors.accent.withValues(alpha: 0.25 + 0.35 * _c.value),
                blurRadius: 12 + 16 * _c.value,
              ),
            ],
          ),
          child: child,
        ),
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 26),
        ),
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

/// "Privacy Policy" link shown under the auth forms.
class _PrivacyFooter extends StatelessWidget {
  const _PrivacyFooter();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: TextButton(
      onPressed: () => PrivacyPolicyScreen.open(context),
      child: const Text(
        'Privacy Policy',
        style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
      ),
    ),
  );
}

Future<void> _forgotPassword(BuildContext context, String prefill) async {
  final c = TextEditingController(text: prefill);
  final email = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Reset password'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text("Enter your email and we'll send you a reset link."),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            keyboardType: TextInputType.emailAddress,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Email',
              prefixIcon: Icon(Icons.email_outlined),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, c.text.trim()),
          child: const Text('Send link'),
        ),
      ],
    ),
  );
  c.dispose();
  if (email == null || !email.contains('@') || !context.mounted) return;
  try {
    await supabase.auth.resetPasswordForEmail(email);
    if (context.mounted) {
      _snack(context, 'If an account exists for $email, a reset link is on its way.');
    }
  } catch (e) {
    if (context.mounted) _snack(context, describeAuthError(e).message);
  }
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
