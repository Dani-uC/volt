/// "Build a circuit" lesson steps: what the learner must build, and the
/// automatic checker that runs the learner's circuit in VoltSim's engine.
///
/// Stored inside a step as:
/// ```json
/// "task": {
///   "start": { ...circuit json, optional... },
///   "checks": [
///     {"kind": "part",    "target": "LED", "byType": true, "count": 1},
///     {"kind": "current", "target": "LED", "byType": true, "min": 0.005, "max": 0.02},
///     {"kind": "voltage", "target": "R1",  "min": 1, "max": 3},
///     {"kind": "noBlown"}
///   ]
/// }
/// ```
library;

import 'dart:async';

import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/component_limits.dart' show isBlown;
import 'package:voltsim/voltSim/component_palette.dart' show kComponentPalette;
import 'package:voltsim/voltSim/voltSim_Engine/sim_controller.dart';
import 'lesson_circuit.dart';
import 'unit_format.dart';

enum TaskCheckKind {
  part('part', 'Uses a part'),
  current('current', 'Current through'),
  voltage('voltage', 'Voltage across'),
  noBlown('noBlown', 'Nothing burns out');

  const TaskCheckKind(this.key, this.label);
  final String key;
  final String label;

  static TaskCheckKind fromKey(String? k) =>
      values.firstWhere((v) => v.key == k, orElse: () => TaskCheckKind.part);
}

/// Every VoltSim part type name, e.g. "Resistor", "LED", "DC voltage source".
List<String> get kTaskPartTypes => [
  for (final d in kComponentPalette) d.type,
];

/// True when [name] is a VoltSim part type (case-insensitive).
String? matchPartType(String name) {
  final n = name.trim().toLowerCase();
  for (final t in kTaskPartTypes) {
    if (t.toLowerCase() == n) return t;
  }
  return null;
}

class TaskCheck {
  TaskCheck({
    required this.kind,
    this.target = '',
    this.byType = true,
    this.count = 1,
    this.min,
    this.max,
  });

  TaskCheckKind kind;

  /// A part type ("LED") when [byType], else a part label ("R1").
  String target;
  bool byType;

  /// [TaskCheckKind.part]: at least this many.
  int count;

  /// [TaskCheckKind.current] (A) / [TaskCheckKind.voltage] (V), magnitude.
  double? min;
  double? max;

  bool get isMeasurement =>
      kind == TaskCheckKind.current || kind == TaskCheckKind.voltage;

  String get unit => kind == TaskCheckKind.current ? 'A' : 'V';

  String get _who => byType ? 'any $target' : target;

  String get _range {
    final lo = min, hi = max;
    if (lo != null && hi != null) {
      return '${formatEng(lo, unit, trim: true)} – ${formatEng(hi, unit, trim: true)}';
    }
    if (lo != null) return 'at least ${formatEng(lo, unit, trim: true)}';
    if (hi != null) return 'at most ${formatEng(hi, unit, trim: true)}';
    return 'flowing';
  }

  /// What the learner reads in the task list.
  String describe() {
    switch (kind) {
      case TaskCheckKind.part:
        return count <= 1
            ? (byType ? 'Use a $target' : 'Include $target')
            : 'Use at least $count × $target';
      case TaskCheckKind.current:
        return 'Current through $_who: $_range';
      case TaskCheckKind.voltage:
        return 'Voltage across $_who: $_range';
      case TaskCheckKind.noBlown:
        return 'Nothing burns out';
    }
  }

  factory TaskCheck.fromJson(Map<String, dynamic> m) => TaskCheck(
    kind: TaskCheckKind.fromKey(m['kind'] as String?),
    target: (m['target'] as String?) ?? '',
    byType: m['byType'] != false,
    count: (m['count'] as num?)?.toInt() ?? 1,
    min: (m['min'] as num?)?.toDouble(),
    max: (m['max'] as num?)?.toDouble(),
  );

