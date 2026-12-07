import 'dart:convert';

import 'demo_lesson.dart' show ohmsLawCircuit;
import 'lesson_models.dart';
import 'unit_format.dart';

/// Volt's plain-text lesson format: much quicker to write than JSON (on a
/// phone, in a notes app, or by asking an AI), and converted to the same
/// [Lesson] the editor uses.
///
/// ```
/// # Ohm's law
/// path: Electricity basics
/// xp: 20
///
/// ## intro: Meet resistance
/// Resistance **slows** current down.
///
/// A blank line starts a new paragraph.
///
/// ## mcq: Predict the current
/// A 9 V battery drives a 3 Ω resistor. What current flows?
/// - 27 A
/// * 3 A                      <- a star marks the correct option
/// - 0.33 A
/// hint: Divide voltage by resistance.
/// why: I = V ÷ R = 9 ÷ 3 = 3 A.
///
/// ## multi: Which are true?
/// instruction: Select all correct answers.
/// formula: V = I × R
/// * More resistance, less current
/// * Doubling V doubles I
/// - Current is used up by the resistor
///
/// ## blank: Finish the working
/// Work out the current.
/// > I = V ÷ R
/// > I = 9 ÷ 3 = {{blank}} A
/// tiles: 3, 27, 0.33
/// answer: 3
///
/// ## voltsim: Try it live
/// Drag the resistor slider and watch the current.
///
/// ## build: Light the LED
/// Build a circuit that lights the LED without burning it out.
/// need: DC voltage source        <- part type (or a label like R1)
/// need: 2 x Resistor
/// current: LED | 5m..20m         <- amps; "5m.." = at least, "..20m" = at most
/// voltage: R1 | 1..3
/// safe: yes                      <- nothing may burn out
/// start: {…}                     <- optional starting circuit (JSON)
///
/// ## recap: Your toolkit so far
/// subtitle: Three things you can now do
/// formula: V = I × R
/// - Predict current | Divide voltage by resistance. | Try it
/// - Spot the trade-off | More resistance, less current.
/// next: Voltage divider
/// ```
///
/// A header line `assessment: 70` makes the lesson a module assessment with
/// a 70% pass mark (`assessment: yes` = 70%).
///
/// Any step may also have `image: https://…` (a JPEG, PNG, WebP or SVG link)
/// and `caption: …`; `imageaspect: 1.6` (width / height, 0.5 to 3) and
/// `imagefit: contain` set the picture window's shape.
/// A VoltSim
/// step gets a ready-made Ohm's-law window; change it in the editor (the
/// editor's "Copy as text" writes it back as a one-line `window: {…}`).
const String kLessonTextTemplate = '''# Lesson title
path: Course path shown under the title
xp: 20

## intro: Welcome
Start with a short hook. Use **bold**, *italic*, ==highlight== or {amber:colour}.

A blank line starts a new paragraph.

## mcq: First question
Ask the question here.
- Wrong option
* Correct option
- Another wrong option
hint: A nudge in the right direction.
why: Explain the answer (used by Check with AI).

## multi: Select all that apply
Ask the question here.
instruction: Select all correct answers.
* Correct one
* Correct two
- Wrong one
why: Explain the answers.

## blank: Finish the working
Complete the calculation.
> I = V ÷ R
> I = 9 ÷ 3 = {{blank}} A
tiles: 3, 27, 0.33
answer: 3
why: 9 divided by 3 is 3.

## build: Light the LED
Build a circuit that lights the LED without burning it out.
need: DC voltage source
need: Resistor
need: LED
current: LED | 5m..20m
safe: yes
why: A resistor in series limits the LED current.

## recap: Your toolkit so far
subtitle: Things you can now do
- Skill one | One line about it. | Try it
- Skill two | One line about it.
next: Name of the next lesson
''';

