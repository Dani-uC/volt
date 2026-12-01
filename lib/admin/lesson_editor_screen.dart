import 'package:material_ui/material_ui.dart';

import '../data/course_repository.dart';
import '../data/volt_repository.dart';
import '../lessons/lesson_models.dart';
import '../lessons/lesson_player_screen.dart';
import '../lessons/lesson_ui.dart';
import '../theme/app_theme.dart';
import 'admin_widgets.dart';
import 'course_module_picker.dart';
import 'step_editor_screen.dart';

/// A2 · Lesson editor. Works on a private copy of the lesson; nothing reaches
/// the database until SAVE DRAFT or PUBLISH.
class LessonEditorScreen extends StatefulWidget {
  const LessonEditorScreen({super.key, required this.lesson});
  final Lesson lesson;

  @override
  State<LessonEditorScreen> createState() => _LessonEditorScreenState();
}

class _LessonEditorScreenState extends State<LessonEditorScreen> {
  late final Lesson _lesson = Lesson.fromContentJson(
    widget.lesson.toContentJson(),
    id: widget.lesson.id,
    published: widget.lesson.published,
  )
    ..order = widget.lesson.order
    ..courseId = widget.lesson.courseId
    ..moduleId = widget.lesson.moduleId
    ..courseTitle = widget.lesson.courseTitle
    ..moduleTitle = widget.lesson.moduleTitle
    ..ownerId = widget.lesson.ownerId;

  bool _dirty = false;
  bool _saving = false;
  int _orderRev = 0; // bumps to refresh the Order field after a course change

  void _touch(VoidCallback change) => setState(() {
    change();
    _dirty = true;
  });

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// The author chose (or created) a course and module.
  Future<void> _onPlace(Course c, CourseModule m) async {
    final courseChanged = _lesson.courseId != c.id;
    _touch(() {
      _lesson
        ..courseId = c.id
        ..moduleId = m.id
        ..courseTitle = c.title
        ..moduleTitle = m.title;
    });
    // Lesson order is per course: suggest the next free number for a new one.
    if (courseChanged && _lesson.id == null) {
      try {
        final next = await CourseRepository.nextLessonOrder(c.id);
        if (!mounted) return;
        setState(() {
          _lesson.order = next;
          _orderRev++;
        });
      } catch (_) {
        // Keep the current order; the save will report a clash if any.
      }
    }
  }

  Future<void> _editStep(int index) async {
    final result = await Navigator.of(context).push<LessonStep>(
      MaterialPageRoute(
        builder: (_) => StepEditorScreen(
          step: _lesson.steps[index],
          index: index,
          lesson: _lesson,
        ),
      ),
    );
    if (result != null) _touch(() => _lesson.steps[index] = result);
  }

