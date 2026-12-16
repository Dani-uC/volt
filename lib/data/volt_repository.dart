import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../community/community_constants.dart' show kOwnerEmail;
import '../lessons/demo_lesson.dart';
import '../leaderboard/leagues.dart';
import '../lessons/lesson_localizer.dart';
import '../lessons/lesson_models.dart';
import '../localization/locale_controller.dart';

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

  /// Profile picture chosen during the offline dev session (not persisted).
  static String? avatarUrl;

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
  final String? avatarUrl;

  const Profile({
    required this.id,
    required this.displayName,
    required this.username,
    required this.xp,
    required this.streak,
    required this.level,
    this.avatarUrl,
  });

  factory Profile.fromMap(Map<String, dynamic> m) => Profile(
        id: m['id'] as String,
        displayName: _nonEmpty(m['display_name']) ??
            _nonEmpty(m['username']) ??
            VoltRepository.fallbackName(),
        username: (m['username'] as String?) ?? '',
        xp: (m['xp'] as num?)?.toInt() ?? 0,
        streak: _liveStreak(m),
        level: (m['level'] as num?)?.toInt() ?? 1,
        avatarUrl: m['avatar_url'] as String?,
      );

  /// The server only updates the streak when a lesson is completed, so a
  /// stored value is "alive" only while the learner was active today or
  /// yesterday (UTC days, the same boundary complete_lesson uses). Older
  /// than that, the streak is broken and shows as 0 until the next lesson.
  static int _liveStreak(Map<String, dynamic> m) {
    final stored = (m['streak'] as num?)?.toInt() ?? 0;
    if (!m.containsKey('last_active_date')) return stored; // column not migrated
    final raw = m['last_active_date'] as String?;
    if (stored <= 0 || raw == null) return 0;
    final last = DateTime.tryParse(raw);
    if (last == null) return stored;
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    final lastDay = DateTime.utc(last.year, last.month, last.day);
    return today.difference(lastDay).inDays <= 1 ? stored : 0;
  }
}

class LessonRow {
  final int id;
  final int position;
  final String title;
  final int minutes;
  final String? courseId;
  final String? moduleId;
  final String courseTitle;
  final String moduleTitle;
  final bool courseIsDefault;

  /// A module assessment (lesson content has "assessment": true).
  final bool assessment;
  final int passMark;

  const LessonRow({
    required this.id,
    required this.position,
    required this.title,
    required this.minutes,
    this.courseId,
    this.moduleId,
    this.courseTitle = '',
    this.moduleTitle = '',
    this.courseIsDefault = false,
    this.assessment = false,
    this.passMark = 70,
  });

  LessonRow withTitles({String? title, String? courseTitle, String? moduleTitle}) =>
      LessonRow(
        id: id,
        position: position,
        title: title ?? this.title,
        minutes: minutes,
        courseId: courseId,
        moduleId: moduleId,
        courseTitle: courseTitle ?? this.courseTitle,
        moduleTitle: moduleTitle ?? this.moduleTitle,
        courseIsDefault: courseIsDefault,
        assessment: assessment,
        passMark: passMark,
      );

  factory LessonRow.fromMap(Map<String, dynamic> m) {
    final course = m['courses'] is Map ? m['courses'] as Map : const {};
    final module = m['modules'] is Map ? m['modules'] as Map : const {};
    final content = m['content'] is Map ? m['content'] as Map : const {};
    return LessonRow(
      assessment: content['assessment'] == true,
      passMark: ((content['passMark'] as num?)?.toInt() ?? 70).clamp(1, 100),
      id: (m['id'] as num).toInt(),
      position: (m['position'] as num).toInt(),
      title: m['title'] as String,
      minutes: (m['minutes'] as num?)?.toInt() ?? 5,
      courseId: m['course_id'] as String?,
      moduleId: m['module_id'] as String?,
      courseTitle: (course['title'] as String?) ?? '',
      moduleTitle: (module['title'] as String?) ?? '',
      courseIsDefault: course['is_default'] == true,
    );
  }
}

class Ranker {
  final String id;
  final String name;
  final int xp;
  final String? avatarUrl;

  /// 1-based place in the whole ranking, when the source knows it.
  final int? rank;

  const Ranker(this.id, this.name, this.xp, [this.avatarUrl, this.rank]);

  Ranker withRank(int r) => Ranker(id, name, xp, avatarUrl, r);