/// Step keywords accepted after `## ` (several spellings each).
const Map<String, StepType> _typeWords = {
  'intro': StepType.intro,
  'text': StepType.intro,
  'read': StepType.intro,
  'mcq': StepType.multipleChoice,
  'choice': StepType.multipleChoice,
  'multiple choice': StepType.multipleChoice,
  'multiple_choice': StepType.multipleChoice,
  'multi': StepType.multiSelect,
  'multi select': StepType.multiSelect,
  'multi_select': StepType.multiSelect,
  'select all': StepType.multiSelect,
  'blank': StepType.fillBlank,
  'fill': StepType.fillBlank,
  'fill blank': StepType.fillBlank,
  'fill_blank': StepType.fillBlank,
  'voltsim': StepType.voltsim,
  'sim': StepType.voltsim,
  'live': StepType.voltsim,
  'build': StepType.circuitTask,
  'task': StepType.circuitTask,
  'circuit task': StepType.circuitTask,
  'circuit_task': StepType.circuitTask,
  'recap': StepType.recap,
  'summary': StepType.recap,
};

const Map<StepType, String> _typeOut = {
  StepType.intro: 'intro',
  StepType.multipleChoice: 'mcq',
  StepType.multiSelect: 'multi',
  StepType.fillBlank: 'blank',
  StepType.voltsim: 'voltsim',
  StepType.circuitTask: 'build',
  StepType.recap: 'recap',
};

/// "LED" (a part type) or "R1" (a label) → (target, byType).
(String, bool) _taskTarget(String raw) {
  final t = raw.trim();
  final type = matchPartType(t);
  return type != null ? (type, true) : (t, false);
}

/// "5m..20m" / "5m.." / "..20m" / "12m" (exactly ±5%).
(double?, double?)? _taskRange(String raw) {
  final r = raw.replaceAll(' ', '');
  if (r.isEmpty) return (null, null);
  final dots = r.indexOf('..');
  if (dots < 0) {
    final v = parseEng(r);
    return v == null ? null : (v * 0.95, v * 1.05);
  }
  final a = r.substring(0, dots), b = r.substring(dots + 2);
  final lo = a.isEmpty ? null : parseEng(a);
  final hi = b.isEmpty ? null : parseEng(b);
  if ((a.isNotEmpty && lo == null) || (b.isNotEmpty && hi == null)) return null;
  return (lo, hi);
}

String _rangeOut(TaskCheck c) {
  String f(double? v) =>
      v == null ? '' : formatEng(v, '', trim: true).replaceAll(' ', '');
  return '${f(c.min)}..${f(c.max)}';
}

final RegExp _keyLine = RegExp(r'^([a-zA-Z]+)\s*:\s?(.*)$');
final RegExp _stepHead = RegExp(r'^##\s+([^:]+?)\s*(?::\s*(.*))?$');

/// True when [text] looks like the plain-text format rather than JSON.
bool looksLikeLessonText(String text) {
  final t = text.trimLeft();
  return t.isNotEmpty && !t.startsWith('{');
}

