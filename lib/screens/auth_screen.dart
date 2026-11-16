import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import 'home_shell.dart';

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

  @override
  void dispose() { email.dispose(); password.dispose(); super.dispose(); }

  void login() {
    if (!formKey.currentState!.validate()) return;
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const HomeShell()));
  }

  @override
  Widget build(BuildContext context) => _AuthScaffold(
    child: Form(
      key: formKey,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _Brand(),
        const SizedBox(height: 42),
        Text('Welcome back', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text('Sign in to continue your electronics learning journey.'),
        const SizedBox(height: 28),
        _Field(controller: email, label: 'Email', hint: 'you@example.com', icon: Icons.email_outlined,
          keyboardType: TextInputType.emailAddress,
          validator: (v) => v == null || !v.contains('@') ? 'Enter a valid email' : null),
        const SizedBox(height: 16),
        _Field(controller: password, label: 'Password', hint: 'Enter your password', icon: Icons.lock_outline_rounded,
          obscure: obscure,
          suffix: IconButton(icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            onPressed: () => setState(() => obscure = !obscure)),
          validator: (v) => v == null || v.isEmpty ? 'Enter your password' : null),
        Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () {}, child: const Text('Forgot password?'))),
        const SizedBox(height: 8),
        SizedBox(height: 54, child: FilledButton(onPressed: login, child: const Text('Log in'))),
        const SizedBox(height: 22),
        const _OrDivider(),
        const SizedBox(height: 18),
        OutlinedButton.icon(onPressed: () {}, icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
          label: const Text('Continue with Google'), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52))),
        const SizedBox(height: 24),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Text("Don't have an account?"),
          TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SignUpScreen())), child: const Text('Sign up')),
        ]),
      ]),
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
  final name = TextEditingController(), email = TextEditingController(), password = TextEditingController(), confirm = TextEditingController();
  bool obscure = true, obscureConfirm = true, terms = false;

  @override
  void dispose() { name.dispose(); email.dispose(); password.dispose(); confirm.dispose(); super.dispose(); }

  void signUp() {
    if (!formKey.currentState!.validate()) return;
    if (!terms) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please accept the Terms of Service and Privacy Policy.')));
      return;
    }
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const HomeShell()));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(),
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460),
        child: Form(key: formKey, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const _Brand(),
          const SizedBox(height: 30),
          Text('Create your account', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('Create your profile and keep your learning progress synced.'),
          const SizedBox(height: 26),
          _Field(controller: name, label: 'Full name', hint: 'Your name', icon: Icons.person_outline_rounded,
            validator: (v) => v == null || v.trim().isEmpty ? 'Enter your name' : null),
          const SizedBox(height: 16),
          _Field(controller: email, label: 'Email', hint: 'you@example.com', icon: Icons.email_outlined,
            keyboardType: TextInputType.emailAddress, validator: (v) => v == null || !v.contains('@') ? 'Enter a valid email' : null),
          const SizedBox(height: 16),
          _Field(controller: password, label: 'Password', hint: 'At least 8 characters', icon: Icons.lock_outline_rounded,
            obscure: obscure, suffix: IconButton(icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              onPressed: () => setState(() => obscure = !obscure)),
            validator: (v) => v == null || v.length < 8 ? 'Use at least 8 characters' : null),
          const SizedBox(height: 16),
          _Field(controller: confirm, label: 'Confirm password', hint: 'Repeat your password', icon: Icons.verified_user_outlined,
            obscure: obscureConfirm, suffix: IconButton(icon: Icon(obscureConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              onPressed: () => setState(() => obscureConfirm = !obscureConfirm)),
            validator: (v) => v != password.text ? 'Passwords do not match' : null),
          CheckboxListTile(value: terms, onChanged: (v) => setState(() => terms = v ?? false),
            contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading,
            title: const Text('I agree to the Terms of Service and Privacy Policy.')),
          const SizedBox(height: 8),
          SizedBox(height: 54, child: FilledButton(onPressed: signUp, child: const Text('Create account'))),
          const SizedBox(height: 20),
          const _OrDivider(),
          const SizedBox(height: 16),
          OutlinedButton.icon(onPressed: () {}, icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
            label: const Text('Sign up with Google'), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52))),
          const SizedBox(height: 20),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const Text('Already have an account?'),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Log in')),
          ]),
        ])),
      ),
    ))),
  );
}

class _AuthScaffold extends StatelessWidget {
  final Widget child;
  const _AuthScaffold({required this.child});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: child),
    ))),
  );
}

class _Brand extends StatelessWidget {
  const _Brand();
  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
    Container(width: 42, height: 42, decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(12)),
      child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 26)),
    const SizedBox(width: 12),
    const Text('VOLT', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 3)),
  ]);
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final String label, hint;
  final IconData icon;
  final TextInputType? keyboardType;
  final bool obscure;
  final Widget? suffix;
  final String? Function(String?)? validator;
  const _Field({required this.controller, required this.label, required this.hint, required this.icon, this.keyboardType, this.obscure = false, this.suffix, this.validator});
  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller, keyboardType: keyboardType, obscureText: obscure, validator: validator,
    decoration: InputDecoration(labelText: label, hintText: hint, prefixIcon: Icon(icon), suffixIcon: suffix),
  );
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();
  @override
  Widget build(BuildContext context) => Row(children: [
    const Expanded(child: Divider()),
    Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Text('OR', style: Theme.of(context).textTheme.labelSmall)),
    const Expanded(child: Divider()),
  ]);
}
