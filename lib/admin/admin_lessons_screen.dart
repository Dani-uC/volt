import 'package:material_ui/material_ui.dart';

import '../data/course_repository.dart';
import '../data/volt_repository.dart';
import '../lessons/demo_lesson.dart';
import '../lessons/lesson_models.dart';
import '../lessons/lesson_player_screen.dart';
import '../lessons/lesson_ui.dart';
import '../theme/app_theme.dart';
import '../widget/async_states.dart';
import 'course_module_picker.dart';
import 'lesson_editor_screen.dart';
import 'upload_lesson_screen.dart';

enum _Filter { all, drafts, published }

/// A1 · Lessons manager. Reached from Profile → "Admin · Lessons" (owner /
/// admin: every lesson) or "Professional · My lessons" (verified
/// professionals: only their own). See supabase/volt_structure_roles_xp.sql.
class AdminLessonsScreen extends StatefulWidget {
  const AdminLessonsScreen({super.key});

  @override
  State<AdminLessonsScreen> createState() => _AdminLessonsScreenState();
}

class _AdminLessonsScreenState extends State<AdminLessonsScreen> {
  late Future<List<Lesson>> _future = VoltRepository.fetchAllLessons();
  late final Future<Access> _access = Access.fetch();
  _Filter _filter = _Filter.all;
  String _query = '';

