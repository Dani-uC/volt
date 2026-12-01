import 'package:material_ui/material_ui.dart';

import '../community/community_widgets.dart' show PickerField, showPickerSheet;
import '../data/course_repository.dart';
import '../lessons/lesson_ui.dart';
import '../theme/app_theme.dart';
import 'admin_widgets.dart';

const _kNew = '__new__';

/// "Course" + "Module" selector for the lesson editors. A lesson cannot be
/// saved without both, so the author either picks existing ones or creates
/// them right here (a brand-new course gets its first module at the same
/// time, so course -> module -> lesson can all be started from this screen).
class CourseModulePicker extends StatefulWidget {
  const CourseModulePicker({
    super.key,
    required this.courseId,
    required this.moduleId,
    required this.onChanged,
    this.courseTitle,
    this.moduleTitle,
  });

  final String? courseId;
  final String? moduleId;

  /// Names to show before the lists have loaded (when editing a lesson).
  final String? courseTitle;
  final String? moduleTitle;

  final void Function(Course course, CourseModule module) onChanged;

  @override
  State<CourseModulePicker> createState() => _CourseModulePickerState();
}

class _CourseModulePickerState extends State<CourseModulePicker> {
  List<Course> _courses = [];
  List<CourseModule> _modules = [];
  Course? _course;
  CourseModule? _module;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final courses = await CourseRepository.fetchManageable();
      Course? course;
      for (final c in courses) {
        if (c.id == widget.courseId) course = c;
      }
      var modules = <CourseModule>[];
      CourseModule? module;
      if (course != null) {
        modules = await CourseRepository.fetchModules(course.id);
        for (final m in modules) {
          if (m.id == widget.moduleId) module = m;
        }
      }
      if (!mounted) return;
      setState(() {
        _courses = courses;
        _course = course;
        _modules = modules;
        _module = module;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = "Couldn't load your courses. Check your connection.";
      });
    }
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  String _msg(Object e) => e is StateError ? e.message : '$e';

  Future<void> _pickCourse() async {
    final r = await showPickerSheet<String>(
      context,
      title: 'Course',
      selected: _course?.id,
      options: [
        for (final c in _courses) (c.title, c.id),
        ('+ Create a new course', _kNew),
      ],
    );
    if (r == null) return;
    if (r.value == _kNew) {
      await _createCourse();
      return;
    }
    final course = _courses.firstWhere((c) => c.id == r.value);
    try {
      final modules = await CourseRepository.fetchModules(course.id);
      if (!mounted) return;
      setState(() {
        _course = course;
        _modules = modules;
        _module = modules.length == 1 ? modules.first : null;
      });
      if (modules.isEmpty) {
        _toast('This course has no modules yet. Add one.');
        await _createModule();
      } else if (modules.length == 1) {
        widget.onChanged(course, modules.first);
      } else {
        // Several modules: the author must choose one.
        await _pickModule();
      }
    } catch (e) {
      _toast("Couldn't load the modules.");
    }
  }

  Future<void> _pickModule() async {
    final course = _course;
    if (course == null) return;
    final r = await showPickerSheet<String>(
      context,
      title: 'Module in ${course.title}',
      selected: _module?.id,
      options: [
        for (final m in _modules) (m.title, m.id),
        ('+ Add a new module', _kNew),
      ],
    );
    if (r == null) return;
    if (r.value == _kNew) {
      await _createModule();
      return;
    }
    final module = _modules.firstWhere((m) => m.id == r.value);
    setState(() => _module = module);
    widget.onChanged(course, module);
  }

  /// New course + its first module, in one dialog.
  Future<void> _createCourse() async {
    final title = TextEditingController();
    final desc = TextEditingController();
    final module = TextEditingController(text: 'Module 1');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: LessonColors.panel,
        title: const Text('New course'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AdminLabel('Course title'),
              TextField(
                controller: title,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: adminDecoration(hint: 'e.g. Op-amps in practice'),
              ),
              const AdminLabel('Short description (optional)'),
              TextField(
                controller: desc,
                maxLines: 2,
                textCapitalization: TextCapitalization.sentences,
                decoration: adminDecoration(),
              ),
              const AdminLabel('First module'),
              TextField(
                controller: module,
                textCapitalization: TextCapitalization.sentences,
                decoration: adminDecoration(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    final t = title.text, d = desc.text, m = module.text;
    // Do NOT dispose the controllers here: showDialog completes while the
    // dialog's closing animation is still running, and its TextFields are still
    // mounted. Disposing now trips Flutter's '_dependents.isEmpty' assertion.
    // Unlisted controllers are simply garbage-collected.
    if (ok != true) return;
    try {
      final course = await CourseRepository.createCourse(
        title: t,
        description: d,
      );
      final mod = await CourseRepository.createModule(
        courseId: course.id,
        title: m.trim().isEmpty ? 'Module 1' : m,
      );
      if (!mounted) return;
      setState(() {
        _courses = [..._courses, course];
        _course = course;
        _modules = [mod];
        _module = mod;
      });
      widget.onChanged(course, mod);
      _toast('Created "${course.title}" with its first module.');
    } catch (e) {
      _toast(_msg(e));
    }
  }

  Future<void> _createModule() async {
    final course = _course;
    if (course == null) return;
    final title = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: LessonColors.panel,
        title: Text('New module in ${course.title}'),
        content: TextField(
          controller: title,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: adminDecoration(hint: 'e.g. Ohm and Kirchhoff'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final t = title.text;
    // Do NOT dispose the controllers here: showDialog completes while the
    // dialog's closing animation is still running, and its TextFields are still
    // mounted. Disposing now trips Flutter's '_dependents.isEmpty' assertion.
    // Unlisted controllers are simply garbage-collected.
    if (ok != true) return;
    try {
      final mod = await CourseRepository.createModule(
        courseId: course.id,
        title: t,
      );
      if (!mounted) return;
      setState(() {
        _modules = [..._modules, mod];
        _module = mod;
      });
      widget.onChanged(course, mod);
    } catch (e) {
      _toast(_msg(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final courseText = _course?.title ??
        (_loading ? (widget.courseTitle ?? 'Loading…') : 'Choose a course');
    final moduleText = _module?.title ??
        (_course == null
            ? (_loading ? (widget.moduleTitle ?? 'Loading…') : 'Choose a course first')
            : 'Choose a module');
    final missing = !_loading && (_course == null || _module == null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PickerField(
          label: 'COURSE',
          value: courseText,
          onTap: _loading ? null : _pickCourse,
        ),
        const SizedBox(height: 10),
        PickerField(
          label: 'MODULE',
          value: moduleText,
          onTap: (_loading || _course == null) ? null : _pickModule,
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(_error!,
              style: const TextStyle(color: LessonColors.wrong, fontSize: 12)),
        ] else if (missing) ...[
          const SizedBox(height: 6),
          const Text(
            'Every lesson must belong to a module inside a course.',
            style: TextStyle(color: AppColors.amber, fontSize: 12),
          ),
        ],
      ],
    );
  }
}