/// Parses the plain-text format. Problems come back as [LessonCheck]s with
/// line numbers; the lesson is still returned when it could be read at all,
/// followed by the usual [validateLesson] checks.
({Lesson? lesson, List<LessonCheck> checks}) parseLessonText(String text) {
  final checks = <LessonCheck>[];
  final lines = const LineSplitter().convert(text);
  final lesson = Lesson(title: '');
  var title = '';

  // Header: everything before the first "## ".
  var i = 0;
  for (; i < lines.length; i++) {
    final raw = lines[i];
    final line = raw.trim();
    if (line.startsWith('## ')) break;
    if (line.isEmpty) continue;
    if (line.startsWith('# ')) {
      title = line.substring(2).trim();
      continue;
    }
    final m = _keyLine.firstMatch(line);
    final key = m?.group(1)?.toLowerCase();
    final val = m?.group(2)?.trim() ?? '';
    switch (key) {
      case 'title':
        title = val;
      case 'path':
        lesson.path = val;
      case 'xp':
        final n = int.tryParse(val);
        if (n == null) {
          checks.add(LessonCheck(
              CheckLevel.error, 'Line ${i + 1}: xp must be a whole number.'));
        } else {
          lesson.xp = n;
        }
      case 'order':
        final n = int.tryParse(val);
        if (n != null) lesson.order = n;
      case 'assessment' || 'test' || 'exam':
        final v = val.toLowerCase().replaceAll('%', '').trim();
        if (v == 'no' || v == 'false' || v == 'off') {
          lesson.assessment = false;
        } else {
          lesson.assessment = true;
          final n = int.tryParse(v);
          if (n != null) lesson.passMark = n.clamp(1, 100).toInt();
        }
      case 'pass' || 'passmark':
        final n = int.tryParse(val.replaceAll('%', '').trim());
        if (n != null) lesson.passMark = n.clamp(1, 100).toInt();
      default:
        checks.add(LessonCheck(CheckLevel.warning,
            'Line ${i + 1}: ignored "$line" (before the first "## step").'));
    }
  }
  lesson.title = title;

  // Steps.
  final steps = <LessonStep>[];
  while (i < lines.length) {
    final head = _stepHead.firstMatch(lines[i].trim());
    final headLine = i + 1;
    i++;
    final start = i;
    while (i < lines.length && !lines[i].trim().startsWith('## ')) {
      i++;
    }
    if (head == null) continue;
    final word = head.group(1)!.trim().toLowerCase();
    final type = _typeWords[word];
    if (type == null) {
      checks.add(LessonCheck(
        CheckLevel.error,
        'Line $headLine: unknown step type "$word". Use intro, mcq, multi, '
        'blank, voltsim, build or recap.',
      ));
      continue;
    }
    final stepTitle = (head.group(2) ?? '').trim();
    steps.add(_parseStep(
      type,
      stepTitle.isEmpty ? type.label : stepTitle,
      lines.sublist(start, i),
      start + 1,
      checks,
    ));
  }
  lesson.steps = steps;

  if (title.isEmpty && steps.isEmpty) {
    return (
      lesson: null,
      checks: [
        const LessonCheck(CheckLevel.error,
            'Nothing recognised. Start with "# Lesson title", then add steps '
            'like "## intro: Welcome". Tap TEMPLATE for an example.'),
        ...checks,
      ],
    );
  }
  return (
    lesson: lesson,
    checks: [
      const LessonCheck(CheckLevel.ok, 'Lesson text read'),
      ...checks,
      ...validateLesson(lesson),
    ],
  );
}

