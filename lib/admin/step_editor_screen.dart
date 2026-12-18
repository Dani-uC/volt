import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/painting.dart' show decodeImageFromList;
import 'package:material_ui/material_ui.dart';

import '../community/image_tools.dart';
import '../data/media_repository.dart';
import '../lessons/demo_lesson.dart';
import '../lessons/lesson_image.dart'
    show LessonPicture, isSvgUrl, svgAspect, validateSvgBytes;
import '../lessons/lesson_models.dart';
import '../lessons/lesson_player_screen.dart';
import '../lessons/lesson_ui.dart';
import '../lessons/unit_format.dart';
import '../theme/app_theme.dart';
import 'package:voltsim/voltSim/voltsim_screen.dart';
import 'admin_lessons_screen.dart' show adminSegmented;
import 'admin_widgets.dart';
import 'circuit_task_editor.dart';
import 'lesson_rich_field.dart';
import 'image_crop_screen.dart';

class _Opt {
  _Opt(this.text, this.correct) : id = _next++;
  static int _next = 0;
  final int id;
  String text;
  bool correct;
}

/// A3 / A4 · Step editor with Edit, Preview (the real player widgets) and
/// JSON tabs. Pops with the edited [LessonStep]; Back discards.
class StepEditorScreen extends StatefulWidget {
  const StepEditorScreen({
    super.key,
    required this.step,
    required this.index,
    required this.lesson,
  });

  final LessonStep step;
  final int index;
  final Lesson lesson;

  @override
  State<StepEditorScreen> createState() => _StepEditorScreenState();
}

class _StepEditorScreenState extends State<StepEditorScreen> {
  late LessonStep _s = LessonStep.fromJson(widget.step.toJson());
  int _tab = 0; // 0 edit, 1 preview, 2 json
  int _outcome = 0; // 0 question, 1 correct, 2 incorrect
  int _rev = 0; // bumps to rebuild text fields after a JSON apply
  List<_Opt> _opts = [];
  String _json = '';
  String? _jsonError;
  bool _uploadingImage = false;

  @override
  void initState() {
    super.initState();
    if (_s.type == StepType.voltsim && _s.window == null) {
      _s.window = _presetWindow();
    }
    if (_s.type == StepType.circuitTask && _s.task == null) {
      _s.task = LessonStep.blank(StepType.circuitTask).task;
    }
    _loadOpts();
  }

  void _loadOpts() {
    _opts = [
      for (var i = 0; i < _s.options.length; i++)
        _Opt(_s.options[i], _s.correct.contains(i)),
    ];
  }

  void _syncOpts() {
    _s.options = [for (final o in _opts) o.text];
    _s.correct = [
      for (var i = 0; i < _opts.length; i++)
        if (_opts[i].correct) i,
    ];
  }

  static const _readI = ReadoutSpec(
    kind: ReadoutKind.current,
    component: 'R1',
    label: 'I',
  );
  static const _readV = ReadoutSpec(
    kind: ReadoutKind.voltage,
    component: 'R1',
    label: 'V(R)',
  );

  WindowSpec _presetWindow() => WindowSpec(
    circuit: ohmsLawCircuit(),
    readouts: const [_readI, _readV],
  );

  void _setTab(int t) {
    if (t == 2) {
      _json = const JsonEncoder.withIndent('  ').convert(_s.toJson());
      _jsonError = null;
    }
    setState(() => _tab = t);
  }

  void _applyJson() {
    try {
      final raw = jsonDecode(_json);
      if (raw is! Map) throw const FormatException('Top level must be an object.');
      final parsed = LessonStep.fromJson(Map<String, dynamic>.from(raw));
      setState(() {
        _s = parsed;
        _loadOpts();
        _rev++;
        _jsonError = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('JSON applied to the step.')),
      );
    } catch (e) {
      setState(() => _jsonError = '$e');
    }
  }

