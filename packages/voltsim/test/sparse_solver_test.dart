import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// The sparse solver must give the same answers as the dense one.
Circuit randomNetwork(int seed, int nodes) {
  final r = math.Random(seed);
  double decades(double low, int span) => low * math.pow(10, r.nextDouble() * span);
  final c = Circuit(nodes)..addVoltageSource(1, 0, 10);
  for (var i = 2; i <= nodes; i++) {
    c.addResistor(i, 1 + r.nextInt(i - 1), decades(1, 6)); // keeps it connected
  }
  for (var i = 0; i < nodes; i++) {
    final a = r.nextInt(nodes + 1), b = r.nextInt(nodes + 1);
    if (a == b) continue;
    switch (r.nextInt(5)) {
      case 0:
        c.addDiode(a, b);
      case 1:
        c.addCapacitor(a, b, decades(1e-9, 4));
      case 2:
        c.addInductor(a, b, decades(1e-5, 3));
      case 3:
        c.addCurrentSource(a, b, 1e-3 * r.nextDouble());
      default:
        c.addResistor(a, b, decades(1, 6));
    }
  }
  return c;
}

void main() {
  test('random networks: sparse equals dense at DC and through a transient', () {
    var compared = 0;
    for (var seed = 0; seed < 60; seed++) {
      final n = 8 + seed;
      final dense = randomNetwork(seed, n)..sparseThreshold = 1 << 30;
      final sparse = randomNetwork(seed, n)..sparseThreshold = 0;
      try {
        dense.solveDC();
      } on StateError {
        // Some random circuits have no solution (inductor loops). Both must agree.
        expect(sparse.solveDC, throwsStateError, reason: 'seed $seed');
        continue;
      }
      sparse.solveDC();
      for (var i = 0; i < 20; i++) {
        final a = dense.step(1e-6), b = sparse.step(1e-6);
        for (var node = 1; node <= n; node++) {
          final want = a.voltage(node);
          // Newton itself stops at 1e-6 relative, so allow a few of those.
          expect(b.voltage(node), closeTo(want, 1e-5 * want.abs() + 1e-6), reason: 'seed $seed node $node');
        }
      }
      compared++;
    }
    expect(compared, greaterThan(30));
  });

  test('an unchanged matrix is not factorised again', () {
    final c = Circuit(60)..addVoltageSource(1, 0, 5);
    for (var i = 1; i < 60; i++) {
      c..addResistor(i, i + 1, 100)..addCapacitor(i + 1, 0, 1e-9);
    }
    c.solveDC();
    for (var i = 0; i < 50; i++) {
      c.step(1e-6);
    }
    expect(c.sparseSolver.orderings, lessThanOrEqualTo(3));
    expect(c.sparseSolver.reuses, greaterThan(40));
  });
}
