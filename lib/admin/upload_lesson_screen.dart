import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/course_repository.dart';
import '../data/volt_repository.dart';
import '../lessons/lesson_models.dart';
import '../lessons/lesson_ui.dart';
import '../theme/app_theme.dart';
import 'admin_widgets.dart';
import 'course_module_picker.dart';
import 'lesson_editor_screen.dart';

/// A5 · Upload lesson JSON + validation. Paste (or paste from the clipboard)
/// a lesson file's text; the CHECKS list updates as you type.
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
    final r = parseLessonJson(src, jsonDecode);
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

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  int get _errorCount => _checks.where((c) => c.level == CheckLevel.error).length;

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
                          const Icon(Icons.description_outlined, color: AppColors.accent, size: 30),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _lesson?.title ?? 'Lesson JSON',
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                ),
                                Text(
                                  hasText
                                      ? '${(bytes / 1024).toStringAsFixed(1)} KB · schema v$kLessonSchema'
                                      : 'Paste the file contents below',
                                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            onPressed: _paste,
                            child: Text(hasText ? 'Replace' : 'Paste'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _text,
                        onChanged: (_) => _revalidate(),
                        minLines: 5,
                        maxLines: 10,
                        style: const TextStyle(fontFamily: kMono, fontSize: 12),
                        decoration: adminDecoration(hint: '{ "schema": 1, "title": "…", "steps": [ … ] }'),
                      ),
                    ],
                  ),
                ),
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