  factory Ranker.fromMap(Map<String, dynamic> m) {
    final username = (m['username'] as String?) ?? '';
    final display = (m['display_name'] as String?) ?? '';
    final name = username.isNotEmpty
        ? username
        : (display.isNotEmpty ? display : 'learner');
    return Ranker(m['id'] as String, name, (m['xp'] as num?)?.toInt() ?? 0,
        m['avatar_url'] as String?, (m['rank'] as num?)?.toInt());
  }
}

/// The worldwide ranking as the app shows it: the first places, plus the
/// learners around the signed-in user when they are further down.
class WorldBoard {
  const WorldBoard(this.top, this.nearMe, this.myRank);

  /// Places 1..N, best first.
  final List<Ranker> top;

  /// The user's neighbourhood (a few places either side, user included),
  /// without anyone already in [top]. Empty when the user is in [top].
  final List<Ranker> nearMe;
  final int? myRank;

  /// Builds the board from the full ordered list (dev session, or the
  /// fallback when the server function isn't installed).
  factory WorldBoard.fromSorted(List<Ranker> sorted, String? myId,
      {int top = 15, int around = 3}) {
    final ranked = [
      for (var i = 0; i < sorted.length; i++) sorted[i].withRank(i + 1),
    ];
    final me = ranked.indexWhere((r) => r.id == myId);
    final head = ranked.take(top).toList();
    if (me < 0 || me < top) return WorldBoard(head, const [], me < 0 ? null : me + 1);
    final from = (me - around).clamp(top, ranked.length);
    final to = (me + around + 1).clamp(0, ranked.length);
    return WorldBoard(head, ranked.sublist(from, to), me + 1);
  }
}

/// What anyone may see of another learner. Built only from the public
/// profile columns; email and every role/admin flag stay out of it.
class PublicProfile {
  final String id;
  final String displayName;
  final String username;
  final int xp;
  final int streak;
  final int level;
  final String? avatarUrl;
  final DateTime? joined;
  final bool isOwn;

  const PublicProfile({
    required this.id,
    required this.displayName,
    required this.username,
    required this.xp,
    required this.streak,
    required this.level,
    this.avatarUrl,
    this.joined,
    this.isOwn = false,
  });

