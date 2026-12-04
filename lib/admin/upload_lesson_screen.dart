import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/course_repository.dart';
import '../data/volt_repository.dart';
import '../lessons/lesson_models.dart';
import '../lessons/lesson_player_screen.dart';
import '../lessons/lesson_text_format.dart';
import '../lessons/lesson_ui.dart';
import '../theme/app_theme.dart';
import 'admin_widgets.dart';
import 'course_module_picker.dart';
import 'lesson_editor_screen.dart';

/// A5 · Upload a lesson. Write it in Volt's plain-text lesson format (see
/// lesson_text_format.dart; TEMPLATE fills in an example) or paste/pick a
/// lesson JSON file. The steps and CHECKS update as you type, and PREVIEW
/// plays the lesson before anything is saved.
class UploadLessonScreen extends StatefulWidget {
  const UploadLessonScreen({super.key});

  @override
  State<UploadLessonScreen> createState() => _UploadLessonScreenState();
}

class _UploadLessonScreenState extends State<UploadLessonScreen> {
  final _text = TextEditingController();
  Lesson? _lesson;
  List<LessonCheck> _checks = const [];
  bool _saving = false;

  // Where the lesson goes: required, chosen with the picker.
  Course? _course;
  CourseModule? _module;

  bool get _hasPlace => _course != null && _module != null;

  void _applyPlace(Lesson? l) {
    if (l == null) return;
    l.courseId = _course?.id;
    l.moduleId = _module?.id;
    l.courseTitle = _course?.title;
    l.moduleTitle = _module?.title;
  }