LessonStep _parseStep(
  StepType type,
  String title,
  List<String> lines,
  int firstLine,
  List<LessonCheck> checks,
) {
  final s = LessonStep(type: type, title: title);
  final prose = <String>[]; // prompt / body lines, blank lines kept
  final options = <String>[];
  final correct = <int>[];
  final work = <String>[];
  final items = <RecapItem>[];
  final task = CircuitTaskSpec();

  for (var k = 0; k < lines.length; k++) {
    final raw = lines[k];
    final line = raw.trimRight();
    final t = line.trim();
    final n = firstLine + k;

    // Options (questions) and items (recap).
    final isStar = t.startsWith('* ') && !t.startsWith('**');
    final isDash = t.startsWith('- ');
    if ((isStar || isDash) &&
        (type == StepType.multipleChoice || type == StepType.multiSelect)) {
      if (isStar) correct.add(options.length);
      options.add(t.substring(2).trim());
      continue;
    }
    if (isDash && type == StepType.recap) {
      final parts = t.substring(2).split('|').map((p) => p.trim()).toList();
      items.add(RecapItem(
        title: parts[0],
        body: parts.length > 1 ? parts[1] : '',
        action: parts.length > 2 && parts[2].isNotEmpty ? parts[2] : null,
      ));
      continue;
    }
    // Working lines (fill in the blank).
    if (type == StepType.fillBlank && t.startsWith('>')) {
      work.add(t.substring(1).trim());
      continue;
    }

    final m = _keyLine.firstMatch(t);
    final key = m?.group(1)?.toLowerCase();
    final val = m?.group(2)?.trim() ?? '';
    var used = true;
    switch (key) {
      case 'hint' when type.isQuestion:
        s.hint = val;
      case 'why' || 'explanation' || 'explain' when type.isQuestion:
        s.explanation = val;
      case 'image' || 'picture':
        s.image = val.isEmpty ? null : val;
      case 'caption':
        s.imageCaption = val;
      case 'imageaspect' || 'imagesize':
        s.imageAspect = clampImageAspect(double.tryParse(val));
      case 'imagefit':
        s.imageFit = val.toLowerCase() == 'contain' ? 'contain' : 'cover';
      case 'instruction' when type == StepType.multiSelect:
        s.instruction = val;
      case 'formula'
          when type == StepType.multiSelect || type == StepType.recap:
        s.formula = s.formula == null || s.formula!.isEmpty
            ? val
            : '${s.formula}\n$val';
      case 'tiles' || 'tokens' when type == StepType.fillBlank:
        s.tokens = val
            .split(',')
            .map((x) => x.trim())
            .where((x) => x.isNotEmpty)
            .toList();
      case 'answer' when type == StepType.fillBlank:
        s.answer = val;
      case 'subtitle' when type == StepType.recap:
        s.subtitle = val;
      case 'next' || 'upnext' when type == StepType.recap:
        s.upNext = val;
      case 'need' || 'part' || 'uses' when type == StepType.circuitTask:
        final m2 = RegExp(r'^(\d+)\s*[x×]?\s+(.+)$').firstMatch(val);
        final count = m2 == null ? 1 : int.parse(m2.group(1)!);
        final (target, byType) = _taskTarget(m2?.group(2) ?? val);
        task.checks.add(TaskCheck(
          kind: TaskCheckKind.part,
          target: target,
          byType: byType,
          count: count,
        ));
      case 'current' || 'voltage' when type == StepType.circuitTask:
        final parts = val.split('|');
        final (target, byType) = _taskTarget(parts.first);
        final range = _taskRange(parts.length > 1 ? parts[1] : '');
        if (range == null) {
          checks.add(LessonCheck(CheckLevel.error,
              'Line $n: couldn\'t read the range. Write it like 5m..20m.'));
        }
        task.checks.add(TaskCheck(
          kind: key == 'current' ? TaskCheckKind.current : TaskCheckKind.voltage,
          target: target,
          byType: byType,
          min: range?.$1,
          max: range?.$2,
        ));
      case 'safe' || 'noblown' when type == StepType.circuitTask:
        final v = val.toLowerCase();
        if (v != 'no' && v != 'false') {
          task.checks.add(TaskCheck(kind: TaskCheckKind.noBlown));
        }
      case 'start' when type == StepType.circuitTask:
        try {
          task.start = Map<String, dynamic>.from(jsonDecode(val) as Map);
        } catch (_) {
          checks.add(LessonCheck(CheckLevel.error,
              'Line $n: the starting circuit is not valid JSON.'));
        }
      case 'window' when type == StepType.voltsim:
        try {
          final raw = jsonDecode(val);
          s.window = WindowSpec.fromJson(Map<String, dynamic>.from(raw as Map));
        } catch (_) {
          checks.add(LessonCheck(CheckLevel.error,
              'Line $n: the window is not valid JSON. Leave it out to get the '
              'default window, then change it in the editor.'));
        }
      default:
        used = false;
    }
    if (!used) prose.add(line);
  }

  // Trim blank lines around the prose.
  while (prose.isNotEmpty && prose.first.trim().isEmpty) {
    prose.removeAt(0);
  }
  while (prose.isNotEmpty && prose.last.trim().isEmpty) {
    prose.removeLast();
  }
  final text = prose.join('\n');

  switch (type) {
    case StepType.intro:
      s.body = text
          .split(RegExp(r'\n\s*\n'))
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList();
    case StepType.multipleChoice:
    case StepType.multiSelect:
      s.prompt = text;
      s.options = options;
      s.correct = correct;
      if (type == StepType.multipleChoice && correct.length > 1) {
        checks.add(LessonCheck(CheckLevel.warning,
            '"$title": an mcq has one answer, so only the first * counts. '
            'Use "## multi:" for several.'));
        s.correct = [correct.first];
      }
      if (type == StepType.multiSelect) {
        s.instruction ??= 'Select all correct answers.';
      }
    case StepType.fillBlank:
      s.prompt = text;
      s.lines = work;
    case StepType.voltsim:
      s.prompt = text;
      // No window given: start from the editor's Ohm's-law preset.
      s.window ??= WindowSpec(
        circuit: ohmsLawCircuit(),
        readouts: const [
          ReadoutSpec(kind: ReadoutKind.current, component: 'R1', label: 'I'),
          ReadoutSpec(kind: ReadoutKind.voltage, component: 'R1', label: 'V(R)'),
        ],
      );
    case StepType.circuitTask:
      s.prompt = text;
      s.task = task;
    case StepType.recap:
      s.items = items;
      if (text.isNotEmpty && s.subtitle.isEmpty) s.subtitle = text;
  }
  return s;
}

