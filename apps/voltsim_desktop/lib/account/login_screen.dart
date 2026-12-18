import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'account_store.dart';

/// First-time sign-in. Needs internet once; after that the app opens
/// without it (see [AccountStore]).
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.account});
  final AccountStore account;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _signUp = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String _describe(Object e) {
    final text = e.toString().toLowerCase();
    if (e is AuthException) {
      final m = e.message.toLowerCase();
      if (m.contains('invalid login') || m.contains('invalid credentials')) {
        return 'Wrong email or password.';
      }
      if (m.contains('not confirmed')) {
        return 'Confirm your email first, then sign in.';
      }
      if (m.contains('already registered')) {
        return 'That email already has an account. Sign in instead.';
      }
      if (m.contains('password should')) {
        return 'Choose a stronger password (at least 6 characters).';
      }
      if (m.contains('rate limit') || m.contains('too many')) {
        return 'Too many tries. Please wait a moment.';
      }
    }
    if (text.contains('socket') ||
        text.contains('host lookup') ||
        text.contains('network') ||
        text.contains('timed out') ||
        text.contains('connection')) {
      return 'No internet. You need to be online for the first sign-in.';
    }
    return 'Something went wrong. Please try again.';
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      final auth = Supabase.instance.client.auth;
      if (_signUp) {
        final res = await auth.signUp(email: email, password: password);
        if (res.session == null) {
          setState(() {
            _signUp = false;
            _info = 'Account created. Confirm your email, then sign in.';
          });
          return;
        }
        await widget.account.remember(res.user!);
      } else {
        final res = await auth.signInWithPassword(
          email: email,
          password: password,
        );
        final user = res.user;
        if (user != null) await widget.account.remember(user);
      }
    } catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Type your email first.');
      return;
    }
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(email);
      if (mounted) setState(() => _info = 'Password reset email sent.');
    } catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E1E1E),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.bolt, size: 48, color: Color(0xFF35D6B0)),
                const SizedBox(height: 8),
                const Text(
                  'VoltSim',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _signUp
                      ? 'Create your Volt account'
                      : 'Sign in with your Volt account',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white60),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _email,
                  enabled: !_busy,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: const InputDecoration(
                    labelText: 'Email',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  onSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Color(0xFFFF6B6B))),
                ],
                if (_info != null) ...[
                  const SizedBox(height: 12),
                  Text(_info!, style: const TextStyle(color: Color(0xFF35D6B0))),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: Text(_busy ? 'Please wait…' : (_signUp ? 'Create account' : 'Sign in')),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy ? null : () => setState(() => _signUp = !_signUp),
                  child: Text(_signUp ? 'I already have an account' : 'Create an account'),
                ),
                if (!_signUp)
                  TextButton(onPressed: _busy ? null : _forgot, child: const Text('Forgot password?')),
                const SizedBox(height: 8),
                const Text(
                  'You only need internet for this first sign-in. After that '
                  'VoltSim opens offline.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