  Future<void> _onPlace(Course c, CourseModule m) async {
    setState(() {
      _course = c;
      _module = m;
      _applyPlace(_lesson);
    });
    // Orders are per course: put the upload at the end of the chosen course.
    final l = _lesson;
    if (l == null) return;
    try {
      final next = await CourseRepository.nextLessonOrder(c.id);
      if (mounted && identical(_lesson, l)) setState(() => l.order = next);
    } catch (_) {
      // Keep the order from the file; saving reports a clash if there is one.
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _revalidate() {
    final src = _text.text;
    if (src.trim().isEmpty) {
      setState(() {
        _lesson = null;
        _checks = const [];
      });
      return;
    }
    final r = looksLikeLessonText(src)
        ? parseLessonText(src)
        : parseLessonJson(src, jsonDecode);
    _applyPlace(r.lesson);
    setState(() {
      _lesson = r.lesson;
      _checks = r.checks;
    });
    if (r.lesson != null && _course != null) {
      CourseRepository.nextLessonOrder(_course!.id).then((n) {
        if (mounted && identical(_lesson, r.lesson)) {
          setState(() => r.lesson!.order = n);
        }
      }).catchError((_) {});
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text;
    if (t == null || t.trim().isEmpty) {
      _toast('The clipboard is empty.');
      return;
    }
    _text.text = t;
    _revalidate();
  }

  Future<void> _pickFile() async {
    try {
      final file = await FilePicker.pickFile();
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      _text.text = utf8.decode(bytes, allowMalformed: true);
      _revalidate();
    } catch (e) {
      _toast("Couldn't open the file: $e");
    }
  }

  Future<void> _useTemplate() async {
    if (_text.text.trim().isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: LessonColors.panel,
          title: const Text('Replace what you wrote?'),
          content: const Text(
            'The template replaces the text in the box.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Replace')),
          ],
        ),
      );
      if (ok != true) return;
    }
    _text.text = kLessonTextTemplate;
    _revalidate();
  }

  void _preview() {
    final l = _lesson;
    if (l == null || l.steps.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LessonPlayerScreen(lesson: l, preview: true),
    ));
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  int get _errorCount => _checks.where((c) => c.level == CheckLevel.error).length;

  CheckLevel _stepLevel(int i) {
    var level = CheckLevel.ok;
    for (final c in _checks) {
      if (c.stepIndex != i) continue;
      if (c.level == CheckLevel.error) return CheckLevel.error;
      level = CheckLevel.warning;
    }
    return level;
  }

  Future<void> _save({required bool publish}) async {
    final l = _lesson;
    if (l == null || _saving) return;
    if (!_hasPlace) {
      _toast('Choose the course and the module for this lesson first.');
      return;
    }
    setState(() => _saving = true);
    l.published = publish;
    try {
      await VoltRepository.saveLesson(l);
      if (!mounted) return;
      _toast(publish ? 'Published "${l.title}".' : 'Saved "${l.title}" as a draft.');
      Navigator.of(context).pop();
    } catch (e) {
      _toast(e is StateError ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _fixInEditor() async {
    final l = _lesson;
    if (l == null) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => LessonEditorScreen(lesson: l)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bytes = utf8.encode(_text.text).length;
    final hasText = _text.text.trim().isNotEmpty;
    final isText = looksLikeLessonText(_text.text);
    final canPublish = _lesson != null && _errorCount == 0 && _hasPlace;
    return Scaffold(
      appBar: AppBar(title: const Text('Upload lesson')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              children: [
                const SizedBox(height: 8),
                CourseModulePicker(
                  courseId: _course?.id,
                  moduleId: _module?.id,
                  onChanged: _onPlace,
                ),
                const SizedBox(height: 14),
                LessonCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.edit_note_rounded,
                              color: AppColors.accent, size: 30),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (_lesson?.title ?? '').isNotEmpty
                                      ? _lesson!.title
                                      : 'Write or paste a lesson',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15),
                                ),
                                Text(
                                  !hasText
                                      ? 'Plain text or JSON · TEMPLATE shows the format'
                                      : '${isText ? 'Lesson text' : 'JSON · schema v$kLessonSchema'} · ${(bytes / 1024).toStringAsFixed(1)} KB',
                                  style: const TextStyle(
                                      color: AppColors.textSecondary,
                                      fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _paste,
                            icon: const Icon(Icons.content_paste_rounded,
                                size: 18),
                            label: const Text('Paste'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _pickFile,
                            icon: const Icon(Icons.upload_file_rounded,
                                size: 18),
                            label: const Text('Open file'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _useTemplate,
                            icon: const Icon(Icons.auto_awesome_outlined,
                                size: 18),
                            label: const Text('Template'),
                          ),
                          if (hasText)
                            TextButton.icon(
                              onPressed: () {
                                _text.clear();
                                _revalidate();
                              },
                              icon: const Icon(Icons.clear_rounded, size: 18),
                              label: const Text('Clear'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _text,
                        onChanged: (_) => _revalidate(),
                        minLines: 8,
                        maxLines: 18,
                        keyboardType: TextInputType.multiline,
                        style: const TextStyle(
                            fontFamily: kMono, fontSize: 12.5, height: 1.4),
                        decoration: adminDecoration(
                          hint: '# Lesson title\n\n## intro: Welcome\n'
                              'Your text…\n\n## mcq: A question\n'
                              'Question?\n- wrong\n* right',
                        ),
                      ),
                    ],
                  ),
                ),
                if ((_lesson?.steps ?? const []).isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Text(
                        'STEPS · ${_lesson!.steps.length}',
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _preview,
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                        label: const Text('PREVIEW LESSON'),
                      ),
                    ],
                  ),
                  for (var i = 0; i < _lesson!.steps.length; i++)
                    _StepSummary(
                      index: i,
                      step: _lesson!.steps[i],
                      level: _stepLevel(i),
                    ),
                ],
                if (_checks.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text(
                    'CHECKS',
                    style: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final c in _checks) ...[
                    _CheckTile(check: c),
                    const SizedBox(height: 8),
                  ],
                ],
              ],
            ),
          ),
          AdminBottomBar(
            note: hasText && !_hasPlace
                ? 'Choose a course and module to save'
                : hasText && _errorCount > 0
                ? 'Fix $_errorCount error${_errorCount == 1 ? '' : 's'} to publish'
                : null,
            children: [
              LessonButton(
                label: 'FIX IN EDITOR',
                outlined: true,
                onPressed: _lesson == null ? null : _fixInEditor,
              ),
              LessonButton(
                label: 'SAVE DRAFT',
                color: LessonColors.raised,
                textColor: AppColors.textPrimary,
                onPressed: _lesson == null || _saving || !_hasPlace
                    ? null
                    : () => _save(publish: false),
              ),
              LessonButton(
                label: 'PUBLISH',
                onPressed: canPublish && !_saving ? () => _save(publish: true) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CheckTile extends StatelessWidget {
  const _CheckTile({required this.check});
  final LessonCheck check;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (check.level) {
      CheckLevel.ok => (Icons.check_rounded, AppColors.accent),
      CheckLevel.warning => (Icons.warning_amber_rounded, AppColors.amber),
      CheckLevel.error => (Icons.close_rounded, LessonColors.wrong),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: LessonColors.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: LessonColors.line, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(child: Text(check.message, style: const TextStyle(height: 1.35))),
        ],
      ),
    );
  }
}


/// One row of the parsed lesson: number, type, title and a status dot.
class _StepSummary extends StatelessWidget {
  const _StepSummary({
    required this.index,
    required this.step,
    required this.level,
  });

  final int index;
  final LessonStep step;
  final CheckLevel level;

  @override
  Widget build(BuildContext context) {
    final dot = switch (level) {
      CheckLevel.ok => AppColors.accent,
      CheckLevel.warning => AppColors.amber,
      CheckLevel.error => LessonColors.wrong,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Text('${index + 1}',
                style: const TextStyle(
                    color: AppColors.textMuted, fontSize: 13)),
          ),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              step.title.isEmpty ? '(untitled)' : step.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          AdminTag(step.type.label),
        ],
      ),
    );
  }
}
