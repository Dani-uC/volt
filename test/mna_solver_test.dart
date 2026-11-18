import 'package:flutter_test/flutter_test.dart';

import '../lib/voltSim/voltSim_Engine/component.dart';

import '../lib/voltSim/voltSim_Engine/mna_solver.dart';

class OscillatingNonlinearElement implements Element, NonlinearElement {
  @override
  int get extraUnknowns => 0;

  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final voltage = guess?.voltage(1) ?? 0.0;

    // Alternate the target voltage between 0 V and 10 V.
    final target = voltage < 5.0 ? 10.0 : 0.0;

    A[0][0] = 1.0;
    b[0] = target;
  }
}

class BranchProbeElement implements Element {
  @override
  int extraUnknowns = 1;

  @override
  int? branchIndex;

  @override
  void stamp(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    A[branchIndex!][branchIndex!] = 1.0;
  }
}

class InvalidBranchElement implements Element {
  @override
  int get extraUnknowns => -1;

  @override
  int? branchIndex;

  @override
  void stamp(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {}
}

void main() {
  group('MNA matrix stamping', () {
    test('Resistor with identical terminal nodes contributes zero', () {
      final resistor = Resistor(1, 1, 1000);

      final A = List.generate(1, (_) => List.filled(1, 0.0));
      final b = List.filled(1, 0.0);

      resistor.stamp(A, b, 0, null);

      expect(A[0][0], closeTo(0.0, 1e-12));
      expect(b[0], closeTo(0.0, 1e-12));
    });

    test('CurrentSource with identical terminal nodes contributes zero', () {
      final source = CurrentSource(1, 1, 0.01);

      final A = List.generate(1, (_) => List.filled(1, 0.0));
      final b = List.filled(1, 0.0);

      source.stamp(A, b, 0, null);

      expect(b[0], closeTo(0.0, 1e-12));
    });

    test('Capacitor with identical terminal nodes contributes zero', () {
      final capacitor = Capacitor(1, 1, 1e-6);

      final A = List.generate(1, (_) => List.filled(1, 0.0));
      final b = List.filled(1, 0.0);

      capacitor.stamp(A, b, 0.001, null);

      expect(A[0][0], closeTo(0.0, 1e-12));
      expect(b[0], closeTo(0.0, 1e-12));
    });

    test('VoltageSource handles identical terminal nodes', () {
      final source = VoltageSource(1, 1, 10);
      source.branchIndex = 1;

      final A = List.generate(2, (_) => List.filled(2, 0.0));
      final b = List.filled(2, 0.0);

      source.stamp(A, b, 0, null);

      expect(A[1][0], closeTo(0.0, 1e-12));
      expect(A[0][1], closeTo(0.0, 1e-12));
      expect(b[1], closeTo(10.0, 1e-12));
    });

    test('VCVS accumulates overlapping output and control nodes', () {
      final source = VCVS(1, 1, 2, 0, 5);
      source.branchIndex = 2;

      final A = List.generate(3, (_) => List.filled(3, 0.0));
      final b = List.filled(3, 0.0);

      source.stamp(A, b, 0, null);

      expect(A[2][0], closeTo(0.0, 1e-12));
      expect(A[0][2], closeTo(0.0, 1e-12));
      expect(A[2][1], closeTo(-5.0, 1e-12));
    });

    test('Inductor handles identical terminal nodes', () {
      final inductor = Inductor(1, 1, 2.0);
      inductor.branchIndex = 1;

      final A = List.generate(2, (_) => List.filled(2, 0.0));
      final b = List.filled(2, 0.0);

      inductor.stamp(A, b, 1.0, null);

      expect(A[1][0], closeTo(0.0, 1e-12));
      expect(A[0][1], closeTo(0.0, 1e-12));
      expect(A[1][1], closeTo(-2.0, 1e-12));
    });
  });

  group('Transient time-step validation', () {
    test('Rejects zero time step', () {
      final circuit = Circuit(1);

      expect(() => circuit.step(0), throwsArgumentError);
    });

    test('Rejects negative time step', () {
      final circuit = Circuit(1);

      expect(() => circuit.step(-0.001), throwsArgumentError);
    });

    test('Rejects infinite time step', () {
      final circuit = Circuit(1);

      expect(() => circuit.step(double.infinity), throwsArgumentError);
    });

    test('Rejects NaN time step', () {
      final circuit = Circuit(1);

      expect(() => circuit.step(double.nan), throwsArgumentError);
    });
  });

  group('Linear transient simulation', () {
    test('RC circuit discharges correctly using backward Euler', () {
      final circuit = Circuit(1);

      circuit.addResistor(1, 0, 1000);

      final capacitor = circuit.addCapacitor(1, 0, 1e-6, initialVoltage: 5.0);

      final solution = circuit.step(0.001);

      // Expected voltage: 5 / (1 + (1000 * 1e-6 / 0.001))
      expect(solution.voltage(1), closeTo(2.5, 1e-9));

      // Expected current: C / dt * (Vnew - Vprevious)
      expect(capacitor.current, closeTo(-0.0025, 1e-9));
    });
  });

  group('Nonlinear transient simulation', () {
    test('Diode circuit converges under forward bias', () {
      final circuit = Circuit(2);

      // 5 V supply.
      circuit.addVoltageSource(2, 0, 5.0);

      // 1 kΩ series resistor.
      circuit.addResistor(2, 1, 1000);

      // Diode: anode at node 1, cathode at ground.
      circuit.addDiode(1, 0);

      final solution = circuit.step(0.001);

      final diodeVoltage = solution.voltage(1);

      expect(diodeVoltage, greaterThan(0.5));
      expect(diodeVoltage, lessThan(0.9));
    });
  });
  group('Nonlinear convergence failure', () {
    test('Throws StateError when Newton iteration cannot converge', () {
      final circuit = Circuit(1);

      circuit.add(OscillatingNonlinearElement());

      expect(() => circuit.step(0.001), throwsStateError);
    });

    test('DC solver throws StateError when it cannot converge', () {
  final circuit = Circuit(1);

  circuit.add(OscillatingNonlinearElement());

  expect(
    () => circuit.solveDC(),
    throwsStateError,
  );
});
  });

  group('DC solver configuration validation', () {
  test('Rejects zero maxIterations', () {
    final circuit = Circuit(1);

    expect(
      () => circuit.solveDC(maxIterations: 0),
      throwsArgumentError,
    );
  });

  test('Rejects negative tolerance', () {
    final circuit = Circuit(1);

    expect(
      () => circuit.solveDC(tolerance: -1e-9),
      throwsArgumentError,
    );
  });

  test('Rejects infinite tolerance', () {
    final circuit = Circuit(1);

    expect(
      () => circuit.solveDC(tolerance: double.infinity),
      throwsArgumentError,
    );
  });

  test('Rejects zero maxVoltageStep', () {
    final circuit = Circuit(1);

    expect(
      () => circuit.solveDC(maxVoltageStep: 0),
      throwsArgumentError,
    );
  });
});

test('solver handles very small valid coefficients', () {
  final circuit = Circuit(1);

  circuit.addResistor(1, 0, 1e15);
  circuit.addCurrentSource(0, 1, 1e-15);

  final solution = circuit.solve();

  expect(solution.voltage(1), closeTo(1.0, 1e-9));
});
test('solver detects a singular matrix', () {
  final circuit = Circuit(1);

  expect(
    () => circuit.solve(),
    throwsA(isA<StateError>()),
  );
});
test('solver rejects NaN values in the matrix', () {
  final circuit = Circuit(1);

  circuit.addCurrentSource(0, 1, double.nan);

  expect(
    () => circuit.solve(),
    throwsA(isA<StateError>()),
  );
});

test('solver rejects infinite values in the matrix', () {
  final circuit = Circuit(1);

  circuit.addCurrentSource(0, 1, double.infinity);

  expect(
    () => circuit.solve(),
    throwsA(isA<StateError>()),
  );
});
test('solver handles a nearly singular but valid matrix', () {
  final circuit = Circuit(2);

  circuit.addResistor(1, 0, 1e10);
  circuit.addResistor(2, 0, 1e10);
  circuit.addResistor(1, 2, 1.0);

  circuit.addCurrentSource(0, 1, 1e-10);

  final solution = circuit.solve();

  expect(solution.voltage(1), closeTo(0.5, 1e-6));
  expect(solution.voltage(2), closeTo(0.5, 1e-6));
});

test('solver handles matrix rows with vastly different magnitudes', () {
  final circuit = Circuit(2);

  // Node 1: conductance = 1 S.
  circuit.addResistor(1, 0, 1.0);

  // Node 2: conductance = 1e-12 S.
  circuit.addResistor(2, 0, 1e12);

  // Both nodes should settle at 1 V.
  circuit.addCurrentSource(0, 1, 1.0);
  circuit.addCurrentSource(0, 2, 1e-12);

  final solution = circuit.solve();

  expect(solution.voltage(1), closeTo(1.0, 1e-9));
  expect(solution.voltage(2), closeTo(1.0, 1e-9));
});
group('Circuit node validation', () {
  test('Rejects a negative node count', () {
    expect(
      () => Circuit(-1),
      throwsArgumentError,
    );
  });

  test('Accepts zero nodes', () {
    expect(
      () => Circuit(0),
      returnsNormally,
    );
  });
});

group('Circuit connection validation', () {
  test('Rejects a negative node connection', () {
    final circuit = Circuit(3);

    expect(
      () => circuit.addResistor(-1, 2, 100),
      throwsArgumentError,
    );
  });

  test('Rejects a node greater than nodeCount', () {
    final circuit = Circuit(3);

    expect(
      () => circuit.addResistor(1, 4, 100),
      throwsArgumentError,
    );
  });

  test('Accepts ground node zero', () {
    final circuit = Circuit(3);

    expect(
      () => circuit.addResistor(0, 3, 100),
      returnsNormally,
    );
  });

  test('Validates directly added components', () {
    final circuit = Circuit(3);

    expect(
      () => circuit.add(VoltageSource(1, 5, 12)),
      throwsArgumentError,
    );
  });
});

group('Component value validation', () {
  test('Rejects invalid resistance', () {
    final circuit = Circuit(1);

    for (final value in [
      0.0,
      -10.0,
      double.nan,
      double.infinity,
    ]) {
      expect(
        () => circuit.addResistor(0, 1, value),
        throwsArgumentError,
      );
    }
  });

  test('Rejects invalid capacitance', () {
    final circuit = Circuit(1);

    for (final value in [
      0.0,
      -1e-6,
      double.nan,
      double.infinity,
    ]) {
      expect(
        () => circuit.addCapacitor(0, 1, value),
        throwsArgumentError,
      );
    }
  });

  test('Rejects invalid inductance', () {
    final circuit = Circuit(1);

    for (final value in [
      0.0,
      -1e-3,
      double.nan,
      double.infinity,
    ]) {
      expect(
        () => circuit.addInductor(0, 1, value),
        throwsArgumentError,
      );
    }
  });

  test('Detects invalid resistance changed after insertion', () {
    final circuit = Circuit(1);
    final resistor = circuit.addResistor(0, 1, 100);

    resistor.resistance = 0;

    expect(
      () => circuit.solve(),
      throwsArgumentError,
    );
  });

  test('Accepts valid component values', () {
    final circuit = Circuit(1);

    expect(
      () {
        circuit.addResistor(0, 1, 100);
        circuit.addCapacitor(0, 1, 0.000001);
        circuit.addInductor(0, 1, 0.001);
      },
      returnsNormally,
    );
  });
});
group('Controlled source validation', () {
  test('Accepts valid CCCS control reference', () {
    final circuit = Circuit(2);
    final control = circuit.addVoltageSource(0, 1, 5);

    expect(
      () => circuit.addCCCS(0, 2, 2, control),
      returnsNormally,
    );
  });

  test('Accepts valid CCVS control reference', () {
    final circuit = Circuit(2);
    final control = circuit.addVoltageSource(0, 1, 5);

    expect(
      () => circuit.addCCVS(0, 2, 100, control),
      returnsNormally,
    );
  });

  test('Rejects CCCS without branch-current control', () {
    final circuit = Circuit(2);
    final control = Resistor(0, 1, 100);

    expect(
      () => circuit.addCCCS(0, 2, 2, control),
      throwsArgumentError,
    );
  });

  test('Rejects CCVS without branch-current control', () {
    final circuit = Circuit(2);
    final control = Resistor(0, 1, 100);

    expect(
      () => circuit.addCCVS(0, 2, 100, control),
      throwsArgumentError,
    );
  });

  test('Rejects control element from another circuit', () {
    final otherCircuit = Circuit(1);
    final control = otherCircuit.addVoltageSource(0, 1, 5);

    final circuit = Circuit(2);
    circuit.addCCCS(0, 2, 2, control);

    expect(
      () => circuit.solve(),
      throwsArgumentError,
    );
  });
});

test('Rejects negative extra unknowns', () {
  final circuit = Circuit(1);
  circuit.add(InvalidBranchElement());

  expect(
    () => circuit.solve(),
    throwsArgumentError,
  );
});

group('Branch index assignment', () {
  test('Assigns unique indices to multiple branch elements', () {
  final circuit = Circuit(0);

  final first = BranchProbeElement();
  final second = BranchProbeElement();
  final third = BranchProbeElement();

  circuit.add(first);
  circuit.add(second);
  circuit.add(third);

  circuit.solve();

  expect(first.branchIndex, 0);
  expect(second.branchIndex, 1);
  expect(third.branchIndex, 2);
});

  test('Elements without branch unknowns have null branch index', () {
    final circuit = Circuit(1);

    final resistor = circuit.addResistor(0, 1, 100);
    final currentSource = circuit.addCurrentSource(0, 1, 0.01);

    circuit.solve();

    expect(resistor.branchIndex, isNull);
    expect(currentSource.branchIndex, isNull);
  });
});


group('Solution voltage lookup', () {
  test('Ground node returns zero volts', () {
    final solution = Solution([5.0, 12.0], {});

    expect(solution.voltage(0), 0.0);
  });

  test('Valid node returns its voltage', () {
    final solution = Solution([5.0, 12.0], {});

    expect(solution.voltage(1), 5.0);
    expect(solution.voltage(2), 12.0);
  });

  test('Rejects negative node', () {
    final solution = Solution([5.0], {});

    expect(() => solution.voltage(-1), throwsArgumentError);
  });

  test('Rejects node beyond available voltages', () {
    final solution = Solution([5.0], {});

    expect(() => solution.voltage(2), throwsArgumentError);
  });
});
group('Branch current lookup', () {
  test('Returns current for an element with a branch current', () {
    final resistor = Resistor(0, 1, 100);
    final solution = Solution(
      [5.0],
      {resistor: 0.05},
    );

    expect(solution.branchCurrent(resistor), 0.05);
  });

  test('Rejects an element without a branch current', () {
    final resistor = Resistor(0, 1, 100);
    final solution = Solution([5.0], {});

    expect(
      () => solution.branchCurrent(resistor),
      throwsArgumentError,
    );
  });

  test('Rejects an element not included in the solution', () {
    final first = VoltageSource(1, 0, 5);
    final second = VoltageSource(1, 0, 5);

    final solution = Solution([5.0], {first: -0.05});

    expect(
      () => solution.branchCurrent(second),
      throwsArgumentError,
    );
  });
});

}
