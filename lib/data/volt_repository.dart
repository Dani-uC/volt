import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lessons/demo_lesson.dart';
import '../lessons/lesson_models.dart';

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

  /// Offline dev-session lessons. Lesson 2 carries the full demo content so
  /// the player and the admin screens can be tried without Supabase.
  static final List<Lesson> _devLessons = _seedDevLessons();
  static int _devNextId = 100;

  static List<Lesson> _seedDevLessons() {
    const rows = [
      ('Voltage & Current', 6),
      ("Ohm's Law", 8),
      ('Series Circuits', 7),
      ('Parallel Circuits', 8),
      ('Capacitors', 10),
      ('Diodes & Rectifiers', 9),
      ('Logic Gates', 12),
    ];
    return [
      for (final (i, r) in rows.indexed)
        Lesson(
          id: i + 1,
          title: r.$1,
          order: i + 1,
          published: true,
          steps: i == 1 ? buildDemoLesson().steps : [],
        ),
    ];
  }

  static Future<List<LessonRow>> fetchLessons() async {
    if (DevSession.active.value) {
      final published = _devLessons.where((l) => l.published).toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      return [
        for (final l in published)
          LessonRow(
            id: l.id!,
            position: l.order,
            title: l.title,
            minutes: l.steps.isEmpty ? 6 : l.minutes,
          ),
      ];
    }
    final rows = await supabase
        .from('lessons')
        .select()
        .eq('published', true)
        .order('position');
    return rows.map(LessonRow.fromMap).toList();
  }

  /// Full lesson (with steps) for the player.
  static Future<Lesson?> fetchLesson(int id) async {
    if (DevSession.active.value) {
      for (final l in _devLessons) {
        if (l.id == id) return l;
      }
      return null;
    }
    final row = await supabase
        .from('lessons')
        .select()
        .eq('id', id)
        .maybeSingle();
    return row == null ? null : _lessonFromRow(row);
  }

  static Lesson _lessonFromRow(Map<String, dynamic> r) {
    final raw = r['content'];
    final content = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final lesson = Lesson.fromContentJson(
      content,
      id: (r['id'] as num).toInt(),
      published: r['published'] == true,
      fallbackTitle: r['title'] as String?,
    );
    // The columns are the source of truth for these.
    lesson.title = (r['title'] as String?) ?? lesson.title;
    lesson.order = (r['position'] as num?)?.toInt() ?? lesson.order;
    return lesson;
  }

  // ---- admin -------------------------------------------------------

  /// True only for the account whose profile has is_admin = true (set by you
  /// in the Supabase SQL editor; see supabase/lessons_admin.sql). Row-level
  /// security enforces the same rule on the server, so this only decides
  /// whether the Admin entry is shown.
  static Future<bool> isAdmin() async {
    if (DevSession.active.value) return true;
    final uid = currentUserId;
    if (uid == null) return false;
    try {
      final row = await supabase
          .from('profiles')
          .select('is_admin')
          .eq('id', uid)
          .maybeSingle();
      return row?['is_admin'] == true;
    } catch (_) {
      return false; // column not migrated yet, or offline
    }
  }

  /// Every lesson, drafts included (admin only; RLS hides drafts from others).
  static Future<List<Lesson>> fetchAllLessons() async {
    if (DevSession.active.value) {
      return List<Lesson>.of(_devLessons)
        ..sort((a, b) => a.order.compareTo(b.order));
    }
    final rows = await supabase.from('lessons').select().order('position');
    return rows.map(_lessonFromRow).toList();
  }

  /// Inserts or updates [lesson] (including its published flag).
  static Future<Lesson> saveLesson(Lesson lesson) async {
    if (DevSession.active.value) {
      if (lesson.id == null) {
        lesson.id = _devNextId++;
        _devLessons.add(lesson);
      } else {
        final i = _devLessons.indexWhere((l) => l.id == lesson.id);
        if (i >= 0) {
          _devLessons[i] = lesson;
        } else {
          _devLessons.add(lesson);
        }
      }
      return lesson;
    }
    final row = {
      'title': lesson.title,
      'position': lesson.order,
      'minutes': lesson.minutes,
      'content': lesson.toContentJson(),
      'published': lesson.published,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    try {
      if (lesson.id == null) {
        final res =
            await supabase.from('lessons').insert(row).select('id').single();
        lesson.id = (res['id'] as num).toInt();
      } else {
        await supabase.from('lessons').update(row).eq('id', lesson.id!);
      }
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        throw StateError(
          'Another lesson already uses order ${lesson.order}. '
          'Pick a different Order number.',
        );
      }
      rethrow;
    }
    return lesson;
  }

  static Future<void> deleteLesson(int id) async {
    if (DevSession.active.value) {
      _devLessons.removeWhere((l) => l.id == id);
      return;
    }
    await supabase.from('lessons').delete().eq('id', id);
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