  Map<String, dynamic> toJson() => {
    'kind': kind.key,
    if (kind != TaskCheckKind.noBlown) 'target': target,
    if (kind != TaskCheckKind.noBlown) 'byType': byType,
    if (kind == TaskCheckKind.part) 'count': count,
    if (isMeasurement && min != null) 'min': min,
    if (isMeasurement && max != null) 'max': max,
  };

  TaskCheck copy() => TaskCheck.fromJson(toJson());
}

class CircuitTaskSpec {
  CircuitTaskSpec({
    this.start,
    List<TaskCheck>? checks,
    this.lockSettings = false,
  }) : checks = checks ?? [];

  /// The author keeps learners out of VoltSim's Settings panel while they
  /// build this circuit.
  bool lockSettings;

  /// Circuit the learner starts from (null = empty board).
  Map<String, dynamic>? start;
  List<TaskCheck> checks;

  factory CircuitTaskSpec.fromJson(Map<String, dynamic> m) => CircuitTaskSpec(
    start: m['start'] is Map
        ? Map<String, dynamic>.from(m['start'] as Map)
        : null,
    lockSettings: m['lockSettings'] == true,
    checks: [
      for (final c in (m['checks'] as List? ?? const []))
        TaskCheck.fromJson(Map<String, dynamic>.from(c as Map)),
    ],
  );

  Map<String, dynamic> toJson() => {
    if (start != null && circuitComponentCount(start!) > 0) 'start': start,
    if (lockSettings) 'lockSettings': true,
    'checks': [for (final c in checks) c.toJson()],
  };

  CircuitTaskSpec copy() => CircuitTaskSpec.fromJson(toJson());
}

class TaskCheckOutcome {
  const TaskCheckOutcome(this.check, this.passed, this.detail);
  final TaskCheck check;
  final bool passed;

  /// What was found, e.g. "measured 12.3 mA" or "no LED in the circuit".
  final String detail;
}

class CircuitTaskResult {
  const CircuitTaskResult({
    required this.outcomes,
    required this.circuit,
    required this.partCount,
    this.problem,
  });

  final List<TaskCheckOutcome> outcomes;

  /// The learner's circuit, so "Rebuild" reopens it.
  final Map<String, dynamic> circuit;
  final int partCount;

  /// Set when the circuit couldn't be simulated at all.
  final String? problem;

  bool get passed =>
      problem == null && outcomes.isNotEmpty && outcomes.every((o) => o.passed);

  int get passedCount => outcomes.where((o) => o.passed).length;

  /// Stand-in result for the admin preview's "show correct / wrong" buttons.
  factory CircuitTaskResult.fake(CircuitTaskSpec spec, {required bool pass}) =>
      CircuitTaskResult(
        outcomes: [
          for (var i = 0; i < spec.checks.length; i++)
            TaskCheckOutcome(
              spec.checks[i],
              pass || i > 0,
              pass || i > 0 ? 'preview' : 'preview: not met',
            ),
        ],
        circuit: spec.start ?? const {},
        partCount: 0,
      );
}