  Future<void> _addStep() async {
    final type = await showModalBottomSheet<StepType>(
      context: context,
      backgroundColor: LessonColors.panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Add step', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
            for (final t in StepType.values)
              ListTile(
                title: Text(t.label),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.pop(ctx, t),
              ),
          ],
        ),
      ),
    );
    if (type == null) return;
    final step = LessonStep.blank(type);
    _touch(() => _lesson.steps.add(step));
    _editStep(_lesson.steps.length - 1);
  }

  void _deleteStep(int i) {
    final removed = _lesson.steps[i];
    _touch(() => _lesson.steps.removeAt(i));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted "${removed.title}"'),
          action: SnackBarAction(
            label: 'UNDO',
            onPressed: () => _touch(() => _lesson.steps.insert(i, removed)),
          ),
        ),
      );
  }

  Future<void> _showChecks(List<LessonCheck> checks) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: LessonColors.panel,
      title: const Text('Fix these first'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final c in checks.where((c) => c.level == CheckLevel.error))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('• ${c.message}'),
              ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );

  Future<void> _save({required bool publish}) async {
    if (_saving) return;
    if (!_lesson.hasPlace) {
      _toast('Choose the course and the module for this lesson first.');
      return;
    }
    if (publish) {
      final checks = validateLesson(_lesson);
      if (hasBlockingErrors(checks)) {
        await _showChecks(checks);
        return;
      }
    }
    setState(() => _saving = true);
    final wasPublished = _lesson.published;
    _lesson.published = publish;
    try {
      await VoltRepository.saveLesson(_lesson);
      if (!mounted) return;
      setState(() => _dirty = false);
      _toast(publish ? 'Published.' : 'Saved as draft.');
      if (publish) Navigator.of(context).pop();
    } catch (e) {
      _lesson.published = wasPublished;
      _toast('$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: LessonColors.panel,
        title: const Text('Discard changes?'),
        content: const Text(
          'You have unsaved changes to this lesson.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep editing')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard', style: TextStyle(color: LessonColors.wrong)),
          ),
        ],
      ),
    );
    return discard == true;
  }

  @override
  Widget build(BuildContext context) {
    final pub = _lesson.published;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _confirmDiscard()) nav.pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_lesson.title.isEmpty ? 'Untitled lesson' : _lesson.title),
          actions: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(right: 16),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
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
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                children: [
                  const SizedBox(height: 8),
                  CourseModulePicker(
                    courseId: _lesson.courseId,
                    moduleId: _lesson.moduleId,
                    courseTitle: _lesson.courseTitle,
                    moduleTitle: _lesson.moduleTitle,
                    onChanged: _onPlace,
                  ),
                  const AdminLabel('Title'),
                  AdminField(
                    initial: _lesson.title,
                    onChanged: (v) => _touch(() => _lesson.title = v),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AdminLabel('Path'),
                            AdminField(
                              initial: _lesson.path,
                              onChanged: (v) => _touch(() => _lesson.path = v),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AdminLabel('Order'),
                            AdminField(
                              key: ValueKey('order-$_orderRev'),
                              initial: '${_lesson.order}',
                              number: true,
                              onChanged: (v) => _touch(
                                () => _lesson.order = int.tryParse(v) ?? _lesson.order,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AdminLabel('XP'),
                            AdminField(
                              initial: '${_lesson.xp}',
                              number: true,
                              onChanged: (v) => _touch(
                                () => _lesson.xp = int.tryParse(v) ?? _lesson.xp,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'STEPS · ${_lesson.steps.length}',
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ReorderableListView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: false,
                    onReorderItem: (from, to) => _touch(() {
                      _lesson.steps.insert(to, _lesson.steps.removeAt(from));
                    }),
                    children: [
                      for (var i = 0; i < _lesson.steps.length; i++)
                        Padding(
                          key: ObjectKey(_lesson.steps[i]),
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _StepRow(
                            index: i,
                            step: _lesson.steps[i],
                            onTap: () => _editStep(i),
                            onDelete: () => _deleteStep(i),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  AdminAddButton(label: '+ ADD STEP', onTap: _addStep),
                ],
              ),
            ),
            AdminBottomBar(
              children: [
                LessonButton(
                  label: 'PREVIEW',
                  outlined: true,
                  onPressed: _lesson.steps.isEmpty
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => LessonPlayerScreen(lesson: _lesson, preview: true),
                          ),
                        ),
                ),
                LessonButton(
                  label: 'SAVE DRAFT',
                  color: LessonColors.raised,
                  textColor: AppColors.textPrimary,
                  onPressed: _saving ? null : () => _save(publish: false),
                ),
                LessonButton(
                  label: 'PUBLISH',
                  onPressed: _saving ? null : () => _save(publish: true),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.index,
    required this.step,
    required this.onTap,
    required this.onDelete,
  });

  final int index;
  final LessonStep step;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
        decoration: BoxDecoration(
          color: LessonColors.panel,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: LessonColors.line, width: 1.5),
        ),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.drag_indicator_rounded, size: 20, color: AppColors.textMuted),
              ),
            ),
            SizedBox(
              width: 18,
              child: Text(
                '${index + 1}',
                style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                step.title.isEmpty ? '(untitled)' : step.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ),
            AdminTag(step.type.label),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, size: 18, color: AppColors.textMuted),
              onSelected: (v) {
                if (v == 'delete') onDelete();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'delete', child: Text('Delete step')),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