  void _reload() {
    if (!mounted) return;
    setState(() => _future = VoltRepository.fetchAllLessons());
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    _reload();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// The course and module are chosen inside the editor (required to save);
  /// the suggested order is filled in as soon as a course is picked.
  Future<void> _newLesson() async {
    await _open(LessonEditorScreen(lesson: Lesson(title: 'Untitled lesson')));
  }

  Future<void> _addDemo() async {
    Course? course;
    CourseModule? module;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: LessonColors.panel,
          title: const Text('Add the demo lesson to…'),
          content: SingleChildScrollView(
            child: CourseModulePicker(
              courseId: null,
              moduleId: null,
              onChanged: (c, m) => setLocal(() {
                course = c;
                module = m;
              }),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: course != null && module != null
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || course == null || module == null) return;
    final demo = buildDemoLesson();
    demo.published = false;
    demo.courseId = course!.id;
    demo.moduleId = module!.id;
    demo.courseTitle = course!.title;
    demo.moduleTitle = module!.title;
    try {
      demo.order = await CourseRepository.nextLessonOrder(course!.id);
      await VoltRepository.saveLesson(demo);
      _toast("Demo lesson \"${demo.title}\" added as a draft.");
      _reload();
    } catch (e) {
      _toast(e is StateError ? e.message : '$e');
    }
  }

  Future<void> _togglePublish(Lesson l) async {
    if (!l.published) {
      final checks = validateLesson(l);
      if (hasBlockingErrors(checks)) {
        _toast('Fix the errors in "${l.title}" before publishing.');
        return;
      }
    }
    l.published = !l.published;
    try {
      await VoltRepository.saveLesson(l);
      _toast(l.published ? 'Published "${l.title}".' : 'Moved "${l.title}" to drafts.');
    } catch (e) {
      l.published = !l.published;
      _toast('$e');
    }
    _reload();
  }

  Future<void> _delete(Lesson l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: LessonColors.panel,
        title: Text('Delete "${l.title}"?'),
        content: const Text(
          'This removes the lesson for everyone, including learners who '
          'already completed it. This cannot be undone.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: LessonColors.wrong)),
          ),
        ],
      ),
    );
    if (ok != true || l.id == null) return;
    try {
      await VoltRepository.deleteLesson(l.id!);
    } catch (e) {
      _toast('$e');
    }
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lessons'),
        actions: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: LessonColors.draftBg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: FutureBuilder<Access>(
                future: _access,
                builder: (context, snap) => Text(
                  snap.data?.label ?? 'ADMIN',
                  style: const TextStyle(
                    color: AppColors.amber,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                  ),
                ),
              ),
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'demo') _addDemo();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'demo', child: Text("Add demo lesson (Ohm's law)")),
            ],
          ),
        ],
      ),
      body: FutureBuilder<List<Lesson>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ErrorView(
              onRetry: _reload,
              message:
                  "Couldn't load lessons. If this is the first time, run "
                  'supabase/lessons_admin.sql in the Supabase SQL editor.',
            );
          }
          if (!snapshot.hasData) return const LoadingView();
          final all = snapshot.data!;
          final flagged = all
              .where((l) => hasBlockingErrors(validateLesson(l)))
              .length;
          final shown = all.where((l) {
            if (_filter == _Filter.drafts && l.published) return false;
            if (_filter == _Filter.published && !l.published) return false;
            final q = _query.trim().toLowerCase();
            return q.isEmpty ||
                l.title.toLowerCase().contains(q) ||
                l.path.toLowerCase().contains(q) ||
                (l.courseTitle ?? '').toLowerCase().contains(q) ||
                (l.moduleTitle ?? '').toLowerCase().contains(q);
          }).toList();

          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  children: [
                    Row(
                      children: [
                        _Stat('${all.where((l) => l.published).length}', 'Published'),
                        const SizedBox(width: 10),
                        _Stat('${all.where((l) => !l.published).length}', 'Drafts'),
                        const SizedBox(width: 10),
                        _Stat('$flagged', 'Flagged'),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        hintText: 'Search lessons',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        fillColor: LessonColors.panel,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: LessonColors.line, width: 1.5),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: LessonColors.line, width: 1.5),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _Segmented<_Filter>(
                      value: _filter,
                      options: const {
                        _Filter.all: 'All',
                        _Filter.drafts: 'Drafts',
                        _Filter.published: 'Published',
                      },
                      onChanged: (v) => setState(() => _filter = v),
                    ),
                    const SizedBox(height: 14),
                    if (shown.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text(
                            'No lessons here yet.\nTap NEW LESSON and pick (or create) a course and module,\nor use ⋮ → Add demo lesson.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        ),
                      ),
                    for (final l in shown) ...[
                      _LessonRowTile(
                        lesson: l,
                        flagged: hasBlockingErrors(validateLesson(l)),
                        onTap: () => _open(LessonEditorScreen(lesson: l)),
                        onMenu: (v) {
                          switch (v) {
                            case 'edit':
                              _open(LessonEditorScreen(lesson: l));
                            case 'preview':
                              if (l.steps.isEmpty) {
                                _toast('This lesson has no steps yet.');
                              } else {
                                _open(LessonPlayerScreen(lesson: l, preview: true));
                              }
                            case 'publish':
                              _togglePublish(l);
                            case 'delete':
                              _delete(l);
                          }
                        },
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: const BoxDecoration(
                  color: LessonColors.deep,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      Expanded(
                        child: LessonButton(
                          label: 'UPLOAD JSON',
                          outlined: true,
                          onPressed: () => _open(const UploadLessonScreen()),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: LessonButton(
                          label: 'NEW LESSON',
                          onPressed: _newLesson,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
    child: LessonCard(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
        ],
      ),
    ),
  );
}

/// Pill-style segmented control used across the admin screens.
class _Segmented<T> extends StatelessWidget {
  const _Segmented({required this.value, required this.options, required this.onChanged});
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: LessonColors.panel,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: LessonColors.line, width: 1.5),
    ),
    child: Row(
      children: [
        for (final e in options.entries)
          Expanded(
            child: GestureDetector(
              onTap: () => onChanged(e.key),
              child: Container(
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: e.key == value ? AppColors.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  e.value,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: e.key == value
                        ? const Color(0xFF04201A)
                        : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Shared with the editors.
Widget adminSegmented<T>({
  required T value,
  required Map<T, String> options,
  required ValueChanged<T> onChanged,
}) => _Segmented<T>(value: value, options: options, onChanged: onChanged);

class _LessonRowTile extends StatelessWidget {
  const _LessonRowTile({
    required this.lesson,
    required this.flagged,
    required this.onTap,
    required this.onMenu,
  });

  final Lesson lesson;
  final bool flagged;
  final VoidCallback onTap;
  final ValueChanged<String> onMenu;

  @override
  Widget build(BuildContext context) {
    final pub = lesson.published;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: LessonCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 6, 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lesson.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${lesson.courseTitle ?? 'No course'} › ${lesson.moduleTitle ?? 'No module'}\n'
                      '${lesson.steps.length} steps · #${lesson.order}',
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (flagged)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: Icon(Icons.flag_rounded, size: 18, color: LessonColors.wrong),
                ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: pub ? LessonColors.correctBg : LessonColors.draftBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  pub ? 'Published' : 'Draft',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: pub ? AppColors.accent : AppColors.amber,
                  ),
                ),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded, color: AppColors.textSecondary),
                onSelected: onMenu,
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Edit')),
                  const PopupMenuItem(value: 'preview', child: Text('Preview')),
                  PopupMenuItem(
                    value: 'publish',
                    child: Text(pub ? 'Unpublish' : 'Publish'),
                  ),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
