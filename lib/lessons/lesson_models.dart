/// Lesson content model + JSON (schema v1) parsing and validation.
///
/// A lesson is stored in `public.lessons.content` as:
/// ```json
/// {
///   "schema": 1,
///   "title": "Ohm's law", "path": "Basics", "order": 2, "xp": 10,
///   "steps": [ { "type": "intro", ... }, { "type": "multiple_choice", ... } ]
/// }
/// ```
/// Step types: intro, multiple_choice, fill_blank, multi_select, voltsim,
/// recap. Any step may carry a `window` (the live VoltSim window).
library;

import 'circuit_task.dart';

export 'circuit_task.dart';

const int kLessonSchema = 1;

/// Assessments are marked out of this many points.
const double kAssessmentMarks = 100;

/// Marks for one build-a-circuit step in an assessment.
const double kBuildMarks = 15;

enum StepType {
  intro('intro', 'Intro'),
  multipleChoice('multiple_choice', 'Multiple choice'),
  fillBlank('fill_blank', 'Fill in the blank'),
  multiSelect('multi_select', 'Multi-select'),
  voltsim('voltsim', 'VoltSim window'),
  circuitTask('circuit_task', 'Build a circuit'),
  recap('recap', 'Recap');

  const StepType(this.key, this.label);
  final String key;
  final String label;

  /// Scored steps (they count towards the lesson / assessment score).
  bool get isQuestion =>
      this == multipleChoice ||
      this == fillBlank ||
      this == multiSelect ||
      this == circuitTask;

  static StepType? fromKey(String? key) {
    for (final t in values) {
      if (t.key == key) return t;
    }
    return null;
  }
}

/// A value the learner may change in the live window.
/// Default shape of a lesson picture window (width / height).
const double kDefaultImageAspect = 1.6;

/// Keeps a picture window's shape between very tall (0.5) and a wide strip (3).
double clampImageAspect(double? v) =>
    (v == null || v.isNaN || v <= 0) ? kDefaultImageAspect : v.clamp(0.5, 3.0).toDouble();

class AdjustSpec {
  const AdjustSpec({
    required this.component,
    required this.param,
    required this.label,
    required this.min,
    required this.max,
    required this.step,
    required this.unit,
    this.initial,
  });

  /// Component label on the board, e.g. "R1".
  final String component;

  /// Param key, e.g. "ohms", "volts", "farads".
  final String param;

  /// Short name shown in the stepper, e.g. "R".
  final String label;
  final double min;
  final double max;
  final double step;

  /// Unit symbol for formatting: "Ω", "V", "F", "A"...
  final String unit;
  final double? initial;

  factory AdjustSpec.fromJson(Map<String, dynamic> m) => AdjustSpec(
    component: (m['component'] as String?) ?? '',
    param: (m['param'] as String?) ?? '',
    label: (m['label'] as String?) ?? ((m['component'] as String?) ?? ''),
    min: (m['min'] as num?)?.toDouble() ?? 0,
    max: (m['max'] as num?)?.toDouble() ?? 0,
    step: (m['step'] as num?)?.toDouble() ?? 1,
    unit: (m['unit'] as String?) ?? '',
    initial: (m['initial'] as num?)?.toDouble(),
  );

  Map<String, dynamic> toJson() => {
    'component': component,
    'param': param,
    'label': label,
    'min': min,
    'max': max,
    'step': step,
    'unit': unit,
    if (initial != null) 'initial': initial,
  };
}

enum ReadoutKind { current, voltage }

/// A live number shown under the window (I through a part, V across a part).
class ReadoutSpec {
  const ReadoutSpec({
    required this.kind,
    required this.component,
    required this.label,
  });

  final ReadoutKind kind;
  final String component;
  final String label;

  factory ReadoutSpec.fromJson(Map<String, dynamic> m) => ReadoutSpec(
    kind: m['kind'] == 'voltage' ? ReadoutKind.voltage : ReadoutKind.current,
    component: (m['component'] as String?) ?? '',
    label: (m['label'] as String?) ?? '',
  );