/// Runs [circuit] in the VoltSim engine and checks it against [spec].
///
/// Part checks are counted directly; current / voltage / burn-out checks
/// run the simulation for a moment so values settle first.
Future<CircuitTaskResult> gradeCircuit(
  CircuitTaskSpec spec,
  Map<String, dynamic> circuit, {
  Duration settle = const Duration(milliseconds: 1500),
}) async {
  final board = CircuitBoard();
  try {
    final problems = loadCircuitMap(board, circuit);
    final parts = [
      for (final c in board.components.values)
        if (!c.def.isGround) c,
    ];
    if (problems.isNotEmpty) {
      return CircuitTaskResult(
        outcomes: const [],
        circuit: circuit,
        partCount: parts.length,
        problem: problems.first,
      );
    }

    List<PlacedComponent> matching(TaskCheck c) => [
      for (final p in parts)
        if (c.byType
            ? p.def.type.toLowerCase() == c.target.trim().toLowerCase()
            : p.label.toLowerCase() == c.target.trim().toLowerCase())
          p,
    ];

    final needsSim = spec.checks.any(
      (c) => c.isMeasurement || c.kind == TaskCheckKind.noBlown,
    );

    SimController? sim;
    String? simProblem;
    if (needsSim && parts.isNotEmpty) {
      sim = SimController();
      try {
        await sim.init();
        sim.rebuild(board);
        // rebuild() is debounced and the engine load is asynchronous, so a
        // start() issued right away would be ignored (nothing loaded yet).
        // Wait for the circuit to be loaded, or for the reason it can't be.
        final loadDeadline = DateTime.now().add(const Duration(seconds: 8));
        while (!sim.circuitLoaded &&
            sim.errors.isEmpty &&
            sim.engineError == null &&
            DateTime.now().isBefore(loadDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        sim.start();
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (sim.snapshot == null &&
            sim.errors.isEmpty &&
            sim.engineError == null &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (sim.errors.isNotEmpty) {
          simProblem = sim.errors.first;
        } else if (sim.engineError != null) {
          simProblem = sim.engineError;
        } else if (sim.snapshot == null) {
          simProblem = "The circuit didn't start simulating.";
        } else {
          await Future<void>.delayed(settle);
        }
      } catch (e) {
        simProblem = 'Simulation failed: $e';
      }
    }

    final outcomes = <TaskCheckOutcome>[];
    for (final c in spec.checks) {
      switch (c.kind) {
        case TaskCheckKind.part:
          final n = matching(c).length;
          final need = c.count < 1 ? 1 : c.count;
          outcomes.add(TaskCheckOutcome(
            c,
            n >= need,
            n == 0
                ? 'not in your circuit'
                : (n == 1 ? 'found 1' : 'found $n'),
          ));
        case TaskCheckKind.current:
        case TaskCheckKind.voltage:
          final found = matching(c);
          if (found.isEmpty) {
            outcomes.add(TaskCheckOutcome(
              c,
              false,
              c.byType ? 'no ${c.target} in your circuit' : '${c.target} is missing',
            ));
            break;
          }
          if (sim == null || simProblem != null) {
            outcomes.add(TaskCheckOutcome(c, false, simProblem ?? 'not simulated'));
            break;
          }
          double? best;
          var ok = false;
          for (final p in found) {
            final raw = c.kind == TaskCheckKind.current
                ? sim.currentThroughComponent(p)
                : sim.voltageAcrossComponent(p);
            if (raw == null || raw.isNaN) continue;
            final v = raw.abs();
            best ??= v;
            final inRange =
                (c.min == null || v >= c.min!) && (c.max == null || v <= c.max!);
            if (inRange) {
              ok = true;
              best = v;
              break;
            }
          }
          outcomes.add(TaskCheckOutcome(
            c,
            ok,
            best == null ? 'no reading' : 'measured ${formatEng(best, c.unit)}',
          ));
        case TaskCheckKind.noBlown:
          final blown = parts.where(isBlown).map((p) => p.label).toList();
          if (sim == null || simProblem != null) {
            outcomes.add(TaskCheckOutcome(
              c,
              parts.isNotEmpty && simProblem == null,
              simProblem ?? 'empty circuit',
            ));
          } else {
            outcomes.add(TaskCheckOutcome(
              c,
              blown.isEmpty,
              blown.isEmpty ? 'all parts OK' : '${blown.join(', ')} burned out',
            ));
          }
      }
    }

    if (sim != null) {
      try {
        sim.stop();
      } catch (_) {}
      sim.dispose();
    }

    return CircuitTaskResult(
      outcomes: outcomes,
      circuit: circuit,
      partCount: parts.length,
      problem: parts.isEmpty ? 'Your circuit is empty.' : null,
    );
  } finally {
    board.dispose();
  }
}
