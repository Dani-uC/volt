// Engine speed and memory:  dart run tool/benchmark.dart
import 'dart:io';
import 'dart:math' as math;

import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// RC ladder with a diode every tenth stage: very sparse, little fill-in.
Circuit ladder(int components) {
  final stages = (components - 1) ~/ 3;
  final c = Circuit(stages + 1)..addACVoltageSource(1, 0, 12, 50);
  for (var i = 1; i <= stages; i++) {
    i % 10 == 1 ? c.addDiode(i, i + 1) : c.addResistor(i, i + 1, 100);
    c.addCapacitor(i + 1, 0, 1e-7);
    c.addResistor(i + 1, 0, 10000);
  }
  return c;
}

/// Square resistor mesh with a capacitor at each node: much more fill-in.
Circuit grid(int components) {
  final side = math.sqrt(components / 3).round();
  int node(int x, int y) => 1 + y * side + x;
  final c = Circuit(side * side)..addACVoltageSource(1, 0, 12, 50);
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      if (x + 1 < side) c.addResistor(node(x, y), node(x + 1, y), 100);
      if (y + 1 < side) c.addResistor(node(x, y), node(x, y + 1), 100);
      (x + y) % 9 == 4 ? c.addDiode(node(x, y), 0) : c.addCapacitor(node(x, y), 0, 1e-7);
    }
  }
  return c;
}

double msPerStep(Circuit c, int threshold) {
  c.sparseThreshold = threshold;
  c.solveDC();
  final w = Stopwatch()..start();
  var steps = 0;
  while (steps < 200 && w.elapsedMilliseconds < 4000) {
    c.step(2e-4);
    steps++;
  }
  return w.elapsedMicroseconds / steps / 1000;
}

void main() {
  for (final (name, build) in [('ladder', ladder), ('grid', grid)]) {
    print('\n| $name: components | unknowns | dense ms/step | sparse ms/step | factor nonzeros | memory MB |\n|---|---|---|---|---|---|');
    for (final n in [50, 100, 250, 500, 1000, 2000]) {
      final a = build(n), b = build(n);
      final dense = msPerStep(a, 1 << 30), sparse = msPerStep(b, 0);
      final unknowns = b.nodeCount + b.elements.fold(0, (s, e) => s + e.extraUnknowns);
      print('| ${b.elements.length} | $unknowns | ${dense.toStringAsFixed(2)} | ${sparse.toStringAsFixed(2)} | '
          '${b.sparseSolver.factorSize} | ${(ProcessInfo.currentRss / 1048576).toStringAsFixed(0)} |');
    }
  }
}
