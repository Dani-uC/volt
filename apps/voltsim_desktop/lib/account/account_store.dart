import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Remembers who signed in on this computer, so VoltSim opens with no
/// internet after the first login.
///
/// The Supabase session itself is also stored on disk by supabase_flutter.
/// This extra record is what lets the app open even if that session cannot
/// be refreshed right now (no connection): the user can still simulate,
/// and AI / cloud saving start working again as soon as they are online.
class AccountStore extends ChangeNotifier {
  static const _idKey = 'voltsim.account.id';
  static const _emailKey = 'voltsim.account.email';

  String? _userId;
  String? _email;

  /// Someone has signed in on this computer before.
  bool get hasAccount => _userId != null;
  String? get userId => _userId;
  String? get email => _email;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _userId = prefs.getString(_idKey);
      _email = prefs.getString(_emailKey);
    } catch (_) {
      // Unreadable settings: treat as signed out.
    }
    // A live session (even one restored from disk) also counts.
    final user = _safeCurrentUser();
    if (user != null && _userId == null) {
      await remember(user);
    }
  }

  User? _safeCurrentUser() {
    try {
      return Supabase.instance.client.auth.currentUser;
    } catch (_) {
      return null;
    }
  }

  /// Call after a successful sign-in.
  Future<void> remember(User user) async {
    _userId = user.id;
    _email = user.email;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_idKey, user.id);
      await prefs.setString(_emailKey, user.email ?? '');
    } catch (_) {}
    notifyListeners();
  }

  /// Sign out of this computer (the only thing that forgets the account).
  Future<void> signOut() async {
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {
      // Offline sign-out still clears the local record below.
    }
    _userId = null;
    _email = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_idKey);
      await prefs.remove(_emailKey);
    } catch (_) {}
    notifyListeners();
  }
}