/// Writes [lesson] in the plain-text format (round-trips with
/// [parseLessonText]).
String lessonToText(Lesson lesson) {
  final b = StringBuffer()
    ..writeln('# ${lesson.title}');
  if (lesson.path.isNotEmpty) b.writeln('path: ${lesson.path}');
  b.writeln('xp: ${lesson.xp}');
  if (lesson.assessment) b.writeln('assessment: ${lesson.passMark}');

  for (final s in lesson.steps) {
    b
      ..writeln()
      ..writeln('## ${_typeOut[s.type]}: ${s.title}');
    void kv(String k, String? v) {
      if (v != null && v.trim().isNotEmpty) b.writeln('$k: ${v.trim()}');
    }

    switch (s.type) {
      case StepType.intro:
        b.writeln(s.body.join('\n\n'));
      case StepType.multipleChoice:
      case StepType.multiSelect:
        if (s.prompt.isNotEmpty) b.writeln(s.prompt);
        if (s.type == StepType.multiSelect) {
          kv('instruction', s.instruction);
          for (final f in (s.formula ?? '').split('\n')) {
            kv('formula', f);
          }
        }
        for (var o = 0; o < s.options.length; o++) {
          b.writeln('${s.correct.contains(o) ? '*' : '-'} ${s.options[o]}');
        }
      case StepType.fillBlank:
        if (s.prompt.isNotEmpty) b.writeln(s.prompt);
        for (final l in s.lines) {
          b.writeln('> $l');
        }
        kv('tiles', s.tokens.join(', '));
        kv('answer', s.answer);
      case StepType.voltsim:
        if (s.prompt.isNotEmpty) b.writeln(s.prompt);
        if (s.window != null) kv('window', jsonEncode(s.window!.toJson()));
      case StepType.circuitTask:
        if (s.prompt.isNotEmpty) b.writeln(s.prompt);
        final t = s.task;
        if (t != null) {
          for (final c in t.checks) {
            switch (c.kind) {
              case TaskCheckKind.part:
                kv('need', c.count > 1 ? '${c.count} x ${c.target}' : c.target);
              case TaskCheckKind.current:
                kv('current', '${c.target} | ${_rangeOut(c)}');
              case TaskCheckKind.voltage:
                kv('voltage', '${c.target} | ${_rangeOut(c)}');
              case TaskCheckKind.noBlown:
                kv('safe', 'yes');
            }
          }
          final json = t.toJson();
          if (json['start'] != null) kv('start', jsonEncode(json['start']));
        }
      case StepType.recap:
        kv('subtitle', s.subtitle);
        for (final f in (s.formula ?? '').split('\n')) {
          kv('formula', f);
        }
        for (final it in s.items) {
          b.writeln('- ${it.title} | ${it.body}'
              '${it.action != null ? ' | ${it.action}' : ''}');
        }
        kv('next', s.upNext);
    }
    kv('hint', s.hint);
    kv('why', s.explanation);
    kv('image', s.image);
    kv('caption', s.imageCaption);
    if ((s.image ?? '').isNotEmpty) {
      if ((s.imageAspect - kDefaultImageAspect).abs() > 0.005) {
        kv('imageaspect', s.imageAspect.toStringAsFixed(2));
      }
      if (s.imageFit == 'contain') kv('imagefit', 'contain');
    }
  }
  return b.toString();
}