  Map<String, dynamic> toJson() => {
    'kind': kind == ReadoutKind.voltage ? 'voltage' : 'current',
    'component': component,
    'label': label,
  };
}

/// The live VoltSim window attached to a step.
class WindowSpec {
  const WindowSpec({
    required this.circuit,
    this.adjust = const [],
    this.readouts = const [],
    this.height = 210,
    this.settings = const {},
    this.showScope = false,
    this.scopeHeight = 240,
    this.lockParts = false,
    this.lockSettings = false,
    this.simulator = 'analog',
  });

  /// Which simulator runs this window: 'analog' (circuit solver, default) or
  /// 'digital' (logic simulator).
  final String simulator;

  /// A circuit that says it is digital can only run in the digital simulator,
  /// whatever the window's own setting says.
  bool get isDigital =>
      simulator == 'digital' || circuit['simulator'] == 'digital';

  /// Board JSON (see CircuitBoard.toJson).
  final Map<String, dynamic> circuit;
  final List<AdjustSpec> adjust;
  final List<ReadoutSpec> readouts;
  final double height;

  /// This window's own VoltSim settings (speed, time step, display switches),
  /// set by the author. Empty = the learner's own VoltSim settings apply.
  /// Kept here, apart from the user's saved VoltSim settings.
  final Map<String, dynamic> settings;

  /// Show an oscilloscope under the circuit on the lesson page. Its first
  /// channels are the [readouts].
  final bool showScope;

  /// Height of that oscilloscope window (logical pixels).
  final double scopeHeight;

  /// Learners cannot open VoltSim's Parts panel from this window (or use the
  /// AI assistant there).
  final bool lockParts;

  /// Learners cannot open VoltSim's Settings panel from this window.
  final bool lockSettings;

  int get componentCount => (circuit['components'] as List?)?.length ?? 0;

  factory WindowSpec.fromJson(Map<String, dynamic> m) => WindowSpec(
    circuit: Map<String, dynamic>.from((m['circuit'] as Map?) ?? const {}),
    adjust: [
      for (final a in (m['adjust'] as List? ?? const []))
        AdjustSpec.fromJson(Map<String, dynamic>.from(a as Map)),
    ],
    readouts: [
      for (final r in (m['readouts'] as List? ?? const []))
        ReadoutSpec.fromJson(Map<String, dynamic>.from(r as Map)),
    ],
    height: (m['height'] as num?)?.toDouble() ?? 210,
    settings: m['settings'] is Map
        ? Map<String, dynamic>.from(m['settings'] as Map)
        : const {},
    showScope: m['showScope'] == true,
    scopeHeight: ((m['scopeHeight'] as num?)?.toDouble() ?? 240)
        .clamp(160.0, 480.0)
        .toDouble(),
    lockParts: m['lockParts'] == true,
    lockSettings: m['lockSettings'] == true,
    // An explicit window setting wins; otherwise follow the circuit itself
    // (a circuit file saved from the digital simulator says so).
    simulator:
        (m['simulator'] ?? (m['circuit'] is Map ? (m['circuit'] as Map)['simulator'] : null)) ==
            'digital'
        ? 'digital'
        : 'analog',
  );

  /// The simulator a stored circuit was built for, or null when it does not say.
  static String? circuitSimulator(Map<String, dynamic> circuit) {
    final v = circuit['simulator'];
    return v == 'digital' || v == 'analog' ? v as String : null;
  }

  Map<String, dynamic> toJson() => {
    'circuit': circuit,
    'adjust': [for (final a in adjust) a.toJson()],
    'readouts': [for (final r in readouts) r.toJson()],
    'height': height,
    if (settings.isNotEmpty) 'settings': settings,
    if (showScope) 'showScope': true,
    if (showScope && scopeHeight != 240) 'scopeHeight': scopeHeight,
    if (lockParts) 'lockParts': true,
    if (lockSettings) 'lockSettings': true,
    if (isDigital) 'simulator': 'digital',
  };