  factory PublicProfile.fromMap(Map<String, dynamic> m, {String? ownId}) {
    final p = Profile.fromMap(m);
    return PublicProfile(
      id: p.id,
      displayName: p.displayName,
      username: p.username,
      xp: p.xp,
      streak: p.streak,
      level: p.level,
      avatarUrl: p.avatarUrl,
      joined: DateTime.tryParse((m['created_at'] as String?) ?? ''),
      isOwn: ownId != null && ownId == p.id,
    );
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
/// What the signed-in account may do. Mirrors the server rules
/// (supabase/volt_structure_roles_xp.sql); the database enforces them, this
/// only decides what the app shows.
///
///  * OWNER         the app owner (confirmed [kOwnerEmail]). Everything.
///  * ADMIN         profiles.is_admin: owner-level lesson rights, no Admin Panel.
///  * PROFESSIONAL  approved + verified instructor: creates courses, modules
///                  and lessons, and manages only their own.
///  * STUDENT       everyone else.
class Access {
  final bool isOwner;
  final bool isAdminFlag;
  final String role;
  final bool isVerifiedPro;

  const Access({
    this.isOwner = false,
    this.isAdminFlag = false,
    this.role = 'student',
    this.isVerifiedPro = false,
  });

  bool get isProfessional => role == 'instructor' && isVerifiedPro;

  /// Sees and edits every lesson (not just their own).
  bool get seesAllLessons => isOwner || isAdminFlag;

  bool get canAuthorLessons => seesAllLessons || isProfessional;

  String get label => isOwner
      ? 'OWNER'
      : isAdminFlag
          ? 'ADMIN'
          : isProfessional
              ? 'PROFESSIONAL'
              : 'STUDENT';

  static bool get _emailIsOwner {
    final u = supabase.auth.currentUser;
    final email = u?.email;
    return email != null &&
        email.toLowerCase() == kOwnerEmail.toLowerCase() &&
        u?.emailConfirmedAt != null;
  }

  static Future<Access> fetch() async {
    if (DevSession.active.value) return const Access(isAdminFlag: true);
    final uid = VoltRepository.currentUserId;
    if (uid == null) return const Access();
    final owner = _emailIsOwner;
    try {
      final row = await supabase
          .from('profiles')
          .select('is_admin, role, is_verified_pro')
          .eq('id', uid)
          .maybeSingle();
      return Access(
        isOwner: owner,
        isAdminFlag: row?['is_admin'] == true,
        role: (row?['role'] as String?) ?? 'student',
        isVerifiedPro: row?['is_verified_pro'] == true,
      );
    } catch (_) {
      return Access(isOwner: owner); // columns not migrated yet, or offline
    }
  }
}

/// What the server did when a lesson was completed.
class LessonReward {
  final int awarded;
  final bool alreadyCompleted;
  final int totalXp;
  final int level;

  const LessonReward({
    required this.awarded,
    required this.alreadyCompleted,
    required this.totalXp,
    required this.level,
  });

  factory LessonReward.fromMap(Map<String, dynamic> m) => LessonReward(
        awarded: (m['awarded'] as num?)?.toInt() ?? 0,
        alreadyCompleted: m['already_completed'] == true,
        totalXp: (m['total_xp'] as num?)?.toInt() ?? 0,
        level: (m['level'] as num?)?.toInt() ?? 1,
      );
}

/// A finished lesson, for the "Lessons" tab on the profile.
class CompletedLesson {
  final int id;
  final String title;
  final String courseTitle;
  final int xp;
  final DateTime? completedAt;

  const CompletedLesson({
    required this.id,
    required this.title,
    required this.courseTitle,
    required this.xp,
    required this.completedAt,
  });
}

class VoltRepository {
  const VoltRepository._();

  static String? get currentUserId => DevSession.active.value
      ? DevSession.userId
      : supabase.auth.currentUser?.id;

  /// Best name we can show without the profiles row: the name given at
  /// sign-up (or by Google), else the part of the email before the @.
  static String fallbackName() {
    final u = supabase.auth.currentUser;
    final meta = u?.userMetadata ?? const <String, dynamic>{};
    return _nonEmpty(meta['full_name']) ??
        _nonEmpty(meta['name']) ??
        _nonEmpty(u?.email?.split('@').first) ??
        'Learner';
  }

  /// Bumped after something changes the learner's progress (a lesson was
  /// completed). The Learn and Profile tabs listen and reload, because the
  /// tabs stay alive in the bottom navigation.
  static final ValueNotifier<int> progressRevision = ValueNotifier<int>(0);

  // ---- profile -----------------------------------------------------
  static Future<Profile?> fetchOwnProfile() async {
    if (DevSession.active.value) {
      return Profile(
        id: DevSession.userId,
        displayName: 'Daniel',
        username: 'you',
        xp: 4290,
        streak: 12,
        level: 6,
        avatarUrl: DevSession.avatarUrl,
      );
    }
    final uid = currentUserId;
    if (uid == null) return null;
    final row =
        await supabase.from('profiles').select().eq('id', uid).maybeSingle();
    if (row == null) {
      // No profiles row (the sign-up trigger didn't run for this account).
      // Still show the learner's own name; volt_profile_names_fix.sql
      // creates the missing row.
      if (kDebugMode) debugPrint('[volt-profile] no profiles row for $uid');
      return Profile(
        id: uid,
        displayName: fallbackName(),
        username: '',
        xp: 0,
        streak: 0,
        level: 1,
      );
    }
    return Profile.fromMap(row);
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
    Future<List<Map<String, dynamic>>> run(String cols) => supabase
        .from('profiles')
        .select(cols)
        .order('xp', ascending: false)
        .limit(limit);
    try {
      return (await run('id, username, display_name, xp, avatar_url'))
          .map(Ranker.fromMap)
          .toList();
    } catch (_) {
      // avatar_url not migrated yet: rank without pictures.
      return (await run('id, username, display_name, xp'))
          .map(Ranker.fromMap)
          .toList();
    }
  }

  /// First [top] places worldwide, plus the user's surroundings.
  static Future<WorldBoard> fetchWorldBoard(
      {int top = 15, int around = 3}) async {
    final me = currentUserId;
    if (DevSession.active.value) {
      return WorldBoard.fromSorted(await fetchLeaderboard(), me,
          top: top, around: around);
    }
    try {
      // volt_world_board (volt_world_ranking.sql) ranks the whole table on
      // the server and returns just the rows needed.
      final rows = await supabase.rpc('volt_world_board',
          params: {'p_top': top, 'p_around': around}) as List;
      final all = [
        for (final r in rows) Ranker.fromMap(Map<String, dynamic>.from(r as Map)),
      ]..sort((a, b) => (a.rank ?? 0).compareTo(b.rank ?? 0));
      final head = all.where((r) => (r.rank ?? 1 << 30) <= top).toList();
      final near = all.where((r) => (r.rank ?? 0) > top).toList();
      final mine = all.where((r) => r.id == me).map((r) => r.rank).firstOrNull;
      return WorldBoard(head, near, mine);
    } catch (e) {
      if (kDebugMode) debugPrint('[leaderboard] volt_world_board failed: $e');
      // Function not installed yet: rank the first 500 locally.
      return WorldBoard.fromSorted(await fetchLeaderboard(limit: 500), me,
          top: top, around: around);
    }
  }

  /// Everyone whose XP falls inside league [index], best first.
  static Future<List<Ranker>> fetchLeagueBoard(int index,
      {int limit = 50}) async {
    final min = kLeagues[index].minXp;
    final max = leagueMaxXp(index);
    if (DevSession.active.value) {
      final all = await fetchLeaderboard();
      return all
          .where((r) => r.xp >= min && (max == null || r.xp < max))
          .toList();
    }
    Future<List<Map<String, dynamic>>> run(String cols) {
      var q = supabase.from('profiles').select(cols).gte('xp', min);
      if (max != null) q = q.lt('xp', max);
      return q.order('xp', ascending: false).limit(limit);
    }

    try {
      return (await run('id, username, display_name, xp, avatar_url'))
          .map(Ranker.fromMap)
          .toList();
    } catch (_) {
      return (await run('id, username, display_name, xp'))
          .map(Ranker.fromMap)
          .toList();
    }
  }

  /// Keys of the badges [userId] has earned (read-only; user_badges is
  /// readable by signed-in users, see volt_module_badges.sql).
  static Future<Set<String>> fetchBadgeKeysFor(String userId) async {
    if (DevSession.active.value) return {'first_spark', 'curious_mind'};
    final rows = await supabase
        .from('user_badges')
        .select('badges(key)')
        .eq('user_id', userId);
    final out = <String>{};
    for (final r in rows) {
      final b = r['badges'];
      if (b is Map && b['key'] is String) out.add(b['key'] as String);
    }
    return out;
  }

  /// Read-only view of another learner (RLS lets every signed-in user read
  /// profiles; only the public fields are copied out).
  static Future<PublicProfile?> fetchPublicProfile(String id) async {
    if (DevSession.active.value) {
      final all = await fetchLeaderboard();
      for (final r in all) {
        if (r.id == id) {
          return PublicProfile(
            id: r.id,
            displayName: r.name,
            username: r.name,
            xp: r.xp,
            streak: 3 + r.xp % 17,
            level: 1 + r.xp ~/ 700,
            isOwn: r.id == DevSession.userId,
          );
        }
      }
      return null;
    }
    final row =
        await supabase.from('profiles').select().eq('id', id).maybeSingle();
    if (row == null) return null;
    return PublicProfile.fromMap(row, ownId: currentUserId);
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
        )
          ..courseId = 'dev-course'
          ..moduleId = 'dev-module'
          ..courseTitle = 'Volt Fundamentals'
          ..moduleTitle = 'Getting started',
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
            courseId: l.courseId ?? 'dev-course',
            moduleId: l.moduleId ?? 'dev-module',
            courseTitle: l.courseTitle ?? 'Volt Fundamentals',
            moduleTitle: l.moduleTitle ?? 'Getting started',
            courseIsDefault: (l.courseId ?? 'dev-course') == 'dev-course',
            assessment: l.assessment,
            passMark: l.passMark,
          ),
      ];
    }
    final rows = await supabase
        .from('lessons')
        .select('*, courses(title, is_default), modules(title)')
        .eq('published', true)
        .order('position');
    return _localizeRows(rows.map(LessonRow.fromMap).toList());
  }

  // ---- localization ------------------------------------------------------
  // Translations are optional overlays: anything missing, unpublished or
  // failing to load falls back to the English canonical content.

  static String get _lang => localeController.languageCode;

  static Future<List<LessonRow>> _localizeRows(List<LessonRow> rows) async {
    final lang = _lang;
    if (lang == kFallbackLocale.languageCode || rows.isEmpty) return rows;
    try {
      final lessonIds = [for (final r in rows) r.id];
      final courseIds = {
        for (final r in rows)
          if (r.courseId != null) r.courseId!,
      }.toList();
      final moduleIds = {
        for (final r in rows)
          if (r.moduleId != null) r.moduleId!,
      }.toList();
      final results = await Future.wait([
        supabase
            .from('lesson_translations')
            .select('lesson_id, title')
            .eq('locale', lang)
            .eq('status', 'published')
            .inFilter('lesson_id', lessonIds),
        supabase
            .from('course_translations')
            .select('course_id, title')
            .eq('locale', lang)
            .eq('status', 'published')
            .inFilter('course_id', courseIds),
        supabase
            .from('module_translations')
            .select('module_id, title')
            .eq('locale', lang)
            .eq('status', 'published')
            .inFilter('module_id', moduleIds),
      ]);
      Map<Object, String> titles(List<dynamic> list, String key) => {
        for (final m in list) m[key] as Object: (m['title'] as String?) ?? '',
      };
      final lessonT = titles(results[0], 'lesson_id');
      final courseT = titles(results[1], 'course_id');
      final moduleT = titles(results[2], 'module_id');
      String? pick(Map<Object, String> m, Object? id) {
        final t = id == null ? null : m[id];
        return (t == null || t.trim().isEmpty) ? null : t;
      }

      return [
        for (final r in rows)
          r.withTitles(
            title: pick(lessonT, r.id),
            courseTitle: pick(courseT, r.courseId),
            moduleTitle: pick(moduleT, r.moduleId),
          ),
      ];
    } catch (e) {
      debugPrint('Volt: translations unavailable, using English ($e)');
      return rows;
    }
  }

  /// Published translation row for a lesson in the current language, or null.
  static Future<Map<String, dynamic>?> _fetchLessonTranslation(int id) async {
    final lang = _lang;
    if (lang == kFallbackLocale.languageCode) return null;
    try {
      return await supabase
          .from('lesson_translations')
          .select('title, content')
          .eq('lesson_id', id)
          .eq('locale', lang)
          .eq('status', 'published')
          .maybeSingle();
    } catch (e) {
      debugPrint('Volt: lesson translation unavailable ($e)');
      return null;
    }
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
    if (row == null) return null;
    final tr = await _fetchLessonTranslation(id);
    return tr == null ? _lessonFromRow(row) : _localizedLesson(row, tr);
  }

  /// Canonical lesson with the translated text laid over it. Circuits,
  /// answers, scoring and step structure always come from the English row.
  static Lesson _localizedLesson(
    Map<String, dynamic> row,
    Map<String, dynamic> tr,
  ) {
    final raw = row['content'];
    final canonical =
        raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final overlay = tr['content'] is Map
        ? Map<String, dynamic>.from(tr['content'] as Map)
        : <String, dynamic>{};
    final merged = Map<String, dynamic>.from(row)
      ..['content'] = mergeLessonOverlay(canonical, overlay);
    final lesson = _lessonFromRow(merged);
    final t = (tr['title'] as String?)?.trim();
    if (t != null && t.isNotEmpty) lesson.title = t;
    return lesson;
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
    lesson.courseId = r['course_id'] as String?;
    lesson.moduleId = r['module_id'] as String?;
    lesson.ownerId = r['owner_id'] as String?;
    final course = r['courses'];
    final module = r['modules'];
    if (course is Map) lesson.courseTitle = course['title'] as String?;
    if (module is Map) lesson.moduleTitle = module['title'] as String?;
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

  /// The lessons the signed-in author can manage, drafts included: every
  /// lesson for the owner / admins, only their own for a professional.
  static Future<List<Lesson>> fetchAllLessons() async {
    if (DevSession.active.value) {
      return List<Lesson>.of(_devLessons)
        ..sort((a, b) => a.order.compareTo(b.order));
    }
    final access = await Access.fetch();
    final uid = currentUserId;
    final base =
        supabase.from('lessons').select('*, courses(title), modules(title)');
    final rows = await (access.seesAllLessons || uid == null
            ? base
            : base.eq('owner_id', uid))
        .order('position');
    return rows.map(_lessonFromRow).toList();
  }

  /// Inserts or updates [lesson] (including its published flag). A lesson
  /// must belong to a course and a module: the database refuses it otherwise.
  static Future<Lesson> saveLesson(Lesson lesson) async {
    if (!lesson.hasPlace) {
      throw StateError(
        'Choose the course and the module this lesson belongs to first.',
      );
    }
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
      'course_id': lesson.courseId,
      'module_id': lesson.moduleId,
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
          'Another lesson in this course already uses order ${lesson.order}. '
          'Pick a different Order number.',
        );
      }
      if (e.code == '42501') {
        throw StateError(
          'You can only create and edit lessons in your own courses.',
        );
      }
      if (e.code == '23502' || e.code == '23514') {
        throw StateError(e.message);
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

  /// Records one assessment attempt (score is checked against the lesson's
  /// pass mark on the server). A passed attempt is what lets
  /// `complete_lesson` accept an assessment.
  static Future<bool> recordAssessmentAttempt(
    int lessonId, {
    required int correct,
    required int total,
  }) async {
    if (DevSession.active.value) return true;
    final res = await supabase.rpc('record_assessment_attempt', params: {
      'p_lesson_id': lessonId,
      'p_correct': correct,
      'p_total': total,
    });
    return res == true;
  }

  /// Lessons this app session saw `complete_lesson` succeed for, per user.
  /// Merged into [fetchCompletedLessonIds] so the Learn screen shows a lesson
  /// as done straight away, even if a read races the write.
  static final Map<String, Set<int>> _justCompleted = {};

  static Future<Set<int>> fetchCompletedLessonIds() async {
    if (DevSession.active.value) return {1, 2, 3};
    final uid = currentUserId;
    if (uid == null) return <int>{};
    final rows = await supabase
        .from('lesson_progress')
        .select('lesson_id')
        .eq('user_id', uid);
    return {
      ...rows.map((r) => (r['lesson_id'] as num).toInt()),
      ...?_justCompleted[uid],
    };
  }

  /// Marks a lesson complete. The server awards the lesson's own XP (capped
  /// at 100) and returns what happened; null in the offline dev session, or
  /// if the database still has the old `complete_lesson` that returns nothing.
  static Future<LessonReward?> completeLesson(int lessonId) async {
    if (DevSession.active.value) return null; // dev session: nothing is saved
    final res =
        await supabase.rpc('complete_lesson', params: {'p_lesson_id': lessonId});
    final uid = currentUserId;
    if (uid != null) (_justCompleted[uid] ??= <int>{}).add(lessonId);
    progressRevision.value++;
    if (kDebugMode) debugPrint('[volt-refresh] complete_lesson done -> progress #${progressRevision.value}');
    if (res is Map) return LessonReward.fromMap(Map<String, dynamic>.from(res));
    return null;
  }

  /// Finished lessons, newest first (profile > Lessons tab).
  static Future<List<CompletedLesson>> fetchCompletedLessons() async {
    if (DevSession.active.value) {
      return [
        for (final l in _devLessons.where((l) => const {1, 2, 3}.contains(l.id)))
          CompletedLesson(
            id: l.id!,
            title: l.title,
            courseTitle: 'Volt Fundamentals',
            xp: l.xp,
            completedAt: DateTime.now().subtract(Duration(days: l.id!)),
          ),
      ];
    }
    final uid = currentUserId;
    if (uid == null) return const [];
    final rows = await supabase
        .from('lesson_progress')
        .select('lesson_id, completed_at, lessons(id, title, xp:content->>xp, courses(title))')
        .eq('user_id', uid)
        .order('completed_at', ascending: false);
    final out = <CompletedLesson>[];
    for (final r in rows) {
      final l = r['lessons'];
      if (l is! Map) continue; // lesson was deleted or is hidden now
      final course = l['courses'];
      final rawXp = int.tryParse('${l['xp']}') ?? 10;
      out.add(
        CompletedLesson(
          id: (l['id'] as num).toInt(),
          title: (l['title'] as String?) ?? 'Lesson',
          courseTitle: course is Map ? (course['title'] as String? ?? '') : '',
          xp: rawXp.clamp(0, 100),
          completedAt: DateTime.tryParse('${r['completed_at']}')?.toLocal(),
        ),
      );
    }
    return out;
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

/// The value as trimmed text, or null when it is missing or blank.
String? _nonEmpty(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}
