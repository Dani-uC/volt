import 'package:supabase_flutter/supabase_flutter.dart';

import 'volt_repository.dart';

class Course {
  final String id;
  final String title;
  final String description;
  final bool isDefault;
  const Course({
    required this.id,
    required this.title,
    this.description = '',
    this.isDefault = false,
  });

  factory Course.fromMap(Map<String, dynamic> m) => Course(
        id: m['id'] as String,
        title: (m['title'] as String?) ?? '',
        description: (m['description'] as String?) ?? '',
        isDefault: m['is_default'] == true,
      );
}

class CourseModule {
  final String id;
  final String courseId;
  final String title;
  final int position;
  const CourseModule({
    required this.id,
    required this.courseId,
    required this.title,
    this.position = 0,
  });

  factory CourseModule.fromMap(Map<String, dynamic> m) => CourseModule(
        id: m['id'] as String,
        courseId: m['course_id'] as String,
        title: (m['title'] as String?) ?? '',
        position: (m['position'] as num?)?.toInt() ?? 0,
      );
}

/// Courses and modules that lessons live in:  course -> module -> lesson.
/// The owner and admins manage every course; a professional only their own
/// (row-level security enforces this on the server).
class CourseRepository {
  const CourseRepository._();

  // ---- offline dev session ------------------------------------------
  static const devCourseId = 'dev-course';
  static const devModuleId = 'dev-module';
  static final List<Course> _devCourses = [
    const Course(
      id: devCourseId,
      title: 'Volt Fundamentals',
      description: 'The core Volt learning path.',
      isDefault: true,
    ),
  ];
  static final List<CourseModule> _devModules = [
    const CourseModule(
      id: devModuleId,
      courseId: devCourseId,
      title: 'Getting started',
    ),
  ];
  static int _devN = 0;

  static bool get _dev => DevSession.active.value;

  static StateError _friendly(PostgrestException e, String what) {
    if (e.code == '42501') {
      return StateError(
        "You don't have permission to $what. Only the owner and approved "
        'professionals can create courses and modules.',
      );
    }
    return StateError(e.message);
  }

  /// Courses the signed-in user may add lessons to.
  static Future<List<Course>> fetchManageable() async {
    if (_dev) return List.of(_devCourses);
    final access = await Access.fetch();
    final base = supabase
        .from('courses')
        .select('id, title, description, is_default, owner_id');
    final uid = VoltRepository.currentUserId;
    final rows = await (access.seesAllLessons || uid == null
            ? base
            : base.eq('owner_id', uid))
        .order('created_at');
    return rows.map(Course.fromMap).toList();
  }

  static Future<List<CourseModule>> fetchModules(String courseId) async {
    if (_dev) {
      return _devModules.where((m) => m.courseId == courseId).toList();
    }
    final rows = await supabase
        .from('modules')
        .select('id, course_id, title, position')
        .eq('course_id', courseId)
        .order('position');
    return rows.map(CourseModule.fromMap).toList();
  }

  /// Creates a course. Its community space is created by a database trigger.
  static Future<Course> createCourse({
    required String title,
    String description = '',
  }) async {
    final t = title.trim();
    if (t.isEmpty) throw StateError('Give the course a title.');
    if (_dev) {
      final c = Course(
        id: 'dev-course-${_devN++}',
        title: t,
        description: description.trim(),
      );
      _devCourses.add(c);
      return c;
    }
    try {
      final row = await supabase
          .from('courses')
          .insert({'title': t, 'description': description.trim()})
          .select('id, title, description, is_default')
          .single();
      return Course.fromMap(row);
    } on PostgrestException catch (e) {
      throw _friendly(e, 'create courses');
    }
  }

  static Future<CourseModule> createModule({
    required String courseId,
    required String title,
  }) async {
    final t = title.trim();
    if (t.isEmpty) throw StateError('Give the module a title.');
    if (_dev) {
      final m = CourseModule(
        id: 'dev-module-${_devN++}',
        courseId: courseId,
        title: t,
        position: _devModules.where((x) => x.courseId == courseId).length,
      );
      _devModules.add(m);
      return m;
    }
    try {
      final existing = await fetchModules(courseId);
      final next = existing.isEmpty
          ? 0
          : existing.map((m) => m.position).reduce((a, b) => a > b ? a : b) + 1;
      final row = await supabase
          .from('modules')
          .insert({'course_id': courseId, 'title': t, 'position': next})
          .select('id, course_id, title, position')
          .single();
      return CourseModule.fromMap(row);
    } on PostgrestException catch (e) {
      throw _friendly(e, 'add modules to this course');
    }
  }

  /// The next free lesson order inside [courseId] (orders are per course).
  static Future<int> nextLessonOrder(String courseId) async {
    if (_dev) {
      final all = await VoltRepository.fetchAllLessons();
      final orders = [
        for (final l in all)
          if ((l.courseId ?? devCourseId) == courseId) l.order,
      ];
      return orders.isEmpty ? 1 : orders.reduce((a, b) => a > b ? a : b) + 1;
    }
    final rows = await supabase
        .from('lessons')
        .select('position')
        .eq('course_id', courseId)
        .order('position', ascending: false)
        .limit(1);
    if (rows.isEmpty) return 1;
    return (rows.first['position'] as num).toInt() + 1;
  }
}