  WindowSpec copyWith({
    Map<String, dynamic>? circuit,
    List<AdjustSpec>? adjust,
    List<ReadoutSpec>? readouts,
    Map<String, dynamic>? settings,
    bool? showScope,
    double? scopeHeight,
    bool? lockParts,
    bool? lockSettings,
    String? simulator,
  }) => WindowSpec(
    circuit: circuit ?? this.circuit,
    adjust: adjust ?? this.adjust,
    readouts: readouts ?? this.readouts,
    height: height,
    settings: settings ?? this.settings,
    showScope: showScope ?? this.showScope,
    scopeHeight: scopeHeight ?? this.scopeHeight,
    lockParts: lockParts ?? this.lockParts,
    lockSettings: lockSettings ?? this.lockSettings,
    simulator: simulator ?? this.simulator,
  );
}

class RecapItem {
  const RecapItem({required this.title, required this.body, this.action});
  final String title;
  final String body;

  /// Button label ("Try it", "Open"); null hides the button.
  final String? action;

  factory RecapItem.fromJson(Map<String, dynamic> m) => RecapItem(
    title: (m['title'] as String?) ?? '',
    body: (m['body'] as String?) ?? '',
    action: m['action'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'title': title,
    'body': body,
    if (action != null) 'action': action,
  };
}

class LessonStep {
  LessonStep({
    required this.type,
    this.title = '',
    this.prompt = '',
    this.body = const [],
    this.formula,
    this.instruction,
    this.options = const [],
    this.correct = const [],
    this.lines = const [],
    this.tokens = const [],
    this.answer = '',
    this.explanation = '',
    this.hint = '',
    this.window,
    this.subtitle = '',
    this.items = const [],
    this.upNext = '',
    this.image,
    this.imageCaption = '',
    this.imageAspect = kDefaultImageAspect,
    this.imageFit = 'cover',
    this.task,
  });

  StepType type;
  String title;

  /// The question / instruction paragraph.
  String prompt;

  /// Intro paragraphs (use **bold** for emphasis).
  List<String> body;

  /// Optional formula card (multi_select, recap). Lines separated by \n.
  String? formula;

  /// e.g. "Select all correct answers."
  String? instruction;

  // multiple_choice / multi_select
  List<String> options;

  /// Indices into [options] (one for multiple_choice, 1+ for multi_select).
  List<int> correct;

  // fill_blank: lines may contain "{{blank}}"; tokens are the tile bank.
  List<String> lines;
  List<String> tokens;
  String answer;

  /// Shown after answering ("Check why" / wrong-answer reasoning).
  String explanation;
  String hint;
  WindowSpec? window;

  // recap
  String subtitle;
  List<RecapItem> items;
  String upNext;

  /// Optional picture shown at the top of the step (public https URL of an
  /// image uploaded to the lesson-media bucket).
  String? image;
  String imageCaption;

  /// Shape of the picture window, width / height. The author sets it by
  /// dragging the window's bottom edge in the step editor (0.5 = twice as
  /// tall as wide, 3 = a wide strip).
  double imageAspect;

  /// 'cover' fills the window (edges may be trimmed); 'contain' shows the
  /// whole picture. SVG pictures are always shown whole.
  String imageFit;

  /// circuit_task: what to build and how it is checked.
  CircuitTaskSpec? task;

