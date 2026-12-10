import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/volt_repository.dart';
import '../legal/privacy_policy_screen.dart';
import '../theme/app_theme.dart';

/// Permanently deletes the signed-in account through the `delete-account`
/// edge function (see supabase/functions/delete-account).
Future<void> deleteMyAccount() async {
  if (DevSession.active.value) {
    DevSession.active.value = false; // offline dev session: nothing to erase
    return;
  }
  try {
    await supabase.functions.invoke('delete-account', body: {'confirm': 'DELETE'});
  } on FunctionException catch (e) {
    final d = e.details;
    final msg = d is Map && d['error'] is String
        ? d['error'] as String
        : "We couldn't delete the account. Please try again.";
    throw Exception(msg);
  }
  try {
    await supabase.auth.signOut(scope: SignOutScope.local);
  } catch (_) {
    // The user no longer exists server-side; the local session is stale.
  }
}

class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key});

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  bool get _ready => _confirm.text.trim().toUpperCase() == 'DELETE';

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await deleteMyAccount();
      if (!mounted) return;
      // AuthGate swaps in the sign-in screen once the session is gone.
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const erased = [
      'Your profile, XP, streak, level, badges and league',
      'Lesson progress and assessment attempts',
      'Saved circuits and AI assistant chats',
      'Your community posts, comments, votes and uploaded files',
      'Your sign-in, so you can no longer log in with this email',
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Delete account')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.danger.withAlpha(28),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.danger.withAlpha(120)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, color: AppColors.danger),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'This permanently deletes your account. It cannot be undone.',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text('What will be erased',
              style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (final e in erased)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 3, right: 10),
                    child: Icon(Icons.close_rounded,
                        size: 16, color: AppColors.danger),
                  ),
                  Expanded(child: Text(e)),
                ],
              ),
            ),
          const SizedBox(height: 18),
          TextField(
            controller: _confirm,
            enabled: !_busy,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Type DELETE to confirm',
              prefixIcon: Icon(Icons.delete_outline_rounded),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: AppColors.danger)),
          ],
          const SizedBox(height: 18),
          SizedBox(
            height: 54,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: _ready && !_busy ? _delete : null,
              child: _busy
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : const Text('Delete my account permanently'),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => PrivacyPolicyScreen.open(context),
            child: const Text('Read the Privacy Policy'),
          ),
        ],
      ),
    );
  }
}
