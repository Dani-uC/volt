import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/course_repository.dart';
import '../data/volt_repository.dart';
import '../lessons/lesson_models.dart';
import '../lessons/lesson_player_screen.dart';
import '../lessons/lesson_text_format.dart';
import '../lessons/lesson_ui.dart';
import '../theme/app_theme.dart';
import 'admin_widgets.dart';
import 'course_module_picker.dart';
import 'step_editor_screen.dart';

/// A2 · Lesson editor. Works on a private copy of the lesson; nothing reaches
/// the database until SAVE DRAFT or PUBLISH. Unsaved work is autosaved on the
/// device and offered back the next time this lesson is opened.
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
  int _fieldsRev = 0; // bumps to rebuild title/path/xp after a restore

  // ---- autosave (on this device) --------------------------------------
  Timer? _autosave;
  Map<String, dynamic>? _restorable; // a newer local draft, offered once

  String get _draftKey => 'volt_lesson_draft_${widget.lesson.id ?? 'new'}';

  @override
  void initState() {
    super.initState();
    _loadLocalDraft();
  }

  @override
  void dispose() {
    _autosave?.cancel();
    super.dispose();
  }

  Future<void> _loadLocalDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_draftKey);
      if (raw == null) return;
      final m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final content = Map<String, dynamic>.from(m['content'] as Map);
      if (jsonEncode(content) == jsonEncode(_lesson.toContentJson())) {
        await prefs.remove(_draftKey);
        return;
      }
      if (mounted) setState(() => _restorable = m);
    } catch (_) {
      // A broken draft is just ignored.
    }
  }

  void _scheduleAutosave() {
    _autosave?.cancel();
    _autosave = Timer(const Duration(milliseconds: 1200), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _draftKey,
          jsonEncode({
            'savedAt': DateTime.now().toIso8601String(),
            'content': _lesson.toContentJson(),
            'order': _lesson.order,
            'courseId': _lesson.courseId,
            'moduleId': _lesson.moduleId,
            'courseTitle': _lesson.courseTitle,
            'moduleTitle': _lesson.moduleTitle,
          }),
        );
      } catch (_) {}
    });
  }

  Future<void> _clearLocalDraft() async {
    _autosave?.cancel();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_draftKey);
    } catch (_) {}
  }

  void _restore() {
    final m = _restorable;
    if (m == null) return;
    final l = Lesson.fromContentJson(Map<String, dynamic>.from(m['content'] as Map));
    _touch(() {
      _lesson
        ..title = l.title
        ..path = l.path
        ..xp = l.xp
        ..steps = l.steps
        ..order = (m['order'] as num?)?.toInt() ?? _lesson.order
        ..courseId = (m['courseId'] as String?) ?? _lesson.courseId
        ..moduleId = (m['moduleId'] as String?) ?? _lesson.moduleId
        ..courseTitle = (m['courseTitle'] as String?) ?? _lesson.courseTitle
        ..moduleTitle = (m['moduleTitle'] as String?) ?? _lesson.moduleTitle;
      _restorable = null;
      _fieldsRev++;
      _orderRev++;
    });
  }

  void _touch(VoidCallback change) {
    setState(() {
      change();
      _dirty = true;
    });
    _scheduleAutosave();
  }

  // ---- text / JSON round trip ------------------------------------------

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    _toast('$what copied.');
  }

  Future<void> _replaceFromText() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final ctrl = TextEditingController(text: data?.text ?? '');
    final src = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: LessonColors.panel,
        title: const Text('Replace from text'),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: ctrl,
            minLines: 8,
            maxLines: 16,
            style: const TextStyle(fontFamily: kMono, fontSize: 12),
            decoration: adminDecoration(hint: '# Title\n\n## intro: …'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (src == null || src.trim().isEmpty) return;
    final r = looksLikeLessonText(src)
        ? parseLessonText(src)
        : parseLessonJson(src, jsonDecode);
    final l = r.lesson;
    if (l == null) {
      _toast(r.checks.first.message);
      return;
    }
    _touch(() {
      _lesson
        ..title = l.title.isEmpty ? _lesson.title : l.title
        ..path = l.path
        ..xp = l.xp
        ..steps = l.steps;
      _fieldsRev++;
    });
    _toast('Replaced with ${l.steps.length} steps. Undo by not saving.');
  }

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

  /// Adds a new step at [at] (default: the end) and opens it.
  Future<void> _addStep({int? at}) async {
    final type = await pickStepType(context);
    if (type == null) return;
    final step = LessonStep.blank(type);
    final i = (at ?? _lesson.steps.length).clamp(0, _lesson.steps.length);
    _touch(() => _lesson.steps.insert(i, step));
    _editStep(i);
  }

  void _duplicateStep(int i) {
    final copy = LessonStep.fromJson(_lesson.steps[i].toJson())
      ..title = '${_lesson.steps[i].title} (copy)';
    _touch(() => _lesson.steps.insert(i + 1, copy));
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
      await _clearLocalDraft();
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
          'You have unsaved changes to this lesson. (They are also kept on '
          'this device until you discard them.)',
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
    final checks = validateLesson(_lesson);
    CheckLevel levelOf(int i) {
      var l = CheckLevel.ok;
      for (final c in checks) {
        if (c.stepIndex != i) continue;
        if (c.level == CheckLevel.error) return CheckLevel.error;
        l = CheckLevel.warning;
      }
      return l;
    }
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _confirmDiscard()) {
          await _clearLocalDraft();
          nav.pop();
        }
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
            PopupMenuButton<String>(
              tooltip: 'More',
              color: LessonColors.panel,
              onSelected: (v) {
                switch (v) {
                  case 'text':
                    _copy(lessonToText(_lesson), 'Lesson text');
                  case 'json':
                    _copy(
                      const JsonEncoder.withIndent('  ')
                          .convert(_lesson.toContentJson()),
                      'Lesson JSON',
                    );
                  case 'replace':
                    _replaceFromText();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'text', child: Text('Copy as text')),
                PopupMenuItem(value: 'json', child: Text('Copy as JSON')),
                PopupMenuItem(
                    value: 'replace', child: Text('Replace from text / JSON…')),
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                children: [
                  if (_restorable != null) ...[
                    const SizedBox(height: 8),
                    _RestoreBanner(
                      savedAt: DateTime.tryParse(
                          '${_restorable!['savedAt']}'),
                      onRestore: _restore,
                      onDiscard: () {
                        setState(() => _restorable = null);
                        _clearLocalDraft();
                      },
                    ),
                  ],
                  const SizedBox(height: 8),
                  _IssuesBar(
                    checks: checks,
                    onOpenStep: _editStep,
                  ),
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
                    key: ValueKey('title-$_fieldsRev'),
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
                              key: ValueKey('path-$_fieldsRev'),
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
                              key: ValueKey('xp-$_fieldsRev'),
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
                  const SizedBox(height: 14),
                  _AssessmentBox(
                    key: ValueKey('assess-$_fieldsRev'),
                    lesson: _lesson,
                    onChanged: () => _touch(() {}),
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
                            level: levelOf(i),
                            onTap: () => _editStep(i),
                            onDelete: () => _deleteStep(i),
                            onDuplicate: () => _duplicateStep(i),
                            onInsertAfter: () => _addStep(at: i + 1),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  AdminAddButton(label: '+ ADD STEP', onTap: () => _addStep()),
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
    required this.level,
    required this.onTap,
    required this.onDelete,
    required this.onDuplicate,
    required this.onInsertAfter,
  });

  final int index;
  final LessonStep step;
  final CheckLevel level;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback onDuplicate;
  final VoidCallback onInsertAfter;

  /// First line of what the learner reads in this step.
  String get _snippet {
    final raw = switch (step.type) {
      StepType.intro => step.body.isEmpty ? '' : step.body.first,
      StepType.recap => step.subtitle,
      _ => step.prompt,
    };
    return raw
        .replaceAll(RegExp(r'\*\*|__|~~|==|`|\{[a-z]+:|\}|^#+ ', multiLine: true), '')
        .split('\n')
        .first
        .trim();
  }

  @override
  Widget build(BuildContext context) {
    final dot = switch (level) {
      CheckLevel.ok => null,
      CheckLevel.warning => AppColors.amber,
      CheckLevel.error => LessonColors.wrong,
    };
    final snippet = _snippet;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 6, 0, 6),
          decoration: BoxDecoration(
            color: LessonColors.panel,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: dot?.withValues(alpha: 0.6) ?? LessonColors.line,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: const Padding(
                  padding: EdgeInsets.all(8),
                  child: Icon(Icons.drag_indicator_rounded,
                      size: 20, color: AppColors.textMuted),
                ),
              ),
              SizedBox(
                width: 20,
                child: Text(
                  '${index + 1}',
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (dot != null) ...[
                          Container(
                            width: 8,
                            height: 8,
                            decoration:
                                BoxDecoration(color: dot, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            step.title.isEmpty ? '(untitled)' : step.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                        ),
                      ],
                    ),
                    if (snippet.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          snippet,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppColors.textMuted, fontSize: 12.5),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              AdminTag(step.type.label),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded,
                    size: 18, color: AppColors.textMuted),
                onSelected: (v) {
                  switch (v) {
                    case 'insert':
                      onInsertAfter();
                    case 'duplicate':
                      onDuplicate();
                    case 'delete':
                      onDelete();
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'insert', child: Text('Insert step after')),
                  PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                  PopupMenuItem(value: 'delete', child: Text('Delete step')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Module assessment" switch and pass mark.
class _AssessmentBox extends StatefulWidget {
  const _AssessmentBox({
    super.key,
    required this.lesson,
    required this.onChanged,
  });

  final Lesson lesson;
  final VoidCallback onChanged;

  @override
  State<_AssessmentBox> createState() => _AssessmentBoxState();
}

class _AssessmentBoxState extends State<_AssessmentBox> {
  @override
  Widget build(BuildContext context) {
    final l = widget.lesson;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 10),
      decoration: BoxDecoration(
        color: LessonColors.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: l.assessment,
            title: const Text(
              'Module assessment',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: const Text(
              'Scored test: no hints or hearts. Learners must reach the pass '
              'mark to complete it, otherwise they retry.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            onChanged: (v) {
              setState(() => l.assessment = v);
              widget.onChanged();
            },
          ),
          if (l.assessment)
            Row(
              children: [
                const Text('Pass mark'),
                Expanded(
                  child: Slider(
                    value: l.passMark.toDouble(),
                    min: 10,
                    max: 100,
                    divisions: 18,
                    label: '${l.passMark}%',
                    onChanged: (v) {
                      setState(() => l.passMark = v.round());
                      widget.onChanged();
                    },
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: Text(
                    '${l.passMark}%',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// What each step type is for, shown in the "Add step" picker.
const Map<StepType, (IconData, String)> _stepInfo = {
  StepType.intro: (Icons.notes_rounded, 'Explain an idea: text, picture, formatting'),
  StepType.multipleChoice: (Icons.radio_button_checked_rounded, 'One correct answer'),
  StepType.multiSelect: (Icons.check_box_outlined, 'Several correct answers'),
  StepType.fillBlank: (Icons.space_bar_rounded, 'Drag the right tile into a line of working'),
  StepType.voltsim: (Icons.electric_bolt_rounded, 'A live circuit the learner can change'),
  StepType.circuitTask: (Icons.construction_rounded, 'Learner builds a circuit; it is checked automatically'),
  StepType.recap: (Icons.flag_outlined, 'Wrap up: what they can now do, up next'),
};

/// Bottom sheet listing the step types with an icon and a one-line purpose.
Future<StepType?> pickStepType(BuildContext context) =>
    showModalBottomSheet<StepType>(
      context: context,
      backgroundColor: LessonColors.panel,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Text('Add step',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            for (final t in StepType.values)
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: LessonColors.raised,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(_stepInfo[t]!.$1, color: AppColors.accent, size: 22),
                ),
                title: Text(t.label,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(_stepInfo[t]!.$2,
                    style: const TextStyle(
                        color: AppColors.textMuted, fontSize: 12.5)),
                onTap: () => Navigator.pop(ctx, t),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

/// "3 errors · 1 warning" at the top of the editor; tap to see them and jump
/// to the step.
class _IssuesBar extends StatelessWidget {
  const _IssuesBar({required this.checks, required this.onOpenStep});

  final List<LessonCheck> checks;
  final ValueChanged<int> onOpenStep;

  @override
  Widget build(BuildContext context) {
    final errors = checks.where((c) => c.level == CheckLevel.error).toList();
    final warnings = checks.where((c) => c.level == CheckLevel.warning).toList();
    final ok = errors.isEmpty && warnings.isEmpty;
    final color = errors.isNotEmpty
        ? LessonColors.wrong
        : warnings.isNotEmpty
            ? AppColors.amber
            : AppColors.accent;
    final label = ok
        ? 'Ready to publish'
        : [
            if (errors.isNotEmpty)
              '${errors.length} error${errors.length == 1 ? '' : 's'}',
            if (warnings.isNotEmpty)
              '${warnings.length} warning${warnings.length == 1 ? '' : 's'}',
          ].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: ok
          ? null
          : () => showModalBottomSheet<void>(
                context: context,
                backgroundColor: LessonColors.panel,
                isScrollControlled: true,
                builder: (ctx) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    children: [
                      for (final c in [...errors, ...warnings])
                        ListTile(
                          leading: Icon(
                            c.level == CheckLevel.error
                                ? Icons.close_rounded
                                : Icons.warning_amber_rounded,
                            color: c.level == CheckLevel.error
                                ? LessonColors.wrong
                                : AppColors.amber,
                          ),
                          title: Text(c.message, style: const TextStyle(fontSize: 14)),
                          trailing: c.stepIndex == null
                              ? null
                              : const Icon(Icons.chevron_right_rounded),
                          onTap: c.stepIndex == null
                              ? null
                              : () {
                                  Navigator.pop(ctx);
                                  onOpenStep(c.stepIndex!);
                                },
                        ),
                    ],
                  ),
                ),
              ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
              size: 18,
              color: color,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(label,
                  style: TextStyle(color: color, fontWeight: FontWeight.w700)),
            ),
            if (!ok)
              Text('See all',
                  style: TextStyle(color: color, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }
}

class _RestoreBanner extends StatelessWidget {
  const _RestoreBanner({
    required this.savedAt,
    required this.onRestore,
    required this.onDiscard,
  });

  final DateTime? savedAt;
  final VoidCallback onRestore;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final t = savedAt?.toLocal();
    final when = t == null
        ? ''
        : ' from ${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.restore_rounded, color: AppColors.amber, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Unsaved changes$when were found on this device.',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: onDiscard, child: const Text('Discard')),
              TextButton(
                onPressed: onRestore,
                child: const Text('RESTORE',
                    style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