  factory LessonStep.fromJson(Map<String, dynamic> m) {
    final type = StepType.fromKey(m['type'] as String?) ?? StepType.intro;
    final win = m['window'];
    final correct = m['correct'];
    return LessonStep(
      type: type,
      title: (m['title'] as String?) ?? '',
      prompt: (m['prompt'] as String?) ?? '',
      body: [for (final b in (m['body'] as List? ?? const [])) '$b'],
      formula: m['formula'] as String?,
      instruction: m['instruction'] as String?,
      options: [for (final o in (m['options'] as List? ?? const [])) '$o'],
      correct: correct is List
          ? [for (final c in correct) (c as num).toInt()]
          : correct is num
          ? [correct.toInt()]
          : <int>[],
      lines: [for (final l in (m['lines'] as List? ?? const [])) '$l'],
      tokens: [for (final t in (m['tokens'] as List? ?? const [])) '$t'],
      answer: (m['answer'] as String?) ?? '',
      explanation: (m['explanation'] as String?) ?? '',
      hint: (m['hint'] as String?) ?? '',
      window: win is Map ? WindowSpec.fromJson(Map<String, dynamic>.from(win)) : null,
      subtitle: (m['subtitle'] as String?) ?? '',
      items: [
        for (final i in (m['items'] as List? ?? const []))
          RecapItem.fromJson(Map<String, dynamic>.from(i as Map)),
      ],
      upNext: (m['upNext'] as String?) ?? '',
      image: (m['image'] as String?)?.trim().isEmpty == true
          ? null
          : m['image'] as String?,
      imageCaption: (m['imageCaption'] as String?) ?? '',
      imageAspect: clampImageAspect((m['imageAspect'] as num?)?.toDouble()),
      imageFit: m['imageFit'] == 'contain' ? 'contain' : 'cover',
      task: m['task'] is Map
          ? CircuitTaskSpec.fromJson(Map<String, dynamic>.from(m['task'] as Map))
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'type': type.key,
    'title': title,
    if (prompt.isNotEmpty) 'prompt': prompt,
    if (body.isNotEmpty) 'body': body,
    if (formula != null && formula!.isNotEmpty) 'formula': formula,
    if (instruction != null && instruction!.isNotEmpty)
      'instruction': instruction,
    if (options.isNotEmpty) 'options': options,
    if (type == StepType.multipleChoice || type == StepType.multiSelect)
      'correct': type == StepType.multipleChoice
          ? (correct.isEmpty ? 0 : correct.first)
          : correct,
    if (lines.isNotEmpty) 'lines': lines,
    if (tokens.isNotEmpty) 'tokens': tokens,
    if (type == StepType.fillBlank) 'answer': answer,
    if (explanation.isNotEmpty) 'explanation': explanation,
    if (hint.isNotEmpty) 'hint': hint,
    if (window != null) 'window': window!.toJson(),
    if (subtitle.isNotEmpty) 'subtitle': subtitle,
    if (items.isNotEmpty) 'items': [for (final i in items) i.toJson()],
    if (upNext.isNotEmpty) 'upNext': upNext,
    if (image != null && image!.isNotEmpty) 'image': image,
    if (imageCaption.isNotEmpty) 'imageCaption': imageCaption,
    if ((imageAspect - kDefaultImageAspect).abs() > 0.005)
      'imageAspect': double.parse(imageAspect.toStringAsFixed(2)),
    if (imageFit == 'contain') 'imageFit': 'contain',
    if (type == StepType.circuitTask && task != null) 'task': task!.toJson(),
  };

  /// A blank step of [type] with sensible placeholder content.
  factory LessonStep.blank(StepType type) {
    switch (type) {
      case StepType.intro:
        return LessonStep(type: type, title: 'Intro', body: ['Write the intro here.']);
      case StepType.multipleChoice:
        return LessonStep(
          type: type,
          title: 'New question',
          prompt: 'Ask the question…',
          options: ['Option A', 'Option B'],
          correct: [0],
        );
      case StepType.fillBlank:
        return LessonStep(
          type: type,
          title: 'Fill in the blank',
          prompt: 'Complete the working.',
          lines: ['I = V ÷ R', 'I = {{blank}} mA'],
          tokens: ['1', '2', '3'],
          answer: '1',
        );
      case StepType.multiSelect:
        return LessonStep(
          type: type,
          title: 'Select all',
          prompt: 'Ask the question…',
          instruction: 'Select all correct answers.',
          options: ['Option A', 'Option B', 'Option C'],
          correct: [0, 1],
        );
      case StepType.voltsim:
        return LessonStep(type: type, title: 'Try it live', prompt: 'Change a value and watch what happens.');
      case StepType.circuitTask:
        return LessonStep(
          type: type,
          title: 'Build it',
          prompt: 'Build a circuit that lights the LED safely.',
          task: CircuitTaskSpec(
            checks: [
              TaskCheck(kind: TaskCheckKind.part, target: 'DC voltage source'),
              TaskCheck(kind: TaskCheckKind.part, target: 'Resistor'),
              TaskCheck(kind: TaskCheckKind.part, target: 'LED'),
              TaskCheck(
                kind: TaskCheckKind.current,
                target: 'LED',
                min: 0.005,
                max: 0.02,
              ),
              TaskCheck(kind: TaskCheckKind.noBlown),
            ],
          ),
        );
      case StepType.recap:
        return LessonStep(
          type: type,
          title: 'Recap',
          subtitle: 'What you can now do',
          items: [const RecapItem(title: 'Skill', body: 'One line about it.')],
        );
    }
  }
}

class Lesson {
  Lesson({
    this.id,
    required this.title,
    this.path = 'Basics',
    this.order = 1,
    this.xp = 10,
    this.published = false,
    this.assessment = false,
    this.passMark = 70,
    List<LessonStep>? steps,
  }) : steps = steps ?? [];

