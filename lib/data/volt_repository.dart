import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Shortcut to the Supabase client (initialised in main.dart).
SupabaseClient get supabase => Supabase.instance.client;

/// Master switch for the offline dev login. Set to false before releasing.
const kEnableDevLogin = true;

/// Offline dev login: entering these on the login screen skips Supabase
/// completely and loads local sample data, so you don't have to sign in.
class DevSession {
  static const email = 'dev@volt.test';
  static const password = 'volt-dev-123';
  static const userId = 'dev-user';

  /// True while the dev session is active. AuthGate and VoltRepository watch it.
  static final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  static const _prefsKey = 'dev_session_active';
  static bool _persisting = false;

  /// Restores the dev session saved on this device (so, like a real login,
  /// it survives app restarts until the user logs out) and keeps the saved
  /// flag in step with [active] from then on. Call once from main().
  static Future<void> restore() async {
    if (!kEnableDevLogin) return;
    final prefs = await SharedPreferences.getInstance();
    active.value = prefs.getBool(_prefsKey) ?? false;
    if (_persisting) return;
    _persisting = true;
    active.addListener(() {
      prefs.setBool(_prefsKey, active.value);
    });
  }

  static bool matches(String e, String p) =>
      e.toLowerCase() == email && p == password;
}

class Profile {
  final String id;
  final String displayName;
  final String username;
  final int xp;
  final int streak;
  final int level;

  const Profile({
    required this.id,
    required this.displayName,
    required this.username,
    required this.xp,
    required this.streak,
    required this.level,
  });

  factory Profile.fromMap(Map<String, dynamic> m) => Profile(
        id: m['id'] as String,
        displayName: (m['display_name'] as String?) ??
            (m['username'] as String?) ??
            'Learner',
        username: (m['username'] as String?) ?? '',
        xp: (m['xp'] as num?)?.toInt() ?? 0,
        streak: (m['streak'] as num?)?.toInt() ?? 0,
        level: (m['level'] as num?)?.toInt() ?? 1,
      );
}

class LessonRow {
  final int id;
  final int position;
  final String title;
  final int minutes;

  const LessonRow({
    required this.id,
    required this.position,
    required this.title,
    required this.minutes,
  });

  factory LessonRow.fromMap(Map<String, dynamic> m) => LessonRow(
        id: (m['id'] as num).toInt(),
        position: (m['position'] as num).toInt(),
        title: m['title'] as String,
        minutes: (m['minutes'] as num).toInt(),
      );
}

class Ranker {
  final String id;
  final String name;
  final int xp;

  const Ranker(this.id, this.name, this.xp);

  factory Ranker.fromMap(Map<String, dynamic> m) {
    final username = (m['username'] as String?) ?? '';
    final display = (m['display_name'] as String?) ?? '';
    final name = username.isNotEmpty
        ? username
        : (display.isNotEmpty ? display : 'learner');
    return Ranker(m['id'] as String, name, (m['xp'] as num?)?.toInt() ?? 0);
  }
}

class BadgeItem {
  final String key;
  final String label;
  final String iconKey;
  final bool earned;

  const BadgeItem({
    required this.key,
    required this.label,
    required this.iconKey,
    required this.earned,
  });
}

class SavedCircuit {
  final String id;
  final String name;
  final int nodeCount;
  final int componentCount;

  const SavedCircuit({
    required this.id,
    required this.name,
    required this.nodeCount,
    required this.componentCount,
  });

  factory SavedCircuit.fromMap(Map<String, dynamic> m) => SavedCircuit(
        id: m['id'] as String,
        name: m['name'] as String,
        nodeCount: (m['node_count'] as num?)?.toInt() ?? 0,
        componentCount: (m['component_count'] as num?)?.toInt() ?? 0,
      );
}

/// All Supabase reads/writes the UI needs, in one place.
class VoltRepository {
  const VoltRepository._();

  static String? get currentUserId => DevSession.active.value
      ? DevSession.userId
      : supabase.auth.currentUser?.id;

  // ---- profile -----------------------------------------------------
  static Future<Profile?> fetchOwnProfile() async {
    if (DevSession.active.value) {
      return const Profile(
        id: DevSession.userId,
        displayName: 'Daniel',
        username: 'you',
        xp: 4290,
        streak: 12,
        level: 6,
      );
    }
    final uid = currentUserId;
    if (uid == null) return null;
    final row =
        await supabase.from('profiles').select().eq('id', uid).maybeSingle();
    return row == null ? null : Profile.fromMap(row);
  }

