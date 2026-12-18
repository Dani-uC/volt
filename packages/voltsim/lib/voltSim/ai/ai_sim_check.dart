import 'dart:async';

import '../circuit_model.dart';
import '../circuit_serializer.dart';
import '../component_limits.dart' show canBlow, isBlown, overstress;
import '../voltSim_Engine/sim_controller.dart';

/// What happened when an AI circuit was test-run before being shown.
class AiSimCheck {
  const AiSimCheck({required this.problems, this.ran = true});

  /// Problems the AI should fix (empty when the circuit ran cleanly).
  final List<String> problems;

  /// False when the check could not run at all (then nothing is reported).
  final bool ran;

  bool get ok => problems.isEmpty;
}

/// Runs [doc] on a scratch board in a private simulator for a moment and
/// reports solver failures, parts that burn out and LEDs that stay dark.
/// The live board and engine are never touched.
Future<AiSimCheck> simCheckCircuit(
  CircuitDocument doc, {
  Duration settle = const Duration(milliseconds: 1200),
}) async {
  final board = CircuitBoard();
  SimController? sim;
  try {
    board.loadCircuit(
      newComponents: [for (final c in doc.components) _copy(c)],
      newWires: doc.wires,
      nextId: doc.nextId,
    );
    final parts = [
      for (final c in board.components.values)
        if (!c.def.isGround) c,
    ];
    if (parts.isEmpty) return const AiSimCheck(problems: [], ran: false);

    sim = SimController();
    await sim.init();
    sim.rebuild(board);
    sim.start();
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (sim.snapshot == null &&
        sim.errors.isEmpty &&
        sim.engineError == null &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (sim.errors.isNotEmpty) {
      return AiSimCheck(problems: [
        for (final e in sim.errors.take(4)) 'The simulator rejected it: $e',
      ]);
    }
    if (sim.engineError != null) {
      return AiSimCheck(
        problems: ['The simulator failed to solve it: ${sim.engineError}'],
      );
    }
    if (sim.snapshot == null) {
      return const AiSimCheck(problems: [], ran: false);
    }
    await Future<void>.delayed(settle);

    final problems = <String>[];
    for (final p in parts) {
      final i = sim.currentThroughComponent(p);
      final v = sim.voltageAcrossComponent(p);
      if (canBlow(p.def.engineType)) {
        final why = overstress(p, current: i?.abs(), voltage: v);
        if (isBlown(p) || why != null) {
          problems.add(
            '${p.label} (${p.def.type}) burns out: ${why ?? 'over its rating'}.',
          );
          continue;
        }
      }
      if (p.def.engineType == 'led' && (i == null || i.abs() < 0.5e-3)) {
        final ma = ((i ?? 0).abs() * 1000).toStringAsFixed(2);
        problems.add(
          '${p.label} (LED) stays dark: only $ma mA flows through it '
          '(aim for 5–20 mA). Check its polarity (anode = pin 0 towards +) '
          'and that it is in a closed loop.',
        );
      }
    }
    return AiSimCheck(problems: problems);
  } catch (_) {
    // A test-run failure must never block the answer itself.
    return const AiSimCheck(problems: [], ran: false);
  } finally {
    if (sim != null) {
      try {
        sim.stop();
      } catch (_) {}
      sim.dispose();
    }
    board.dispose();
  }
}

PlacedComponent _copy(PlacedComponent c) => PlacedComponent(
  id: c.id,
  def: c.def,
  gridPosition: c.gridPosition,
  rotationQuarterTurns: c.rotationQuarterTurns,
  flipped: c.flipped,
  label: c.label,
  params: Map.of(c.params),
);