  /// Database id (null for a lesson that has not been saved yet, or a demo).
  int? id;
  String title;
  String path;
  int order;
  int xp;
  bool published;
  List<LessonStep> steps;

  /// A module assessment: scored, needs [passMark]% of the scored steps
  /// right to count as complete; otherwise the learner retries.
  bool assessment;

  /// Percent (1-100) needed to pass when [assessment] is on.
  int passMark;

  /// Where the lesson lives. These are database columns, not part of the
  /// content JSON. A lesson cannot be saved without a course and a module.
  String? courseId;
  String? moduleId;

  /// Display names (read-only, filled when loaded from the database).
  String? courseTitle;
  String? moduleTitle;

  /// Who wrote it (profiles.id). Null for the original seeded lessons.
  String? ownerId;

  bool get hasPlace => courseId != null && moduleId != null;

  /// Rough reading/doing time shown on the Learn tab.
  int get minutes {
    var seconds = 0;
    for (final s in steps) {
      seconds += s.type == StepType.circuitTask
          ? 150
          : s.type.isQuestion
          ? 40
          : 25;
    }
    return (seconds / 60).ceil().clamp(1, 60);
  }

  int get questionCount => steps.where((s) => s.type.isQuestion).length;

  /// Assessment marks per step (index-aligned with [steps]), adding up to
  /// [kAssessmentMarks]. Each circuit build is worth [kBuildMarks]; the rest
  /// is shared equally by the questions. Steps that aren't scored get 0.
  /// (If builds alone would use up the marks, they share what is left after
  /// reserving a tenth for the questions.)
  List<double> get stepMarks {
    final builds = steps.where((s) => s.type == StepType.circuitTask).length;
    final questions = questionCount - builds;
    var buildMark = kBuildMarks;
    if (questions == 0) {
      buildMark = builds == 0 ? 0 : kAssessmentMarks / builds;
    } else if (builds * kBuildMarks > kAssessmentMarks * 0.9) {
      buildMark = kAssessmentMarks * 0.9 / builds;
    }
    final questionMark =
        questions == 0 ? 0.0 : (kAssessmentMarks - builds * buildMark) / questions;
    return [
      for (final s in steps)
        s.type == StepType.circuitTask
            ? buildMark
            : s.type.isQuestion
            ? questionMark
            : 0.0,
    ];
  }

  /// First circuit in the lesson (used by "Replay in VoltSim").
  Map<String, dynamic>? get firstCircuit {
    for (final s in steps) {
      final w = s.window;
      if (w != null && w.componentCount > 0) return w.circuit;
    }
    return null;
  }

