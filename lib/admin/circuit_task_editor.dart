import 'package:material_ui/material_ui.dart';

import '../lessons/lesson_circuit.dart';
import '../lessons/lesson_models.dart';
import '../lessons/lesson_ui.dart';
import '../lessons/unit_format.dart';
import '../theme/app_theme.dart';
import 'package:voltsim/voltSim/voltsim_screen.dart';
import 'admin_widgets.dart';

/// Editor for a "Build a circuit" step's task: optional starting circuit,
/// the list of checks, and a "Test it" run of the real checker.
class CircuitTaskEditor extends StatefulWidget {
  const CircuitTaskEditor({
    super.key,
    required this.task,
    required this.lessonTitle,
    required this.onChanged,
  });

  final CircuitTaskSpec task;
  final String lessonTitle;
  final VoidCallback onChanged;

  @override
  State<CircuitTaskEditor> createState() => _CircuitTaskEditorState();
}

class _CircuitTaskEditorState extends State<CircuitTaskEditor> {
  CircuitTaskSpec get _t => widget.task;
  CircuitTaskResult? _test;
  bool _testing = false;
  int _rev = 0;

  void _changed(VoidCallback f) {
    setState(f);
    _test = null;
    widget.onChanged();
  }

  Future<Map<String, dynamic>?> _openSim({
    Map<String, dynamic>? start,
    required String label,
  }) async {
    Map<String, dynamic>? out;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoltSimScreen(
          initialCircuit: start,
          lessonTitle: widget.lessonTitle,
          saveToLessonLabel: label,
          onSaveToLesson: (json) => out = json,
        ),
      ),
    );
    return out;
  }

  Future<void> _editStart() async {
    final c = await _openSim(start: _t.start, label: 'Use as starting circuit');
    if (c == null || !mounted) return;
    _changed(() => _t.start = c);
  }

  Future<void> _runTest() async {
    final c = await _openSim(start: _t.start, label: 'Check this circuit');
    if (c == null || !mounted) return;
    setState(() => _testing = true);
    final r = await gradeCircuit(_t, c);
    if (!mounted) return;
    setState(() {
      _test = r;
      _testing = false;
    });
  }

  Future<void> _addCheck() async {
    final kind = await showModalBottomSheet<TaskCheckKind>(
      context: context,
      backgroundColor: LessonColors.panel,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final k in TaskCheckKind.values)
              ListTile(
                leading: Icon(_kindIcon(k), color: AppColors.accent),
                title: Text(k.label),
                subtitle: Text(
                  _kindHelp(k),
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                onTap: () => Navigator.of(ctx).pop(k),
              ),
          ],
        ),
      ),
    );
    if (kind == null) return;
    _changed(() {
      _t.checks.add(TaskCheck(
        kind: kind,
        target: kind == TaskCheckKind.noBlown ? '' : 'LED',
      ));
      _rev++;
    });
  }

  static IconData _kindIcon(TaskCheckKind k) => switch (k) {
    TaskCheckKind.part => Icons.widgets_outlined,
    TaskCheckKind.current => Icons.trending_flat_rounded,
    TaskCheckKind.voltage => Icons.bolt_rounded,
    TaskCheckKind.noBlown => Icons.local_fire_department_outlined,
  };

  static String _kindHelp(TaskCheckKind k) => switch (k) {
    TaskCheckKind.part => 'The circuit must contain this part (or N of them)',
    TaskCheckKind.current => 'Current through a part must be in a range',
    TaskCheckKind.voltage => 'Voltage across a part must be in a range',
    TaskCheckKind.noBlown => 'No part may be overloaded and burn out',
  };

  @override
  Widget build(BuildContext context) {
    final startParts = _t.start == null ? 0 : circuitComponentCount(_t.start!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AdminLabel('Starting circuit (optional)'),
        Row(
          children: [
            Expanded(
              child: Text(
                startParts == 0
                    ? 'Learners start from an empty board.'
                    : 'Learners start from a circuit with $startParts parts.',
                style: const TextStyle(color: AppColors.textSecondary),
              ),
            ),
            TextButton(
              onPressed: _editStart,
              child: Text(startParts == 0 ? 'Set' : 'Edit'),
            ),
            if (startParts > 0)
              TextButton(
                onPressed: () => _changed(() => _t.start = null),
                child: const Text('Clear'),
              ),
          ],
        ),
        const AdminLabel('Learner access in VoltSim'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text(
            'Lock the Settings panel',
            style: TextStyle(fontSize: 13),
          ),
          value: _t.lockSettings,
          onChanged: (on) => _changed(() => _t.lockSettings = on),
        ),
        const AdminLabel('Checks — all must pass'),
        for (var i = 0; i < _t.checks.length; i++)
          _CheckCard(
            key: ValueKey('chk-$_rev-$i'),
            check: _t.checks[i],
            onChanged: () => _changed(() {}),
            onDelete: () => _changed(() {
              _t.checks.removeAt(i);
              _rev++;
            }),
          ),
        OutlinedButton.icon(
          onPressed: _addCheck,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add check'),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _testing || _t.checks.isEmpty ? null : _runTest,
          icon: _testing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.play_arrow_rounded),
          label: const Text('Test it: build a circuit and run the checks'),
        ),
        if (_test != null) _testResult(_test!),
      ],
    );
  }

  Widget _testResult(CircuitTaskResult r) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: LessonColors.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            r.passed ? 'PASSES' : 'FAILS',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              color: r.passed ? AppColors.accent : LessonColors.wrong,
            ),
          ),
          if (r.problem != null)
            Text(r.problem!, style: const TextStyle(color: LessonColors.wrong)),
          for (final o in r.outcomes)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${o.passed ? '✓' : '✗'} ${o.check.describe()} — ${o.detail}',
                style: TextStyle(
                  fontSize: 13,
                  color: o.passed ? AppColors.textSecondary : LessonColors.wrong,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CheckCard extends StatelessWidget {
  const _CheckCard({
    super.key,
    required this.check,
    required this.onChanged,
    required this.onDelete,
  });

  final TaskCheck check;
  final VoidCallback onChanged;
  final VoidCallback onDelete;

  String _fmt(double? v) =>
      v == null ? '' : formatEng(v, '', trim: true).replaceAll(' ', '');

  @override
  Widget build(BuildContext context) {
    final c = check;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
      decoration: BoxDecoration(
        color: LessonColors.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  c.kind.label.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 12,
                    letterSpacing: 1,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textMuted,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Remove check',
                icon: const Icon(Icons.delete_outline_rounded, size: 20),
                onPressed: onDelete,
              ),
            ],
          ),
          if (c.kind != TaskCheckKind.noBlown) ...[
            Row(
              children: [
                DropdownButton<bool>(
                  value: c.byType,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: true, child: Text('Part type')),
                    DropdownMenuItem(value: false, child: Text('Part label')),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    c.byType = v;
                    onChanged();
                  },
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: c.byType
                      ? Autocomplete<String>(
                          initialValue: TextEditingValue(text: c.target),
                          optionsBuilder: (v) {
                            final q = v.text.toLowerCase();
                            return kTaskPartTypes.where(
                              (t) => t.toLowerCase().contains(q),
                            );
                          },
                          onSelected: (t) {
                            c.target = t;
                            onChanged();
                          },
                          fieldViewBuilder: (ctx, ctl, focus, submit) =>
                              TextField(
                                controller: ctl,
                                focusNode: focus,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  hintText: 'e.g. LED, Resistor',
                                ),
                                onChanged: (v) {
                                  c.target = matchPartType(v) ?? v.trim();
                                  onChanged();
                                },
                              ),
                        )
                      : TextFormField(
                          initialValue: c.target,
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: 'e.g. R1 (label in the starting circuit)',
                          ),
                          onChanged: (v) {
                            c.target = v.trim();
                            onChanged();
                          },
                        ),
                ),
              ],
            ),
          ],
          if (c.kind == TaskCheckKind.part)
            Row(
              children: [
                const Text('At least'),
                const SizedBox(width: 10),
                SizedBox(
                  width: 60,
                  child: TextFormField(
                    initialValue: '${c.count}',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(isDense: true),
                    onChanged: (v) {
                      c.count = (int.tryParse(v) ?? 1).clamp(1, 99).toInt();
                      onChanged();
                    },
                  ),
                ),
              ],
            ),
          if (c.isMeasurement)
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: _fmt(c.min),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'Min (${c.unit})',
                      hintText: c.kind == TaskCheckKind.current ? '5m' : '1.5',
                    ),
                    onChanged: (v) {
                      c.min = v.trim().isEmpty ? null : parseEng(v);
                      onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    initialValue: _fmt(c.max),
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: 'Max (${c.unit})',
                      hintText: c.kind == TaskCheckKind.current ? '20m' : '3',
                    ),
                    onChanged: (v) {
                      c.max = v.trim().isEmpty ? null : parseEng(v);
                      onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ),
          const SizedBox(height: 4),
          Text(
            c.describe(),
            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