  /// Asks how the picture should be added: a photo cropped to the window, a
  /// whole photo (no crop), or an SVG drawing.
  Future<void> _pickImage() async {
    if (_uploadingImage) return;
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: LessonColors.panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.crop_rounded),
              title: const Text('Photo, cropped to the window'),
              onTap: () => Navigator.pop(ctx, 0),
            ),
            ListTile(
              leading: const Icon(Icons.fit_screen_rounded),
              title: const Text('Photo, whole (no cropping)'),
              onTap: () => Navigator.pop(ctx, 1),
            ),
            ListTile(
              leading: const Icon(Icons.polyline_rounded),
              title: const Text('SVG drawing'),
              subtitle: const Text('Sharp at any size. Up to 1 MB, no scripts.'),
              onTap: () => Navigator.pop(ctx, 2),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    try {
      if (choice == 2) {
        await _uploadSvg();
      } else {
        await _uploadPhoto(crop: choice == 0);
      }
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      _toast(e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingImage = false);
      final s = e.toString();
      _toast(
        s.contains('403') || s.contains('row-level security') || s.contains('Unauthorized')
            ? 'Only the owner and approved professionals can upload pictures.'
            : s.contains('mime') || s.contains('415')
            ? 'The server does not accept SVG yet. Run supabase/volt_lesson_svg.sql once.'
            : "Couldn't upload the picture. Check your connection and try again.",
      );
    }
  }

  /// Picks a photo, optionally crops it, shrinks it, uploads it to the
  /// lesson-media bucket and stores its public URL on the step.
  Future<void> _uploadPhoto({required bool crop}) async {
    final raw = await pickRawImage();
    if (raw == null || !mounted) return;
    var bytes = raw;
    if (crop) {
      final cropped = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute<Uint8List>(
          fullscreenDialog: true,
          builder: (_) => ImageCropScreen(bytes: raw, aspect: _s.imageAspect),
        ),
      );
      if (cropped == null || !mounted) return;
      bytes = cropped;
    }
    setState(() => _uploadingImage = true);
    final small = await compressImage(
      bytes,
      maxWidth: 1280,
      targetBytes: 450 * 1024,
    );
    double? aspect;
    if (!crop) {
      final decoded = await decodeImageFromList(small);
      aspect = clampImageAspect(decoded.width / decoded.height);
    }
    final url = await MediaRepository.uploadLessonImage(small);
    if (!mounted) return;
    setState(() {
      _s.image = url;
      if (!crop) {
        _s.imageFit = 'contain';
        _s.imageAspect = aspect!;
      }
      _uploadingImage = false;
    });
  }

  /// Picks an .svg file, checks it, uploads it as-is and sizes the window to
  /// the drawing's own shape.
  Future<void> _uploadSvg() async {
    final file = await FilePicker.pickFile();
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    final text = validateSvgBytes(bytes);
    setState(() => _uploadingImage = true);
    final url = await MediaRepository.uploadLessonImage(bytes, svg: true);
    if (!mounted) return;
    setState(() {
      _s.image = url;
      _s.imageFit = 'contain';
      _s.imageAspect = svgAspect(text) ?? _s.imageAspect;
      _uploadingImage = false;
    });
  }

  /// The picture preview. Drag the handle on its bottom edge (or use the
  /// slider) to make the window taller or shorter; the lesson player shows
  /// it exactly this shape.
  Widget _resizablePreview() {
    final s = _s;
    final svg = isSvgUrl(s.image!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth;
            return Stack(
              alignment: Alignment.bottomCenter,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: AspectRatio(
                    aspectRatio: clampImageAspect(s.imageAspect),
                    child: LessonPicture(url: s.image!, fit: s.imageFit),
                  ),
                ),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: (d) {
                      final h = (w / s.imageAspect + d.delta.dy)
                          .clamp(w / 3.0, w / 0.5)
                          .toDouble();
                      setState(() => s.imageAspect = clampImageAspect(w / h));
                    },
                    child: Container(
                      height: 30,
                      alignment: Alignment.center,
                      child: Container(
                        width: 56,
                        height: 8,
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: Colors.white70),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            const Icon(Icons.height_rounded, size: 18, color: AppColors.textMuted),
            Expanded(
              child: Slider(
                min: 1 / 3,
                max: 2,
                value: (1 / s.imageAspect).clamp(1 / 3, 2.0).toDouble(),
                onChanged: (v) =>
                    setState(() => s.imageAspect = clampImageAspect(1 / v)),
              ),
            ),
            TextButton(
              onPressed: () => setState(() {
                s.imageAspect = kDefaultImageAspect;
              }),
              child: const Text('Reset size'),
            ),
          ],
        ),
        if (!svg)
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Fill the window'),
                selected: s.imageFit != 'contain',
                onSelected: (_) => setState(() => s.imageFit = 'cover'),
              ),
              ChoiceChip(
                label: const Text('Show whole picture'),
                selected: s.imageFit == 'contain',
                onSelected: (_) => setState(() => s.imageFit = 'contain'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _imageEditor() {
    final s = _s;
    final has = (s.image ?? '').isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AdminLabel('Picture (optional, shown at the top of the step)'),
        if (has) ...[
          _resizablePreview(),
          const SizedBox(height: 10),
        ],
        AdminAddButton(
          label: _uploadingImage
              ? 'UPLOADING…'
              : has
              ? 'REPLACE PICTURE'
              : '+ ADD PICTURE',
          onTap: _pickImage,
        ),
        if (has) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => setState(() {
                s.image = null;
                s.imageCaption = '';
                s.imageAspect = kDefaultImageAspect;
                s.imageFit = 'cover';
              }),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('Remove picture'),
              style: TextButton.styleFrom(foregroundColor: LessonColors.wrong),
            ),
          ),
          const AdminLabel('Caption (optional)'),
          AdminField(
            initial: s.imageCaption,
            onChanged: (v) => s.imageCaption = v,
          ),
        ],
      ],
    );
  }

  void _save() {
    if (_uploadingImage) {
      _toast('Wait for the picture to finish uploading.');
      return;
    }
    if (_s.type.isQuestion) _syncOpts();
    Navigator.of(context).pop(_s);
  }

  // -------------------------------------------------------------------
  // BUILD
  // -------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Going back keeps the edits (same as SAVE STEP), so nothing is lost by
    // using the system back button.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _save();
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text('Step ${widget.index + 1} · ${_s.type.label}'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: adminSegmented<int>(
              value: _tab,
              options: const {0: 'Edit', 1: 'Preview', 2: 'JSON'},
              onChanged: _setTab,
            ),
          ),
          Expanded(
            child: switch (_tab) {
              0 => _editTab(),
              1 => _previewTab(),
              _ => _jsonTab(),
            },
          ),
          AdminBottomBar(
            children: [
              LessonButton(label: 'SAVE STEP', onPressed: _save),
            ],
          ),
        ],
      ),
    ),
    );
  }

  // -------------------------------------------------------------------
  // EDIT TAB
  // -------------------------------------------------------------------

  Widget _editTab() {
    final s = _s;
    return ListView(
      key: ValueKey('edit$_rev'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        const AdminLabel('Step title (shown in the editor only)'),
        AdminField(initial: s.title, onChanged: (v) => s.title = v),
        ..._typeFields(),
        if (s.type != StepType.recap) _imageEditor(),
        if (s.type != StepType.recap && s.type != StepType.circuitTask)
          _windowEditor(),
        if (s.type.isQuestion) ...[
          const AdminLabel('Explanation (used by Check why)'),
          LessonRichField(
            initial: s.explanation,
            minLines: 2,
            maxLines: 6,
            blocks: false,
            onChanged: (v) => s.explanation = v,
          ),
          const AdminLabel('Hint (optional)'),
          LessonRichField(
            initial: s.hint,
            minLines: 1,
            maxLines: 3,
            blocks: false,
            onChanged: (v) => s.hint = v,
          ),
        ],
      ],
    );
  }

  List<Widget> _typeFields() {
    final s = _s;
    switch (s.type) {
      case StepType.intro:
        return [
          const AdminLabel('Text — blank line = new paragraph; use the toolbar to style'),
          LessonRichField(
            initial: s.body.join('\n\n'),
            minLines: 5,
            maxLines: 12,
            onChanged: (v) => s.body = v
                .split(RegExp(r'\n\s*\n'))
                .map((p) => p.trim())
                .where((p) => p.isNotEmpty)
                .toList(),
          ),
        ];
      case StepType.voltsim:
        return [
          const AdminLabel('Instruction'),
          LessonRichField(
            initial: s.prompt,
            minLines: 2,
            maxLines: 6,
            onChanged: (v) => s.prompt = v,
          ),
        ];
      case StepType.multipleChoice:
      case StepType.multiSelect:
        final multi = s.type == StepType.multiSelect;
        return [
          const AdminLabel('Question'),
          LessonRichField(
            initial: s.prompt,
            minLines: 2,
            maxLines: 6,
            onChanged: (v) => s.prompt = v,
          ),
          if (multi) ...[
            const AdminLabel('Formula card (optional, one line per formula)'),
            AdminField(
              initial: s.formula ?? '',
              minLines: 1,
              maxLines: 4,
              mono: true,
              onChanged: (v) => s.formula = v,
            ),
            const AdminLabel('Instruction'),
            AdminField(
              initial: s.instruction ?? 'Select all correct answers.',
              onChanged: (v) => s.instruction = v,
            ),
          ],
          const AdminLabel('Options'),
          for (final o in _opts)
            Padding(
              key: ValueKey('opt${o.id}'),
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => setState(() {
                      if (multi) {
                        o.correct = !o.correct;
                      } else {
                        for (final other in _opts) {
                          other.correct = identical(other, o);
                        }
                      }
                      _syncOpts();
                    }),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        multi
                            ? (o.correct
                                  ? Icons.check_box_rounded
                                  : Icons.check_box_outline_blank_rounded)
                            : (o.correct
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_off_rounded),
                        color: o.correct ? AppColors.accent : AppColors.textMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    child: AdminField(
                      initial: o.text,
                      mono: true,
                      onChanged: (v) {
                        o.text = v;
                        _syncOpts();
                      },
                    ),
                  ),
                  IconButton(
                    onPressed: _opts.length <= 2
                        ? null
                        : () => setState(() {
                            _opts.remove(o);
                            _syncOpts();
                          }),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          AdminAddButton(
            label: '+ ADD OPTION',
            onTap: () => setState(() {
              _opts.add(_Opt('Option ${_opts.length + 1}', false));
              _syncOpts();
            }),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              multi
                  ? 'Tick every correct option.'
                  : 'Tap the circle next to the correct option.',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ),
        ];
      case StepType.fillBlank:
        return [
          const AdminLabel('Question'),
          LessonRichField(
            initial: s.prompt,
            minLines: 1,
            maxLines: 4,
            onChanged: (v) => s.prompt = v,
          ),
          const AdminLabel('Working — one line per row; put {{blank}} where the answer goes'),
          AdminField(
            initial: s.lines.join('\n'),
            minLines: 3,
            maxLines: 8,
            mono: true,
            onChanged: (v) => s.lines = v
                .split('\n')
                .where((l) => l.trim().isNotEmpty)
                .toList(),
          ),
          const AdminLabel('Answer tiles — separate with commas'),
          AdminField(
            initial: s.tokens.join(', '),
            mono: true,
            onChanged: (v) => setState(() {
              s.tokens = v
                  .split(',')
                  .map((t) => t.trim())
                  .where((t) => t.isNotEmpty)
                  .toList();
            }),
          ),
          const AdminLabel('Correct tile'),
          _Picker<String>(
            value: s.tokens.contains(s.answer) ? s.answer : null,
            placeholder: 'Choose the correct tile',
            items: {for (final t in s.tokens) t: t},
            onChanged: (v) => setState(() => s.answer = v),
          ),
        ];
      case StepType.circuitTask:
        return [
          const AdminLabel('What should the learner build?'),
          LessonRichField(
            initial: s.prompt,
            minLines: 2,
            maxLines: 6,
            onChanged: (v) => s.prompt = v,
          ),
          CircuitTaskEditor(
            task: s.task ??= CircuitTaskSpec(),
            lessonTitle: widget.lesson.title,
            onChanged: () {},
          ),
        ];
      case StepType.recap:
        return [
          const AdminLabel('Subtitle'),
          AdminField(initial: s.subtitle, onChanged: (v) => s.subtitle = v),
          const AdminLabel('Formula (optional, e.g. V = I × R)'),
          AdminField(
            initial: s.formula ?? '',
            mono: true,
            onChanged: (v) => s.formula = v,
          ),
          const AdminLabel('Items'),
          for (var i = 0; i < s.items.length; i++) _recapItem(i),
          AdminAddButton(
            label: '+ ADD ITEM',
            onTap: () => setState(
              () => s.items.add(const RecapItem(title: 'Skill', body: 'One line.')),
            ),
          ),
          const AdminLabel('Up next (title of the next lesson, optional)'),
          AdminField(initial: s.upNext, onChanged: (v) => s.upNext = v),
        ];
    }
  }

  Widget _recapItem(int i) {
    final s = _s;
    final item = s.items[i];
    var title = item.title;
    var body = item.body;
    var action = item.action ?? '';
    void commit() => s.items[i] = RecapItem(
      title: title,
      body: body,
      action: action.trim().isEmpty ? null : action.trim(),
    );
    return Padding(
      key: ValueKey('recap$i$_rev'),
      padding: const EdgeInsets.only(bottom: 10),
      child: LessonCard(
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: AdminField(
                    initial: title,
                    hint: 'Title',
                    onChanged: (v) {
                      title = v;
                      commit();
                    },
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => s.items.removeAt(i)),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 8),
            AdminField(
              initial: body,
              hint: 'One-line description',
              onChanged: (v) {
                body = v;
                commit();
              },
            ),
            const SizedBox(height: 8),
            AdminField(
              initial: action,
              hint: 'Button label (Try it / Open) — empty hides it',
              onChanged: (v) {
                action = v;
                commit();
              },
            ),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------------
  // WINDOW EDITOR
  // -------------------------------------------------------------------

  List<Map<String, dynamic>> _parts(WindowSpec w) => [
    for (final c in (w.circuit['components'] as List? ?? const []))
      Map<String, dynamic>.from(c as Map),
  ];

  Widget _windowEditor() {
    final s = _s;
    final w = s.window;
    final required = s.type == StepType.voltsim;
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: LessonCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Live VoltSim window',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ),
                if (!required)
                  Switch(
                    value: w != null,
                    onChanged: (on) => setState(() {
                      s.window = on ? _presetWindow() : null;
                    }),
                  ),
              ],
            ),
            if (w != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Circuit', style: TextStyle(color: AppColors.textSecondary)),
                  const SizedBox(width: 12),
                  AdminTag(
                    w.componentCount == 0 ? 'empty' : '${w.componentCount} parts',
                    color: AppColors.textPrimary,
                  ),
                ],
              ),
              const AdminLabel('Simulator type'),
              Wrap(
                spacing: 8,
                children: [
                  for (final t in const [
                    ('analog', 'Analog'),
                    ('digital', 'Digital'),
                  ])
                    ChoiceChip(
                      label: Text(t.$2),
                      selected: (w.isDigital ? 'digital' : 'analog') == t.$1,
                      onSelected: (_) {
                        if ((w.isDigital ? 'digital' : 'analog') == t.$1) return;
                        // Parts differ between the engines, so the circuit
                        // starts empty for the new type.
                        // A loaded circuit that already belongs to the chosen
                        // type is kept; anything else starts empty.
                        final keep =
                            WindowSpec.circuitSimulator(w.circuit) == t.$1;
                        setState(
                          () => s.window = w.copyWith(
                            simulator: t.$1,
                            circuit: keep ? null : const <String, dynamic>{},
                            showScope: t.$1 == 'digital' ? false : null,
                          ),
                        );
                      },
                    ),
                ],
              ),
              if (w.isDigital)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Digital windows use the logic simulator (no oscilloscope).',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                  ),
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!w.isDigital)
                    _ActionChip(
                      label: 'Battery + resistor',
                      icon: Icons.bolt_rounded,
                      onTap: () => setState(() => s.window = _presetWindow()),
                    ),
                  _ActionChip(
                    label: 'Build in VoltSim',
                    icon: Icons.edit_rounded,
                    onTap: () => _buildInVoltSim(w),
                  ),
                ],
              ),
              const AdminLabel('Adjustable by the learner'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < w.adjust.length; i++)
                    _ActionChip(
                      label: _adjustSummary(w.adjust[i]),
                      onTap: () => _editAdjust(w, i),
                    ),
                  _ActionChip(
                    label: '+ Add',
                    onTap: () => _editAdjust(w, null),
                  ),
                ],
              ),
              const AdminLabel('Learner access in VoltSim'),
              _lockSwitch(
                'Lock the Parts panel (learners cannot add parts or use the AI)',
                w.lockParts,
                (on) => setState(() => s.window = w.copyWith(lockParts: on)),
              ),
              _lockSwitch(
                'Lock the Settings panel',
                w.lockSettings,
                (on) => setState(() => s.window = w.copyWith(lockSettings: on)),
              ),
              const AdminLabel('Oscilloscope'),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Show an oscilloscope under the circuit (channels start from the readouts below)',
                      style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                    ),
                  ),
                  Switch(
                    value: w.showScope,
                    onChanged: w.isDigital
                        ? null
                        : (on) => setState(
                      () => s.window = w.copyWith(showScope: on),
                    ),
                  ),
                ],
              ),
              if (w.showScope)
                Row(
                  children: [
                    const Icon(Icons.height_rounded, size: 18, color: AppColors.textMuted),
                    Expanded(
                      child: Slider(
                        min: 160,
                        max: 480,
                        divisions: 16,
                        label: '${w.scopeHeight.round()}',
                        value: w.scopeHeight.clamp(160.0, 480.0).toDouble(),
                        onChanged: (v) => setState(
                          () => s.window = w.copyWith(scopeHeight: v),
                        ),
                      ),
                    ),
                  ],
                ),
              const AdminLabel('Readouts'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < w.readouts.length; i++)
                    _ActionChip(
                      label: '${w.readouts[i].label} · ${w.readouts[i].component}',
                      onTap: () => _editReadout(w, i),
                    ),
                  _ActionChip(
                    label: '+ Add',
                    onTap: () => _editReadout(w, null),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _lockSwitch(String text, bool value, ValueChanged<bool> onChanged) =>
      Row(
        children: [
          Icon(
            value ? Icons.lock_rounded : Icons.lock_open_rounded,
            size: 18,
            color: AppColors.textMuted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      );

  String _adjustSummary(AdjustSpec a) =>
      '${a.label} ${formatEng(a.min, '', trim: true).trim()}–'
      '${formatEng(a.max, a.unit, trim: true)}';

  Future<void> _buildInVoltSim(WindowSpec w) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoltSimScreen(
          mode: w.isDigital ? SimulatorMode.digital : SimulatorMode.analog,
          initialCircuit: w.componentCount == 0 ? null : w.circuit,
          // Settings changed in VoltSim's settings drawer belong to this
          // lesson window, not to the author's own VoltSim settings.
          lessonSettings: w.settings,
          onLessonSettingsChanged: (settings) {
            if (!mounted) return;
            setState(
              () => _s.window = (_s.window ?? w).copyWith(settings: settings),
            );
          },
          onSaveToLesson: (circuit) {
            setState(
              () => _s.window = (_s.window ?? w).copyWith(circuit: circuit),
            );
          },
        ),
      ),
    );
  }

  static const _unitByParam = {
    'ohms': 'Ω',
    'maxOhms': 'Ω',
    'volts': 'V',
    'rmsVolts': 'V',
    'amps': 'A',
    'farads': 'F',
    'henries': 'H',
    'frequencyHz': 'Hz',
  };

  Future<void> _editAdjust(WindowSpec w, int? index) async {
    final parts = _parts(w).where((p) {
      final params = p['params'];
      return params is Map && params.values.any((v) => v is num);
    }).toList();
    if (parts.isEmpty) {
      _toast('The circuit has no part with a numeric value yet.');
      return;
    }
    final existing = index == null ? null : w.adjust[index];

    var component = existing?.component ?? (parts.first['label'] as String);
    List<String> numericParams(String label) {
      final p = parts.firstWhere(
        (e) => e['label'] == label,
        orElse: () => parts.first,
      );
      return [
        for (final e in (p['params'] as Map).entries)
          if (e.value is num) e.key as String,
      ];
    }

    var param = existing?.param ?? numericParams(component).first;
    var label = existing?.label ?? component;
    var min = existing?.min ?? 1.0;
    var max = existing?.max ?? 10.0;
    var step = existing?.step ?? 1.0;
    var unit = existing?.unit ?? (_unitByParam[param] ?? '');
    var initial = existing?.initial;

    final result = await showDialog<({AdjustSpec? spec, bool delete})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: LessonColors.panel,
          title: Text(existing == null ? 'Add adjustable' : 'Edit adjustable'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AdminLabel('Component'),
                _Picker<String>(
                  value: component,
                  items: {for (final p in parts) p['label'] as String: p['label'] as String},
                  onChanged: (v) => setD(() {
                    component = v;
                    param = numericParams(v).first;
                    unit = _unitByParam[param] ?? unit;
                    label = v;
                  }),
                ),
                const AdminLabel('Value'),
                _Picker<String>(
                  value: param,
                  items: {for (final p in numericParams(component)) p: p},
                  onChanged: (v) => setD(() {
                    param = v;
                    unit = _unitByParam[v] ?? unit;
                  }),
                ),
                const AdminLabel('Label shown to the learner'),
                AdminField(initial: label, onChanged: (v) => label = v),
                const AdminLabel('Min (e.g. 1k)'),
                AdminField(initial: formatEng(min, '', trim: true).trim(), onChanged: (v) => min = parseEng(v) ?? min),
                const AdminLabel('Max'),
                AdminField(initial: formatEng(max, '', trim: true).trim(), onChanged: (v) => max = parseEng(v) ?? max),
                const AdminLabel('Step'),
                AdminField(initial: formatEng(step, '', trim: true).trim(), onChanged: (v) => step = parseEng(v) ?? step),
                const AdminLabel('Starting value (optional)'),
                AdminField(
                  initial: initial == null ? '' : formatEng(initial!, '', trim: true).trim(),
                  onChanged: (v) => initial = parseEng(v),
                ),
                const AdminLabel('Unit symbol'),
                AdminField(initial: unit, onChanged: (v) => unit = v),
              ],
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, (spec: null, delete: true)),
                child: const Text('Delete', style: TextStyle(color: LessonColors.wrong)),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(
                ctx,
                (
                  spec: AdjustSpec(
                    component: component,
                    param: param,
                    label: label.isEmpty ? component : label,
                    min: min,
                    max: max,
                    step: step,
                    unit: unit,
                    initial: initial,
                  ),
                  delete: false,
                ),
              ),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (result == null) return; // dismissed / cancelled
    final list = List<AdjustSpec>.of(w.adjust);
    setState(() {
      final saved = result.spec;
      if (result.delete || saved == null) {
        if (index != null) list.removeAt(index);
      } else if (index == null) {
        list.add(saved);
      } else {
        list[index] = saved;
      }
      _s.window = w.copyWith(adjust: list);
    });
  }

  Future<void> _editReadout(WindowSpec w, int? index) async {
    final parts = _parts(w).where((p) => p['type'] != 'Ground').toList();
    if (parts.isEmpty) {
      _toast('The circuit has no parts yet.');
      return;
    }
    final existing = index == null ? null : w.readouts[index];
    var kind = existing?.kind ?? ReadoutKind.current;
    var component = existing?.component ?? (parts.first['label'] as String);
    var label = existing?.label ?? 'I';

    final picked = await showDialog<({ReadoutSpec? spec, bool delete})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: LessonColors.panel,
          title: Text(existing == null ? 'Add readout' : 'Edit readout'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AdminLabel('Shows'),
                _Picker<ReadoutKind>(
                  value: kind,
                  items: const {
                    ReadoutKind.current: 'Current through the part',
                    ReadoutKind.voltage: 'Voltage across the part',
                  },
                  onChanged: (v) => setD(() {
                    kind = v;
                    label = v == ReadoutKind.current ? 'I' : 'V($component)';
                  }),
                ),
                const AdminLabel('Component'),
                _Picker<String>(
                  value: component,
                  items: {for (final p in parts) p['label'] as String: p['label'] as String},
                  onChanged: (v) => setD(() => component = v),
                ),
                const AdminLabel('Label'),
                AdminField(initial: label, onChanged: (v) => label = v),
              ],
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, (spec: null, delete: true)),
                child: const Text('Delete', style: TextStyle(color: LessonColors.wrong)),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(
                ctx,
                (
                  spec: ReadoutSpec(kind: kind, component: component, label: label),
                  delete: false,
                ),
              ),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (picked == null) return; // dismissed / cancelled
    final list = List<ReadoutSpec>.of(w.readouts);
    setState(() {
      final saved = picked.spec;
      if (picked.delete || saved == null) {
        if (index != null) list.removeAt(index);
      } else if (index == null) {
        list.add(saved);
      } else {
        list[index] = saved;
      }
      _s.window = w.copyWith(readouts: list);
    });
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  // -------------------------------------------------------------------
  // PREVIEW TAB  (the real LessonPlayerScreen, nothing saved)
  // -------------------------------------------------------------------

  Widget _previewTab() {
    if (_s.type.isQuestion) _syncOpts();
    final copy = LessonStep.fromJson(_s.toJson());
    final preview = Lesson(
      title: widget.lesson.title,
      path: widget.lesson.path,
      order: widget.lesson.order,
      xp: widget.lesson.xp,
      published: true,
      assessment: widget.lesson.assessment,
      passMark: widget.lesson.passMark,
      steps: [copy],
    );
    final outcomes = _s.type.isQuestion
        ? const {0: 'Question', 1: 'Correct', 2: 'Incorrect'}
        : const {0: 'Step'};
    final outcome = _s.type.isQuestion ? _outcome : 0;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: adminSegmented<int>(
            value: outcome,
            options: outcomes,
            onChanged: (v) => setState(() => _outcome = v),
          ),
        ),
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: 390 / 760,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: LessonColors.line, width: 2),
                ),
                clipBehavior: Clip.antiAlias,
                child: LessonPlayerScreen(
                  key: ValueKey('preview$outcome${jsonEncode(copy.toJson()).hashCode}'),
                  lesson: preview,
                  preview: true,
                  embedded: true,
                  previewOutcome: outcome == 0 ? null : outcome == 1,
                ),
              ),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 6, 20, 8),
          child: Text(
            'Rendered by the same widgets the learner sees.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------
  // JSON TAB
  // -------------------------------------------------------------------

  Widget _jsonTab() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
    children: [
      AdminField(
        key: ValueKey('json$_rev${_json.hashCode == 0 ? 0 : 1}'),
        initial: _json,
        minLines: 14,
        maxLines: 30,
        mono: true,
        onChanged: (v) => _json = v,
      ),
      if (_jsonError != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_jsonError!, style: const TextStyle(color: LessonColors.wrong, fontSize: 12)),
        ),
      const SizedBox(height: 12),
      LessonButton(label: 'APPLY JSON', outlined: true, onPressed: _applyJson),
    ],
  );
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({required this.label, required this.onTap, this.icon});
  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(10),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: LessonColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.7), width: 1.2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 15, color: AppColors.accent),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: const TextStyle(
              color: AppColors.accent,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Dropdown replacement built on PopupMenuButton (stable across Flutter
/// versions). [items] maps each value to its label.
class _Picker<T> extends StatelessWidget {
  const _Picker({
    required this.value,
    required this.items,
    required this.onChanged,
    this.placeholder = 'Choose…',
  });

  final T? value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;
  final String placeholder;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    onSelected: onChanged,
    itemBuilder: (_) => [
      for (final e in items.entries)
        PopupMenuItem<T>(value: e.key, child: Text(e.value)),
    ],
    child: Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: LessonColors.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: LessonColors.line, width: 1.5),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              value == null ? placeholder : (items[value] ?? placeholder),
              style: TextStyle(
                fontSize: 15,
                color: value == null ? AppColors.textMuted : AppColors.textPrimary,
              ),
            ),
          ),
          const Icon(Icons.expand_more_rounded, color: AppColors.textMuted),
        ],
      ),
    ),
  );
}