  Map<String, dynamic> toContentJson() => {
    'schema': kLessonSchema,
    'title': title,
    'path': path,
    'order': order,
    'xp': xp,
    if (assessment) 'assessment': true,
    if (assessment) 'passMark': passMark,
    'steps': [for (final s in steps) s.toJson()],
  };

  factory Lesson.fromContentJson(
    Map<String, dynamic> m, {
    int? id,
    bool published = false,
    String? fallbackTitle,
  }) {
    return Lesson(
      id: id,
      title: (m['title'] as String?) ?? fallbackTitle ?? 'Untitled lesson',
      path: (m['path'] as String?) ?? 'Basics',
      order: (m['order'] as num?)?.toInt() ?? 1,
      xp: (m['xp'] as num?)?.toInt() ?? 10,
      published: published,
      assessment: m['assessment'] == true,
      passMark: ((m['passMark'] as num?)?.toInt() ?? 70).clamp(1, 100),
      steps: [
        for (final s in (m['steps'] as List? ?? const []))
          LessonStep.fromJson(Map<String, dynamic>.from(s as Map)),
      ],
    );
  }
}

// =====================================================================
// VALIDATION  (the "CHECKS" list on the upload screen, and the publish gate)
// =====================================================================

enum CheckLevel { ok, warning, error }

class LessonCheck {
  const LessonCheck(this.level, this.message, {this.stepIndex});
  final CheckLevel level;
  final String message;