  // ---- leaderboard -------------------------------------------------
  static Future<List<Ranker>> fetchLeaderboard({int limit = 50}) async {
    if (DevSession.active.value) {
      return const [
        Ranker('dev-1', 'kelechi_dev', 4820),
        Ranker('dev-2', 'mariana.rf', 4510),
        Ranker(DevSession.userId, 'you', 4290),
        Ranker('dev-4', 'bit_flipper', 3990),
        Ranker('dev-5', 'sam_wires', 3760),
        Ranker('dev-6', 'nk_embedded', 3400),
        Ranker('dev-7', 'leo.circuits', 3110),
      ];
    }
    final rows = await supabase
        .from('profiles')
        .select('id, username, display_name, xp')
        .order('xp', ascending: false)
        .limit(limit);
    return rows.map(Ranker.fromMap).toList();
  }

  // ---- learning path -----------------------------------------------
  static Future<List<LessonRow>> fetchLessons() async {
    if (DevSession.active.value) {
      return const [
        LessonRow(id: 1, position: 1, title: 'Voltage & Current', minutes: 6),
        LessonRow(id: 2, position: 2, title: "Ohm's Law", minutes: 8),
        LessonRow(id: 3, position: 3, title: 'Series Circuits', minutes: 7),
        LessonRow(id: 4, position: 4, title: 'Parallel Circuits', minutes: 8),
        LessonRow(id: 5, position: 5, title: 'Capacitors', minutes: 10),
        LessonRow(id: 6, position: 6, title: 'Diodes & Rectifiers', minutes: 9),
        LessonRow(id: 7, position: 7, title: 'Logic Gates', minutes: 12),
      ];
    }
    final rows = await supabase.from('lessons').select().order('position');
    return rows.map(LessonRow.fromMap).toList();
  }

  static Future<Set<int>> fetchCompletedLessonIds() async {
    if (DevSession.active.value) return {1, 2, 3};
    final uid = currentUserId;
    if (uid == null) return <int>{};
    final rows = await supabase
        .from('lesson_progress')
        .select('lesson_id')
        .eq('user_id', uid);
    return rows.map((r) => (r['lesson_id'] as num).toInt()).toSet();
  }

  /// Marks a lesson complete and awards XP (enforced server-side).
  /// Not called from the UI yet because lesson screens don't exist.
  static Future<void> completeLesson(int lessonId) async {
    if (DevSession.active.value) return; // dev session: nothing is saved
    await supabase.rpc('complete_lesson', params: {'p_lesson_id': lessonId});
  }

  // ---- badges ------------------------------------------------------
  static Future<List<BadgeItem>> fetchBadges() async {
    if (DevSession.active.value) {
      return const [
        BadgeItem(key: 'first_spark', label: 'First Spark', iconKey: 'bolt', earned: true),
        BadgeItem(key: 'streak_7', label: '7-Day Streak', iconKey: 'whatshot', earned: true),
        BadgeItem(key: 'logic_master', label: 'Logic Master', iconKey: 'memory', earned: false),
      ];
    }
    final uid = currentUserId;
    final all = await supabase.from('badges').select().order('id');
    final earnedRows = uid == null
        ? <Map<String, dynamic>>[]
        : await supabase
            .from('user_badges')
            .select('badge_id')
            .eq('user_id', uid);
    final earnedIds = earnedRows.map((r) => (r['badge_id'] as num).toInt()).toSet();
    return all
        .map((b) => BadgeItem(
              key: b['key'] as String,
              label: b['label'] as String,
              iconKey: b['icon_key'] as String,
              earned: earnedIds.contains((b['id'] as num).toInt()),
            ))
        .toList();
  }

  // ---- circuits ----------------------------------------------------
  static Future<List<SavedCircuit>> fetchCircuits() async {
    if (DevSession.active.value) {
      return const [
        SavedCircuit(id: 'dev-c1', name: 'Voltage Divider', nodeCount: 4, componentCount: 3),
        SavedCircuit(id: 'dev-c2', name: 'RC Low-Pass Filter', nodeCount: 3, componentCount: 2),
        SavedCircuit(id: 'dev-c3', name: 'AND Gate Test Bench', nodeCount: 6, componentCount: 5),
      ];
    }
    final rows = await supabase
        .from('circuits')
        .select('id, name, node_count, component_count')
        .order('created_at', ascending: false);
    return rows.map(SavedCircuit.fromMap).toList();
  }

  static Future<int> fetchCircuitCount() async {
    if (DevSession.active.value) return 18;
    final rows = await supabase.from('circuits').select('id');
    return rows.length;
  }

  /// Call this from the simulator's save action.
  static Future<void> saveCircuit({
    required String name,
    required int nodeCount,
    required int componentCount,
    required Map<String, dynamic> data,
  }) async {
    if (DevSession.active.value) return; // dev session: nothing is saved
    await supabase.from('circuits').insert({
      'name': name,
      'node_count': nodeCount,
      'component_count': componentCount,
      'data': data,
    });
  }
}