  /// 0-based step index the message is about, if any.
  final int? stepIndex;
}

/// Validates a lesson. Errors block publishing; warnings do not.
List<LessonCheck> validateLesson(Lesson lesson) {
  final out = <LessonCheck>[];
  if (lesson.title.trim().isEmpty) {
    out.add(const LessonCheck(CheckLevel.error, 'The lesson needs a title.'));
  }
  if (lesson.xp < 0 || lesson.xp > 100) {
    out.add(
      const LessonCheck(CheckLevel.error, 'XP must be between 0 and 100.'),
    );
  }
  if (lesson.assessment && lesson.questionCount == 0) {
    out.add(const LessonCheck(
      CheckLevel.error,
      'An assessment needs at least one question or build task.',
    ));
  }
  if (lesson.steps.isEmpty) {
    out.add(const LessonCheck(CheckLevel.error, 'The lesson has no steps.'));
  } else {
    out.add(
      LessonCheck(CheckLevel.ok, '${lesson.steps.length} steps recognised'),
    );
  }

  for (var i = 0; i < lesson.steps.length; i++) {
    final s = lesson.steps[i];
    final n = i + 1;
    void err(String m) =>
        out.add(LessonCheck(CheckLevel.error, 'Step $n: $m', stepIndex: i));
    void warn(String m) =>
        out.add(LessonCheck(CheckLevel.warning, 'Step $n: $m', stepIndex: i));

    final pic = s.image;
    if (pic != null && pic.isNotEmpty && !pic.startsWith('https://')) {
      err('the picture must be an https link (use ADD PICTURE to upload one).');
    }

    switch (s.type) {
      case StepType.multipleChoice:
      case StepType.multiSelect:
        if (s.prompt.trim().isEmpty) err('the question text is empty.');
        if (s.options.length < 2) err('needs at least 2 options.');
        if (s.correct.isEmpty) {
          err('no correct answer is marked.');
        } else {
          for (final c in s.correct) {
            if (c < 0 || c >= s.options.length) {
              err(
                'correct answer index $c is out of range '
                '(${s.options.length} options).',
              );
              break;
            }
          }
        }
        if (s.type == StepType.multiSelect && s.correct.length < 2) {
          warn('a multi-select usually has 2 or more correct answers.');
        }
        if (s.options.toSet().length != s.options.length) {
          warn('two options have the same text.');
        }
      case StepType.fillBlank:
        if (s.lines.where((l) => l.contains('{{blank}}')).isEmpty) {
          err('no line contains {{blank}}.');
        }
        if (s.tokens.length < 2) err('needs at least 2 answer tiles.');
        if (!s.tokens.contains(s.answer)) {
          err('the answer "${s.answer}" is not one of the tiles.');
        }
      case StepType.intro:
        if (s.body.isEmpty) warn('the intro has no text.');
      case StepType.voltsim:
        if (s.window == null) err('a VoltSim step needs a window.');
      case StepType.circuitTask:
        final t = s.task;
        if (s.prompt.trim().isEmpty) err('say what the learner should build.');
        if (t == null || t.checks.isEmpty) {
          err('a build task needs at least one check.');
        } else {
          for (final c in t.checks) {
            if (c.kind == TaskCheckKind.noBlown) continue;
            if (c.target.trim().isEmpty) {
              err('a check has no part.');
            } else if (c.byType && matchPartType(c.target) == null) {
              err('"${c.target}" is not a VoltSim part type.');
            }
            if (c.isMeasurement) {
              if (c.min == null && c.max == null) {
                warn('"${c.describe()}" has no range, so any reading passes.');
              }
              if (c.min != null && c.max != null && c.max! < c.min!) {
                err('"${c.describe()}" has max below min.');
              }
            }
          }
          if (!t.checks.any((c) => c.isMeasurement)) {
            warn('no current/voltage check: only the parts are counted.');
          }
        }
      case StepType.recap:
        if (s.items.isEmpty) warn('the recap lists nothing.');
    }

    if (s.type.isQuestion && s.explanation.trim().isEmpty) {
      warn('no explanation, so Check why will be hidden.');
    }

    final w = s.window;
    if (w != null) {
      if (w.componentCount == 0) {
        err('the VoltSim window has an empty circuit.');
      } else {
        final labels = <String>{
          for (final c in (w.circuit['components'] as List? ?? const []))
            ((c as Map)['label'] ?? '') as String,
        };
        for (final a in w.adjust) {
          if (!labels.contains(a.component)) {
            err('adjustable "${a.component}" is not in the circuit.');
          }
          if (a.max <= a.min) {
            err('adjustable "${a.label}" has max ≤ min.');
          }
          if (a.step <= 0) err('adjustable "${a.label}" has a step ≤ 0.');
        }
        for (final r in w.readouts) {
          if (!labels.contains(r.component)) {
            err('readout "${r.label}" points at "${r.component}", which is not in the circuit.');
          }
        }
      }
    }
  }
  return out;
}

bool hasBlockingErrors(List<LessonCheck> checks) =>
    checks.any((c) => c.level == CheckLevel.error);

/// Parses pasted/uploaded JSON text. Returns the lesson, or null with
/// [LessonCheck] errors explaining why not.
({Lesson? lesson, List<LessonCheck> checks}) parseLessonJson(
  String text,
  Object? Function(String) decode,
) {
  Object? raw;
  try {
    raw = decode(text);
  } catch (e) {
    return (
      lesson: null,
      checks: [LessonCheck(CheckLevel.error, 'Not valid JSON: $e')],
    );
  }
  if (raw is! Map) {
    return (
      lesson: null,
      checks: const [
        LessonCheck(CheckLevel.error, 'The top level must be a JSON object.'),
      ],
    );
  }
  final map = Map<String, dynamic>.from(raw);
  final schema = (map['schema'] as num?)?.toInt();
  if (schema != kLessonSchema) {
    return (
      lesson: null,
      checks: [
        LessonCheck(
          CheckLevel.error,
          'Unsupported schema "${map['schema']}". Expected $kLessonSchema.',
        ),
      ],
    );
  }
  try {
    final lesson = Lesson.fromContentJson(map);
    return (
      lesson: lesson,
      checks: [
        const LessonCheck(CheckLevel.ok, 'Valid JSON, schema v1'),
        ...validateLesson(lesson),
      ],
    );
  } catch (e) {
    return (
      lesson: null,
      checks: [LessonCheck(CheckLevel.error, 'Could not read the steps: $e')],
    );
  }
}
