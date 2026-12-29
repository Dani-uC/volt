import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/voltSim_Engine/component.dart';

import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

import 'dart:math' as math;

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
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    A[branchIndex!][branchIndex!] = 1.0;
  }
}

class MultiBranchProbeElement implements Element {
  @override
  int get extraUnknowns => 2;

  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    A[branchIndex!][branchIndex!] = 1.0;
    A[branchIndex! + 1][branchIndex! + 1] = 1.0;

    b[branchIndex!] = 2.0;
    b[branchIndex! + 1] = 3.0;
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

      expect(() => circuit.solveDC(), throwsStateError);
    });
  });

  group('DC solver configuration validation', () {
    test('Rejects zero maxIterations', () {
      final circuit = Circuit(1);

      expect(() => circuit.solveDC(maxIterations: 0), throwsArgumentError);
    });

    test('Rejects negative tolerance', () {
      final circuit = Circuit(1);

      expect(() => circuit.solveDC(tolerance: -1e-9), throwsArgumentError);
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

      expect(() => circuit.solveDC(maxVoltageStep: 0), throwsArgumentError);
    });
  });

  test('solver handles very small valid coefficients', () {
    final circuit = Circuit(1);

    circuit.addResistor(1, 0, 1e15);
    circuit.addCurrentSource(0, 1, 1e-15);

    final solution = circuit.solve();

    expect(solution.voltage(1), closeTo(1.0, 1e-9));
  });
  test('solver detects a singular matrix (voltage-source loop)', () {
    final circuit = Circuit(1);

    circuit.addVoltageSource(1, 0, 5.0);
    circuit.addVoltageSource(1, 0, 3.0);

    expect(() => circuit.solve(), throwsA(isA<StateError>()));
  });

  test('floating node is cured by GMIN like SPICE instead of failing', () {
    final circuit = Circuit(2);

    circuit.addVoltageSource(1, 0, 5.0);

    final solution = circuit.solve(); // node 2 has nothing connected

    expect(solution.voltage(1), closeTo(5.0, 1e-9));
    expect(solution.voltage(2), closeTo(0.0, 1e-9));
  });
  test('solver rejects NaN values in the matrix', () {
    final circuit = Circuit(1);

    circuit.addCurrentSource(0, 1, double.nan);

    expect(() => circuit.solve(), throwsA(isA<StateError>()));
  });

  test('solver rejects infinite values in the matrix', () {
    final circuit = Circuit(1);

    circuit.addCurrentSource(0, 1, double.infinity);

    expect(() => circuit.solve(), throwsA(isA<StateError>()));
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
      expect(() => Circuit(-1), throwsArgumentError);
    });

    test('Accepts zero nodes', () {
      expect(() => Circuit(0), returnsNormally);
    });
  });

  group('Circuit connection validation', () {
    test('Rejects a negative node connection', () {
      final circuit = Circuit(3);

      expect(() => circuit.addResistor(-1, 2, 100), throwsArgumentError);
    });

    test('Rejects a node greater than nodeCount', () {
      final circuit = Circuit(3);

      expect(() => circuit.addResistor(1, 4, 100), throwsArgumentError);
    });

    test('Accepts ground node zero', () {
      final circuit = Circuit(3);

      expect(() => circuit.addResistor(0, 3, 100), returnsNormally);
    });

    test('Validates directly added components', () {
      final circuit = Circuit(3);

      expect(() => circuit.add(VoltageSource(1, 5, 12)), throwsArgumentError);
    });
  });

  group('Component value validation', () {
    test('Rejects invalid resistance', () {
      final circuit = Circuit(1);

      for (final value in [0.0, -10.0, double.nan, double.infinity]) {
        expect(() => circuit.addResistor(0, 1, value), throwsArgumentError);
      }
    });

    test('Rejects invalid capacitance', () {
      final circuit = Circuit(1);

      for (final value in [0.0, -1e-6, double.nan, double.infinity]) {
        expect(() => circuit.addCapacitor(0, 1, value), throwsArgumentError);
      }
    });

    test('Rejects invalid inductance', () {
      final circuit = Circuit(1);

      for (final value in [0.0, -1e-3, double.nan, double.infinity]) {
        expect(() => circuit.addInductor(0, 1, value), throwsArgumentError);
      }
    });

    test('Detects invalid resistance changed after insertion', () {
      final circuit = Circuit(1);
      final resistor = circuit.addResistor(0, 1, 100);

      resistor.resistance = 0;

      expect(() => circuit.solve(), throwsArgumentError);
    });

    test('Accepts valid component values', () {
      final circuit = Circuit(1);

      expect(() {
        circuit.addResistor(0, 1, 100);
        circuit.addCapacitor(0, 1, 0.000001);
        circuit.addInductor(0, 1, 0.001);
      }, returnsNormally);
    });
  });
  group('Controlled source validation', () {
    test('Accepts valid CCCS control reference', () {
      final circuit = Circuit(2);
      final control = circuit.addVoltageSource(0, 1, 5);

      expect(() => circuit.addCCCS(0, 2, 2, control), returnsNormally);
    });

    test('Accepts valid CCVS control reference', () {
      final circuit = Circuit(2);
      final control = circuit.addVoltageSource(0, 1, 5);

      expect(() => circuit.addCCVS(0, 2, 100, control), returnsNormally);
    });

    test('Rejects CCCS without branch-current control', () {
      final circuit = Circuit(2);
      final control = Resistor(0, 1, 100);

      expect(() => circuit.addCCCS(0, 2, 2, control), throwsArgumentError);
    });

    test('Rejects CCVS without branch-current control', () {
      final circuit = Circuit(2);
      final control = Resistor(0, 1, 100);

      expect(() => circuit.addCCVS(0, 2, 100, control), throwsArgumentError);
    });

    test('Rejects control element from another circuit', () {
      final otherCircuit = Circuit(1);
      final control = otherCircuit.addVoltageSource(0, 1, 5);

      final circuit = Circuit(2);
      circuit.addCCCS(0, 2, 2, control);

      expect(() => circuit.solve(), throwsArgumentError);
    });
  });

  test('Rejects negative extra unknowns', () {
    final circuit = Circuit(1);
    circuit.add(InvalidBranchElement());

    expect(() => circuit.solve(), throwsArgumentError);
  });

  group('Branch index assignment', () {
    group('Multiple branch unknowns', () {
      test('Stores and retrieves all branch currents for an element', () {
        final circuit = Circuit(0);
        final element = MultiBranchProbeElement();

        circuit.add(element);

        final solution = circuit.solve();

        expect(element.branchIndex, 0);
        expect(solution.branchCurrent(element), 2.0);
        expect(solution.branchCurrentsFor(element), [2.0, 3.0]);
      });
    });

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
      final solution = Solution([5.0], {resistor: 0.05});

      expect(solution.branchCurrent(resistor), 0.05);
    });

    test('Rejects an element without a branch current', () {
      final resistor = Resistor(0, 1, 100);
      final solution = Solution([5.0], {});

      expect(() => solution.branchCurrent(resistor), throwsArgumentError);
    });

    test('Rejects an element not included in the solution', () {
      final first = VoltageSource(1, 0, 5);
      final second = VoltageSource(1, 0, 5);

      final solution = Solution([5.0], {first: -0.05});

      expect(() => solution.branchCurrent(second), throwsArgumentError);
    });
  });

  test('Resistor current follows voltage difference and resistance', () {
    final circuit = Circuit(1);

    circuit.addVoltageSource(1, 0, 10);
    circuit.addResistor(1, 0, 1000);

    final solution = circuit.solve();

    final expectedCurrent = (solution.voltage(1) - solution.voltage(0)) / 1000;

    expect(solution.voltage(1), closeTo(10.0, 1e-9));
    expect(expectedCurrent, closeTo(0.01, 1e-9));
  });

  test('reversed resistor terminals produce negative signed current', () {
    final circuit = Circuit(1);

    circuit.addVoltageSource(1, 0, 10);
    circuit.addResistor(0, 1, 1000);

    final solution = circuit.solve();
    final signedCurrent = (solution.voltage(0) - solution.voltage(1)) / 1000.0;

    expect(solution.voltage(1), closeTo(10.0, 1e-9));
    // Current is physically from the 10 V node to ground, opposite the
    // resistor's [nodeA, nodeB] ordering, so the signed result is negative.
    expect(signedCurrent, closeTo(-0.01, 1e-9));
  });

  test('Capacitor current follows voltage change', () {
    final circuit = Circuit(1);
    final capacitor = Capacitor(1, 0, 0.001);

    circuit.add(capacitor);
    circuit.addVoltageSource(1, 0, 10);

    final solution = circuit.step(0.001);

    expect(solution.voltage(1), closeTo(10.0, 1e-9));
    expect(capacitor.current, closeTo(10.0, 1e-9));
  });
  test('Inductor current matches applied voltage and time step', () {
    final circuit = Circuit(1);
    final inductor = Inductor(1, 0, 1.0);

    circuit.addVoltageSource(1, 0, 10);
    circuit.add(inductor);

    final solution = circuit.step(0.001);

    expect(solution.voltage(1), closeTo(10.0, 1e-9));
    expect(solution.branchCurrent(inductor), closeTo(0.01, 1e-9));
  });

  test('Inductor updates its stored current after a transient step', () {
    final circuit = Circuit(1);
    final inductor = Inductor(1, 0, 1.0);

    circuit.addVoltageSource(1, 0, 10);
    circuit.add(inductor);

    final solution = circuit.step(0.001);

    expect(inductor.initialCurrent, closeTo(0.01, 1e-9));
    expect(
      inductor.initialCurrent,
      closeTo(solution.branchCurrent(inductor), 1e-9),
    );
  });

  test('Capacitor updates its stored voltage after a transient step', () {
    final circuit = Circuit(1);
    final capacitor = Capacitor(1, 0, 0.001);

    circuit.add(capacitor);
    circuit.addVoltageSource(1, 0, 10);

    circuit.step(0.001);

    expect(capacitor.initialVoltage, closeTo(10.0, 1e-9));
  });
  test('Resistor currents satisfy KCL at a shared node', () {
    final circuit = Circuit(1);

    circuit.addVoltageSource(1, 0, 10);
    circuit.addResistor(1, 0, 1000);
    circuit.addResistor(1, 0, 2000);

    final solution = circuit.solve();

    final current1 = solution.voltage(1) / 1000;
    final current2 = solution.voltage(1) / 2000;

    expect(current1, closeTo(0.01, 1e-9));
    expect(current2, closeTo(0.005, 1e-9));
    expect(current1 + current2, closeTo(0.015, 1e-9));
  });

  test('Current source and resistor satisfy KCL', () {
    final circuit = Circuit(1);

    circuit.addCurrentSource(0, 1, 0.01);
    circuit.addResistor(1, 0, 1000);

    final solution = circuit.solve();

    final resistorCurrent = solution.voltage(1) / 1000;

    expect(solution.voltage(1), closeTo(10.0, 1e-9));
    expect(resistorCurrent, closeTo(0.01, 1e-9));
  });

  test('Diode operating point follows the Shockley equation', () {
    final circuit = Circuit(1);
    final diode = Diode(1, 0);

    circuit.addVoltageSource(1, 0, 0.7);
    circuit.add(diode);

    final solution = circuit.solveDC();

    final voltage = solution.voltage(1);
    final expectedCurrent =
        diode.Is * (math.exp(voltage / (diode.n * diode.Vt)) - 1);

    expect(voltage, closeTo(0.7, 1e-9));
    expect(expectedCurrent, greaterThan(0));
  });

  test('Diode calculateCurrent matches Shockley equation', () {
    final circuit = Circuit(1);
    final diode = Diode(1, 0);

    circuit.addVoltageSource(1, 0, 0.7);
    circuit.add(diode);

    final solution = circuit.solveDC();

    final expectedCurrent =
        diode.Is * (math.exp(solution.voltage(1) / (diode.n * diode.Vt)) - 1.0);

    expect(diode.calculateCurrent(solution), closeTo(expectedCurrent, 1e-12));
  });

  test('Diode calculateCurrent handles reverse bias', () {
    final circuit = Circuit(1);
    final diode = Diode(1, 0);

    circuit.addVoltageSource(1, 0, -5);
    circuit.add(diode);

    final solution = circuit.solveDC();
    final current = diode.calculateCurrent(solution);

    expect(current, lessThan(0));
    expect(current, closeTo(-diode.Is, 1e-12));
  });

  test('LED calculateCurrent matches its reference current', () {
    final circuit = Circuit(1);
    final led = LED(1, 0, referenceCurrent: 0.02);

    circuit.addVoltageSource(1, 0, 1.8);
    circuit.add(led);

    final solution = circuit.solveDC();
    final current = led.calculateCurrent(solution);

    expect(current, closeTo(0.02, 1e-9));
  });

  test('LED colours produce their configured reference current', () {
    final cases = [
      (LedColor.red, 1.8),
      (LedColor.orange, 2.0),
      (LedColor.yellow, 2.1),
      (LedColor.green, 2.2),
      (LedColor.blue, 3.2),
      (LedColor.white, 3.2),
    ];

    for (final (color, forwardVoltage) in cases) {
      final circuit = Circuit(1);
      final led = LED(1, 0, color: color);

      circuit.addVoltageSource(1, 0, forwardVoltage);
      circuit.add(led);

      final solution = circuit.solveDC();

      expect(
        led.calculateCurrent(solution),
        closeTo(0.02, 1e-9),
        reason: '$color should produce 20 mA at $forwardVoltage V',
      );
    }
  });

  test('Zener diode calculates forward current correctly', () {
    final circuit = Circuit(1);
    final zener = ZenerDiode(1, 0, breakdownVoltage: 5.1);

    circuit.addVoltageSource(1, 0, 0.7);
    circuit.add(zener);

    final solution = circuit.solveDC();

    final expectedCurrent =
        zener.Is * (math.exp(solution.voltage(1) / (zener.n * zener.Vt)) - 1.0);

    expect(zener.calculateCurrent(solution), closeTo(expectedCurrent, 1e-12));
  });

  test('Zener diode calculates reverse breakdown current correctly', () {
    final circuit = Circuit(1);
    final zener = ZenerDiode(1, 0, breakdownVoltage: 5.1);

    circuit.addVoltageSource(1, 0, -5.8);
    circuit.add(zener);

    final solution = circuit.solveDC();

    final expectedCurrent =
        -zener.breakdownIs *
        math.exp(
          -(solution.voltage(1) + zener.breakdownVoltage) /
              (zener.breakdownN * zener.Vt),
        );

    expect(
      zener.calculateCurrent(solution),
      closeTo(expectedCurrent, expectedCurrent.abs() * 1e-12),
    );
    expect(zener.calculateCurrent(solution), lessThan(0));
  });

  test('NPN BJT currents satisfy KCL', () {
    final circuit = Circuit(3);

    final transistor = BJT(
      1, // Collector
      2, // Base
      3, // Emitter
    );

    circuit.addVoltageSource(1, 0, 5.0);
    circuit.addVoltageSource(2, 0, 0.7);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(transistor);

    final solution = circuit.solveDC();
    final currents = transistor.calculateCurrents(solution);

    final ic = currents['collector']!;
    final ib = currents['base']!;
    final ie = currents['emitter']!;

    expect(ic, greaterThan(0));
    expect(ib, greaterThan(0));
    expect(ie, lessThan(0));

    expect(ic + ib + ie, closeTo(0.0, 1e-12));
  });

  test('PNP BJT currents satisfy KCL', () {
    final circuit = Circuit(3);

    final transistor = BJT(
      1, // Collector
      2, // Base
      3, // Emitter
      isPnp: true,
    );

    circuit.addVoltageSource(1, 0, -5.0);
    circuit.addVoltageSource(2, 0, -0.7);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(transistor);

    final solution = circuit.solveDC();
    final currents = transistor.calculateCurrents(solution);

    final ic = currents['collector']!;
    final ib = currents['base']!;
    final ie = currents['emitter']!;

    expect(ic, lessThan(0));
    expect(ib, lessThan(0));
    expect(ie, greaterThan(0));

    expect(ic + ib + ie, closeTo(0.0, 1e-12));
  });

  test('NPN BJT forward current gain matches BF', () {
    final circuit = Circuit(3);

    final transistor = BJT(1, 2, 3, BF: 100.0);

    circuit.addVoltageSource(1, 0, 5.0);
    circuit.addVoltageSource(2, 0, 0.7);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(transistor);

    final solution = circuit.solveDC();
    final currents = transistor.calculateCurrents(solution);

    final ic = currents['collector']!;
    final ib = currents['base']!;

    expect(ic / ib, closeTo(100.0, 1e-6));
  });

  test('NMOS currents satisfy KCL', () {
    final circuit = Circuit(3);

    final mosfet = MOSFET(
      1, // Drain
      2, // Gate
      3, // Source
      k: 0.001,
      vth: 1.0,
    );

    circuit.addVoltageSource(1, 0, 5.0);
    circuit.addVoltageSource(2, 0, 3.0);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(mosfet);

    final solution = circuit.solveDC();
    final currents = mosfet.calculateCurrents(solution);

    final id = currents['drain']!;
    final ig = currents['gate']!;
    final isource = currents['source']!;

    expect(id, greaterThan(0));
    expect(ig, equals(0.0));
    expect(isource, lessThan(0));

    expect(id + ig + isource, closeTo(0.0, 1e-12));
  });

  test('PMOS currents satisfy KCL', () {
    final circuit = Circuit(3);

    final mosfet = MOSFET(
      1, // Drain
      2, // Gate
      3, // Source
      k: 0.001,
      vth: 1.0,
      isPmos: true,
    );

    circuit.addVoltageSource(1, 0, -5.0);
    circuit.addVoltageSource(2, 0, -3.0);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(mosfet);

    final solution = circuit.solveDC();
    final currents = mosfet.calculateCurrents(solution);

    final id = currents['drain']!;
    final ig = currents['gate']!;
    final isource = currents['source']!;

    expect(id, lessThan(0));
    expect(ig, equals(0.0));
    expect(isource, greaterThan(0));

    expect(id + ig + isource, closeTo(0.0, 1e-12));
  });

  test('MOSFET produces zero current below threshold', () {
    final circuit = Circuit(3);

    final mosfet = MOSFET(1, 2, 3, k: 0.001, vth: 1.0);

    circuit.addVoltageSource(1, 0, 5.0);
    circuit.addVoltageSource(2, 0, 0.5);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(mosfet);

    final solution = circuit.solveDC();
    final currents = mosfet.calculateCurrents(solution);

    expect(currents['drain'], equals(0.0));
    expect(currents['gate'], equals(0.0));
    expect(currents['source'], equals(0.0));
  });

  test('MOSFET calculates triode-region current correctly', () {
    final circuit = Circuit(3);

    final mosfet = MOSFET(1, 2, 3, k: 0.001, vth: 1.0);

    circuit.addVoltageSource(1, 0, 1.0);
    circuit.addVoltageSource(2, 0, 3.0);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(mosfet);

    final solution = circuit.solveDC();
    final currents = mosfet.calculateCurrents(solution);

    final expectedCurrent = 0.001 * ((3.0 - 1.0) * 1.0 - 0.5 * 1.0 * 1.0);

    expect(currents['drain'], closeTo(expectedCurrent, 1e-12));
  });

  test('MOSFET calculates saturation-region current correctly', () {
    final circuit = Circuit(3);

    final mosfet = MOSFET(1, 2, 3, k: 0.001, vth: 1.0, lambda: 0.02);

    circuit.addVoltageSource(1, 0, 5.0);
    circuit.addVoltageSource(2, 0, 3.0);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(mosfet);

    final solution = circuit.solveDC();
    final currents = mosfet.calculateCurrents(solution);

    final expectedCurrent =
        0.5 * 0.001 * (3.0 - 1.0) * (3.0 - 1.0) * (1.0 + 0.02 * 5.0);

    expect(currents['drain'], closeTo(expectedCurrent, 1e-12));
  });

  test('PMOS produces zero current below threshold', () {
    final circuit = Circuit(3);

    final mosfet = MOSFET(1, 2, 3, k: 0.001, vth: 1.0, isPmos: true);

    circuit.addVoltageSource(1, 0, -5.0);
    circuit.addVoltageSource(2, 0, -0.5);
    circuit.addVoltageSource(3, 0, 0.0);
    circuit.add(mosfet);

    final solution = circuit.solveDC();
    final currents = mosfet.calculateCurrents(solution);

    expect(currents['drain'], equals(0.0));
    expect(currents['gate'], equals(0.0));
    expect(currents['source'], equals(0.0));
  });

  test('VCCS current follows controlling voltage', () {
    final circuit = Circuit(2);
    final vccs = VCCS(1, 0, 2, 0, 0.001);

    circuit.addVoltageSource(2, 0, 2.0);
    circuit.addResistor(1, 0, 1000);
    circuit.add(vccs);

    final solution = circuit.solveDC();

    expect(vccs.calculateCurrent(solution), closeTo(0.002, 1e-12));
    expect(solution.voltage(1), closeTo(2.0, 1e-9));
  });

  test('CCCS current follows controlling branch current', () {
    final control = VoltageSource(1, 0, 10.0);
    final cccs = CCCS(2, 0, 2.0, control);

    final solution = Solution([0.0, 10.0, 0.0], {control: 0.01});

    expect(cccs.calculateCurrent(solution), closeTo(0.02, 1e-12));
  });

  test('VCVS output voltage follows controlling voltage', () {
    final circuit = Circuit(2);
    final vcvs = VCVS(1, 0, 2, 0, 3.0);

    circuit.addVoltageSource(2, 0, 2.0);
    circuit.addResistor(1, 0, 1000.0);
    circuit.add(vcvs);

    final solution = circuit.solveDC();

    expect(solution.voltage(1), closeTo(6.0, 1e-9));
    expect(solution.branchCurrent(vcvs), closeTo(-0.006, 1e-9));
  });

  test('CCCS controls output current using solved branch current', () {
    final circuit = Circuit(2);
    final control = circuit.addVoltageSource(1, 0, 5.0);
    circuit.addResistor(1, 0, 1000.0);

    final cccs = circuit.addCCCS(2, 0, 2.0, control);
    circuit.addResistor(2, 0, 1000.0);

    final solution = circuit.solveDC();

    expect(solution.branchCurrent(control), closeTo(-0.005, 1e-9));
    expect(cccs.calculateCurrent(solution), closeTo(-0.01, 1e-9));
    expect(solution.voltage(2), closeTo(10.0, 1e-9));
  });

  test('CCVS output branch current is accessible', () {
    final circuit = Circuit(2);

    final control = VoltageSource(2, 0, 10.0);
    circuit.add(control);
    circuit.addResistor(2, 0, 1000);

    final ccvs = CCVS(1, 0, 100.0, control);
    circuit.add(ccvs);
    circuit.addResistor(1, 0, 1000);

    final solution = circuit.solveDC();

    expect(solution.branchCurrent(ccvs), isA<double>());
    expect(solution.voltage(1), closeTo(-1.0, 1e-9));
  });

  test('zero voltage source with parallel resistor solves', () {
    final circuit = Circuit(1);

    circuit.addVoltageSource(1, 0, 0.0);
    circuit.addResistor(1, 0, 1000.0);

    final solution = circuit.solveDC();

    expect(solution.voltage(1), closeTo(0.0, 1e-9));
  });
  group('Potentiometer tests', () {
    test('behaves as a voltage divider', () {
      final circuit = Circuit(2);

      circuit.addVoltageSource(1, 0, 10.0);
      circuit.addPotentiometer(1, 2, 0, 1000.0, 0.25);

      final solution = circuit.solve();

      expect(solution.voltage(1), closeTo(10.0, 1e-9));
      expect(solution.voltage(2), closeTo(7.5, 1e-9));
    });

    test('rejects invalid resistance', () {
      final circuit = Circuit(3);

      for (final value in [0.0, -100.0, double.nan, double.infinity]) {
        expect(
          () => circuit.addPotentiometer(1, 2, 3, value, 0.5),
          throwsArgumentError,
        );
      }
    });

    test('accepts the wiper at either end and solves', () {
      for (final position in [0.0, 1.0]) {
        final circuit = Circuit(2)
          ..add(VoltageSource(1, 0, 10.0))
          ..add(Resistor(2, 0, 1e6));
        circuit.addPotentiometer(1, 2, 0, 1000.0, position);
        final s = circuit.solveDC();
        expect(s.voltage(2), closeTo(position == 1.0 ? 0.0 : 10.0, 0.05));
      }
    });

    test('rejects invalid wiper positions', () {
      final circuit = Circuit(3);

      for (final position in [
        -0.1,
        1.1,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          () => circuit.addPotentiometer(1, 2, 3, 1000.0, position),
          throwsArgumentError,
        );
      }
    });

    test('validates all three terminal nodes', () {
      final circuit = Circuit(3);

      expect(
        () => circuit.addPotentiometer(-1, 2, 3, 1000.0, 0.5),
        throwsArgumentError,
      );

      expect(
        () => circuit.addPotentiometer(1, 4, 3, 1000.0, 0.5),
        throwsArgumentError,
      );

      expect(
        () => circuit.addPotentiometer(1, 2, 4, 1000.0, 0.5),
        throwsArgumentError,
      );
    });
  });

  test(
    'swapping end terminals and mirroring position preserves wiper voltage',
    () {
      final circuit1 = Circuit(2);
      circuit1.addVoltageSource(1, 0, 10.0);
      circuit1.addPotentiometer(1, 2, 0, 1000.0, 0.25);

      final circuit2 = Circuit(2);
      circuit2.addVoltageSource(1, 0, 10.0);
      circuit2.addPotentiometer(0, 2, 1, 1000.0, 0.75);

      final solution1 = circuit1.solve();
      final solution2 = circuit2.solve();

      expect(solution1.voltage(2), closeTo(solution2.voltage(2), 1e-9));
      expect(solution1.voltage(2), closeTo(7.5, 1e-9));
    },
  );

  group('Remaining passive components batch', () {
    test('variable resistor uses the selected resistance fraction', () {
      final circuit = Circuit(1);
      circuit.addVoltageSource(1, 0, 10.0);
      final element = circuit.addVariableResistor(1, 0, 1000.0, 0.25);
      final solution = circuit.solve();
      expect(element.resistance, closeTo(250.0, 1e-12));
      expect(solution.branchCurrents.values.first, isA<double>());
    });

    test('NTC resistance decreases as temperature rises', () {
      final cool = NTCThermistor(1, 0, 1000.0, 3950.0, 298.15);
      final hot = NTCThermistor(1, 0, 1000.0, 3950.0, 328.15);
      expect(cool.resistance, closeTo(1000.0, 1e-9));
      expect(hot.resistance, lessThan(cool.resistance));
    });

    test('PTC resistance increases as temperature rises', () {
      final cool = PTCThermistor(1, 0, 1000.0, 0.004, 298.15);
      final hot = PTCThermistor(1, 0, 1000.0, 0.004, 348.15);
      expect(cool.resistance, closeTo(1000.0, 1e-9));
      expect(hot.resistance, closeTo(1200.0, 1e-9));
    });

    test('photoresistor follows the configured illumination power law', () {
      final ldr = Photoresistor(
        1,
        0,
        1000.0,
        40.0,
        referenceLux: 10.0,
        gamma: 0.5,
      );
      expect(ldr.resistance, closeTo(500.0, 1e-9));
    });

    test('varistor participates in nonlinear DC solving', () {
      final circuit = Circuit(2);
      circuit.addVoltageSource(1, 0, 10.0);
      circuit.addResistor(1, 2, 1000.0);
      final mov = circuit.addVaristor(2, 0);
      final solution = circuit.solveDC();
      expect(solution.voltage(2), greaterThan(0.0));
      expect(solution.voltage(2), lessThan(10.0));
      expect(mov.calculateCurrent(solution), greaterThan(0.0));
    });

    test('crystal resonator exposes one motional branch and is open at DC', () {
      final circuit = Circuit(1);
      circuit.addVoltageSource(1, 0, 5.0);
      final crystal = circuit.addCrystalResonator(
        1,
        0,
        motionalResistance: 20.0,
        motionalInductance: 10e-3,
        motionalCapacitance: 20e-12,
        shuntCapacitance: 2e-12,
      );
      final solution = circuit.solve();
      expect(crystal.extraUnknowns, 1);
      expect(solution.branchCurrentsFor(crystal).single, closeTo(0.0, 1e-12));
      circuit.step(1e-6);
      expect(crystal.current, greaterThan(0.0));
      expect(crystal.current.isFinite, isTrue);
    });

    test('coupled inductors reserve two branch-current unknowns', () {
      final coupled = CoupledInductors(1, 0, 2, 0, 10e-3, 40e-3, 0.9);
      expect(coupled.extraUnknowns, 2);
      expect(coupled.mutualInductance, closeTo(18e-3, 1e-12));
      final circuit = Circuit(2);
      circuit.addCurrentSource(1, 0, 1.0);
      circuit.addCurrentSource(2, 0, 0.5);
      circuit.addResistor(1, 0, 100.0);
      circuit.addResistor(2, 0, 100.0);
      final pair = circuit.addCoupledInductors(1, 0, 2, 0, 10e-3, 40e-3, 0.9);
      final transient = circuit.step(1e-3);
      final currents = transient.branchCurrentsFor(pair);
      expect(currents.length, 2);
      expect(currents.every((value) => value.isFinite), isTrue);
    });

    test('ideal transformer enforces voltage and current ratios', () {
      final circuit = Circuit(2);
      circuit.addVoltageSource(1, 0, 10.0);
      final transformer = circuit.addTransformer(1, 0, 2, 0, 2.0);
      circuit.addResistor(2, 0, 100.0);
      final solution = circuit.solve();
      expect(solution.voltage(2), closeTo(5.0, 1e-9));
      final currents = solution.branchCurrentsFor(transformer);
      expect(currents[0], closeTo(0.025, 1e-9));
      expect(currents[1], closeTo(-0.05, 1e-9));
    });

    test('rejects invalid passive component parameters and nodes', () {
      final circuit = Circuit(2);
      expect(
        () => circuit.addVariableResistor(1, 0, 100.0, -0.1),
        throwsArgumentError,
      );
      expect(
        () => circuit.addNTCThermistor(1, 0, 1000.0, 3950.0, 0.0),
        throwsArgumentError,
      );
      expect(
        () => circuit.addPTCThermistor(1, 0, 1000.0, 0.004, 298.15),
        returnsNormally,
      );
      expect(
        () => circuit.addPhotoresistor(1, 0, 1000.0, 0.0),
        throwsArgumentError,
      );
      expect(
        () => circuit.addVaristor(1, 0, referenceVoltage: 0.0),
        throwsArgumentError,
      );
      expect(
        () => circuit.addCrystalResonator(
          1,
          0,
          motionalResistance: 1.0,
          motionalInductance: 1.0,
          motionalCapacitance: 0.0,
        ),
        throwsArgumentError,
      );
      expect(
        () => circuit.addCoupledInductors(1, 0, 2, 0, 1.0, 1.0, 1.0),
        throwsArgumentError,
      );
      expect(
        () => circuit.addTransformer(1, 0, 3, 0, 1.0),
        throwsArgumentError,
      );
    });
  });

  group('Independent waveform sources batch', () {
    test(
      'sinusoidal voltage source advances using circuit simulation time',
      () {
        final circuit = Circuit(1);
        final source = circuit.addSinusoidalVoltageSource(1, 0, 5.0, 1.0);
        circuit.addResistor(1, 0, 1000.0);

        final solution = circuit.step(0.25);

        expect(circuit.simulationTime, closeTo(0.25, 1e-12));
        expect(source.value, closeTo(5.0, 1e-9));
        expect(solution.voltage(1), closeTo(5.0, 1e-9));
      },
    );

    test('AC voltage source interprets amplitude as RMS', () {
      final circuit = Circuit(1);
      final source = circuit.addACVoltageSource(1, 0, 10.0, 1.0);
      expect(source.valueAt(0.25), closeTo(10.0 * math.sqrt(2.0), 1e-9));
    });

    test(
      'square, triangle, and sawtooth waveforms use their defined shapes',
      () {
        final circuit = Circuit(1);
        final square = circuit.addSquareWaveVoltageSource(
          1,
          0,
          4.0,
          1.0,
          dutyCycle: 0.25,
          offset: 1.0,
        );
        final triangle = circuit.addTriangleWaveSource(1, 0, 3.0, 1.0);
        final sawtooth = circuit.addSawtoothWaveSource(1, 0, 3.0, 1.0);

        expect(square.valueAt(0.1), closeTo(5.0, 1e-12));
        expect(square.valueAt(0.3), closeTo(-3.0, 1e-12));
        expect(triangle.valueAt(0.0), closeTo(-3.0, 1e-12));
        expect(triangle.valueAt(0.5), closeTo(3.0, 1e-12));
        expect(sawtooth.valueAt(0.0), closeTo(-3.0, 1e-12));
        expect(sawtooth.valueAt(0.5), closeTo(0.0, 1e-12));
      },
    );

    test('pulse source applies delay, rise, width, and fall intervals', () {
      final circuit = Circuit(1);
      final source = circuit.addPulseVoltageSource(
        1,
        0,
        low: 0.0,
        high: 10.0,
        period: 1.0,
        delay: 0.1,
        riseTime: 0.1,
        pulseWidth: 0.2,
        fallTime: 0.1,
      );

      expect(source.valueAt(0.05), closeTo(0.0, 1e-12));
      expect(source.valueAt(0.15), closeTo(5.0, 1e-12));
      expect(source.valueAt(0.25), closeTo(10.0, 1e-12));
      expect(source.valueAt(0.45), closeTo(5.0, 1e-12));
      expect(source.valueAt(0.55), closeTo(0.0, 1e-12));
    });

    test('waveform source parameter validation rejects invalid settings', () {
      final circuit = Circuit(1);
      expect(
        () => circuit.addSinusoidalVoltageSource(1, 0, 1.0, 0.0),
        throwsArgumentError,
      );
      expect(
        () =>
            circuit.addSquareWaveCurrentSource(1, 0, 1.0, 10.0, dutyCycle: 1.0),
        throwsArgumentError,
      );
      expect(
        () => circuit.addPulseVoltageSource(
          1,
          0,
          low: 0.0,
          high: 5.0,
          period: 1.0,
          pulseWidth: 0.9,
          riseTime: 0.1,
          fallTime: 0.1,
        ),
        throwsArgumentError,
      );
    });
  });

  group('Diodes and semiconductor devices batch', () {
    test('Schottky diode has stronger forward current than silicon diode', () {
      final solution = Solution([0.2], {});
      final silicon = Diode(1, 0).calculateCurrent(solution);
      final schottky = SchottkyDiode(1, 0).calculateCurrent(solution);
      expect(schottky, greaterThan(silicon));
      expect(schottky.isFinite, isTrue);
    });

    test(
      'photodiode produces reverse photocurrent in darkness-independent model',
      () {
        final photo = Photodiode(1, 0, photocurrent: 2e-6);
        expect(
          photo.calculateCurrent(Solution([0.0], {})),
          closeTo(-2e-6, 1e-12),
        );
      },
    );

    test('TVS diode conducts in reverse breakdown', () {
      final tvs = TVSDiode(1, 0, breakdownVoltage: 5.0);
      expect(tvs.calculateCurrent(Solution([-5.2], {})), lessThan(0.0));
    });

    test('tunnel diode exhibits a negative differential resistance region', () {
      final tunnel = TunnelDiode(1, 0);
      final atPeak = tunnel.calculateCurrent(Solution([0.1], {}));
      final afterPeak = tunnel.calculateCurrent(Solution([0.2], {}));
      expect(afterPeak, lessThan(atPeak));
    });

    test('DIAC supports positive and negative breakover', () {
      final diac = DIAC(1, 0, breakoverVoltage: 30.0);
      expect(diac.calculateCurrent(Solution([31.0], {})), greaterThan(0.0));
      expect(diac.calculateCurrent(Solution([-31.0], {})), lessThan(0.0));
    });

    test('TRIAC main conductance increases when gate is triggered', () {
      final triac = TRIAC(1, 2, 3);
      final untriggered = triac.mainCurrent(Solution([0.0, 1.0, 0.0], {}));
      final triggered = triac.mainCurrent(Solution([0.0, 1.0, 1.0], {}));
      expect(triggered.abs(), greaterThan(untriggered.abs()));
    });

    test('new semiconductor models reject invalid parameters', () {
      final c = Circuit(3);
      expect(
        () => c.addPhotodiode(1, 0, photocurrent: -1e-6),
        throwsArgumentError,
      );
      expect(
        () => c.addTunnelDiode(1, 0, peakVoltage: 0.0),
        throwsArgumentError,
      );
      expect(() => c.addDIAC(1, 0, breakoverVoltage: 0.0), throwsArgumentError);
      expect(
        () => c.addTRIAC(1, 2, 3, onConductance: 0.0),
        throwsArgumentError,
      );
      expect(() => c.addSchottkyDiode(4, 0), throwsArgumentError);
    });
  });

  group('Transistor category models', () {
    test('N-channel JFET is normally on at zero gate bias', () {
      final jfet = JFET(1, 2, 0, idss: 0.01, pinchOffVoltage: 2.0);
      final currents = jfet.calculateCurrents(Solution([2.0, 0.0], {}));
      expect(currents['drain'], closeTo(0.01, 1e-12));
      expect(currents['gate'], 0.0);
      expect(currents['source'], closeTo(-0.01, 1e-12));
    });

    test('P-channel JFET current has the opposite terminal sign', () {
      final jfet = JFET(
        1,
        2,
        0,
        idss: 0.01,
        pinchOffVoltage: 2.0,
        isPchannel: true,
      );
      final currents = jfet.calculateCurrents(Solution([-2.0, 0.0], {}));
      expect(currents['drain'], closeTo(-0.01, 1e-12));
      expect(currents['source'], closeTo(0.01, 1e-12));
    });

    test('IGBT follows gate-controlled collector-emitter channel law', () {
      final igbt = IGBT(1, 2, 0, k: 0.001, vth: 1.0);
      final currents = igbt.calculateCurrents(Solution([5.0, 3.0], {}));
      expect(currents['collector'], closeTo(0.002, 1e-12));
      expect(currents['emitter'], closeTo(-0.002, 1e-12));
    });

    test(
      'phototransistor adds light-generated collector current and obeys KCL',
      () {
        final photo = Phototransistor(1, 2, 0, photocurrent: 5e-6);
        final currents = photo.calculateCurrents(Solution([5.0, 0.0], {}));
        expect(currents['collector'], greaterThan(4.9e-6));
        expect(currents['base'], lessThan(0.0));
        expect(currents.values.reduce((a, b) => a + b), closeTo(0.0, 1e-15));
      },
    );

    test('depletion-mode MOSFET conducts at zero gate bias', () {
      final fet = DepletionModeMOSFET(
        1,
        2,
        0,
        k: 0.001,
        thresholdMagnitude: 2.0,
      );
      final currents = fet.calculateCurrents(Solution([3.0, 0.0], {}));
      expect(currents['drain'], greaterThan(0.0));
    });

    test('enhancement-mode MOSFET remains off below threshold', () {
      final fet = EnhancementModeMOSFET(
        1,
        2,
        0,
        k: 0.001,
        thresholdMagnitude: 2.0,
      );
      final currents = fet.calculateCurrents(Solution([3.0, 0.0], {}));
      expect(currents['drain'], 0.0);
    });

    test('transistor models reject invalid physical parameters', () {
      final c = Circuit(3);
      expect(
        () => c.addJFET(1, 2, 0, idss: 0.0, pinchOffVoltage: 2.0),
        throwsArgumentError,
      );
      expect(
        () => c.addJFET(1, 2, 0, idss: 0.01, pinchOffVoltage: 0.0),
        throwsArgumentError,
      );
      expect(
        () => c.addPhototransistor(1, 2, 0, photocurrent: -1e-6),
        throwsArgumentError,
      );
      expect(
        () => c.addDepletionModeMOSFET(
          1,
          2,
          0,
          k: 0.001,
          thresholdMagnitude: 0.0,
        ),
        throwsArgumentError,
      );
      expect(
        () => c.addEnhancementModeMOSFET(
          1,
          2,
          0,
          k: 0.001,
          thresholdMagnitude: 0.0,
        ),
        throwsArgumentError,
      );
    });
  });

  group('Operational amplifier models', () {
    test('ideal op-amp closes a non-inverting feedback loop', () {
      final circuit = Circuit(3);
      circuit.addVoltageSource(1, 0, 1.0);
      circuit.addResistor(2, 0, 10000.0);
      circuit.addResistor(3, 2, 10000.0);
      final opAmp = circuit.addIdealOpAmp(1, 2, 3);

      final solution = circuit.solveDC();

      expect(solution.voltage(3), closeTo(2.0, 2e-5));
      expect(solution.voltage(2), closeTo(1.0, 2e-5));
      expect(opAmp.extraUnknowns, 1);
    });

    test('comparator saturates high and low within configured rails', () {
      final highCircuit = Circuit(3);
      highCircuit.addVoltageSource(1, 0, 1.0);
      highCircuit.addResistor(2, 0, 100000.0);
      highCircuit.addResistor(3, 0, 1000.0);
      highCircuit.addComparator(1, 2, 3, outputLow: 0.0, outputHigh: 5.0);
      final high = highCircuit.solveDC();
      expect(high.voltage(3), greaterThan(4.5));
      expect(high.voltage(3), lessThan(5.0));

      final lowCircuit = Circuit(3);
      lowCircuit.addVoltageSource(2, 0, 1.0);
      lowCircuit.addResistor(1, 0, 100000.0);
      lowCircuit.addResistor(3, 0, 1000.0);
      lowCircuit.addComparator(1, 2, 3, outputLow: 0.0, outputHigh: 5.0);
      final low = lowCircuit.solveDC();
      expect(low.voltage(3), lessThan(0.5));
      expect(low.voltage(3), greaterThanOrEqualTo(0.0));
    });

    test('LM358 and rail-to-rail models respect their output ranges', () {
      final lm = Circuit(3);
      lm.addVoltageSource(1, 0, 1.0);
      lm.addResistor(2, 0, 100000.0);
      lm.addResistor(3, 0, 10000.0);
      lm.addLM358(1, 2, 3);
      final lmSolution = lm.solveDC();
      expect(lmSolution.voltage(3), greaterThan(0.0));
      expect(lmSolution.voltage(3), lessThanOrEqualTo(28.0));

      final rail = Circuit(3);
      rail.addVoltageSource(2, 0, 1.0);
      rail.addResistor(1, 0, 100000.0);
      rail.addResistor(3, 0, 10000.0);
      rail.addRailToRailOpAmp(1, 2, 3);
      final railSolution = rail.solveDC();
      expect(railSolution.voltage(3), greaterThanOrEqualTo(0.0));
      expect(railSolution.voltage(3), lessThan(0.5));
    });

    test('non-ideal output resistance causes load-dependent output drop', () {
      final circuit = Circuit(3);
      circuit.addVoltageSource(1, 0, 1.0);
      circuit.addResistor(2, 0, 100000.0);
      circuit.addResistor(3, 0, 100.0);
      circuit.addNonIdealOpAmp(
        1,
        2,
        3,
        openLoopGain: 1e6,
        inputResistance: 1e9,
        outputResistance: 100.0,
        outputLow: -10.0,
        outputHigh: 10.0,
      );
      final solution = circuit.solveDC();
      expect(solution.voltage(3), closeTo(5.0, 0.02));
    });

    test(
      'Schmitt trigger commits hysteresis only after an accepted solution',
      () {
        final trigger = SchmittTrigger(1, 2, 3);
        final highInput = Solution([0.2, 0.0, 0.0], {});
        final lowInput = Solution([-0.2, 0.0, 0.0], {});
        final insideBand = Solution([0.0, 0.0, 0.0], {});

        // A temporary Newton guess may request a high output, but must not
        // mutate persistent state before the solver accepts a solution.
        expect(trigger.outputTarget(highInput), 5.0);
        expect(trigger.outputTarget(insideBand), 0.0);

        trigger.commitState(highInput);
        expect(trigger.outputTarget(insideBand), 5.0);

        // A temporary low-going guess also must not overwrite the committed
        // high state until the solver commits that solution.
        expect(trigger.outputTarget(lowInput), 0.0);
        expect(trigger.outputTarget(insideBand), 5.0);

        trigger.commitState(lowInput);
        expect(trigger.outputTarget(insideBand), 0.0);
      },
    );

    test('clamped varistor law has zero Jacobian outside its clamp', () {
      final varistor = Varistor(
        1,
        0,
        referenceVoltage: 100.0,
        referenceCurrent: 1e-3,
        alpha: 5.0,
      );
      final matrix = [List<double>.filled(1, 0.0)];
      final rhs = List<double>.filled(1, 0.0);
      varistor.stamp(
        matrix,
        rhs,
        0.0,
        Solution([1000.0], {}), // alpha * V / Vref = 50, beyond +40.
      );
      expect(matrix[0][0], 0.0);
    });

    test('TRIAC main-current Jacobian includes gate-control coupling', () {
      final triac = TRIAC(
        1,
        2,
        3,
        onConductance: 10.0,
        offConductance: 1e-8,
        gateTriggerVoltage: 0.7,
        transitionVoltage: 0.1,
      );
      final matrix = List.generate(3, (_) => List<double>.filled(3, 0.0));
      final rhs = List<double>.filled(3, 0.0);
      triac.stamp(matrix, rhs, 0.0, Solution([1.0, 0.0, 0.8], {}));

      // Row for MT2, column for gate: the controlled main conductance
      // changes with gate voltage and must appear in the Newton Jacobian.
      expect(matrix[1][2].abs(), greaterThan(0.0));
    });

    test('clamped diode exponential has zero Jacobian outside clamp', () {
      final diode = Diode(1, 0);
      final highMatrix = [List<double>.filled(1, 0.0)];
      final highRhs = List<double>.filled(1, 0.0);
      diode.stamp(highMatrix, highRhs, 0.0, Solution([81.0 * diode.Vt], {}));
      expect(highMatrix[0][0], 0.0);

      final lowMatrix = [List<double>.filled(1, 0.0)];
      final lowRhs = List<double>.filled(1, 0.0);
      diode.stamp(lowMatrix, lowRhs, 0.0, Solution([-81.0 * diode.Vt], {}));
      expect(lowMatrix[0][0], 0.0);

      final interiorMatrix = [List<double>.filled(1, 0.0)];
      final interiorRhs = List<double>.filled(1, 0.0);
      diode.stamp(
        interiorMatrix,
        interiorRhs,
        0.0,
        Solution([79.0 * diode.Vt], {}),
      );
      expect(interiorMatrix[0][0], greaterThan(0.0));
    });

    test('all eight model constructors expose finite defaults', () {
      final models = <OperationalAmplifier>[
        IdealOpAmp(1, 2, 3),
        NonIdealOpAmp(1, 2, 3),
        LM741(1, 2, 3),
        LM358(1, 2, 3),
        TL081(1, 2, 3),
        RailToRailOpAmp(1, 2, 3),
        GeneralPurposeComparator(1, 2, 3),
        SchmittTrigger(1, 2, 3),
      ];
      for (final model in models) {
        expect(model.openLoopGain.isFinite, isTrue);
        expect(model.inputResistance.isFinite, isTrue);
        expect(model.outputResistance.isFinite, isTrue);
        expect(model.outputLow, lessThan(model.outputHigh));
        expect(model.extraUnknowns, 1);
      }
    });

    test('rejects invalid op-amp electrical parameters', () {
      expect(
        () => Circuit(3).addIdealOpAmp(1, 2, 3, openLoopGain: 0),
        throwsArgumentError,
      );
      expect(
        () => Circuit(3).addLM741(1, 2, 3, inputResistance: double.infinity),
        throwsArgumentError,
      );
      expect(
        () => Circuit(3).addLM358(1, 2, 3, outputResistance: 0),
        throwsArgumentError,
      );
      expect(
        () => Circuit(3).addTL081(1, 2, 3, outputLow: 5, outputHigh: 5),
        throwsArgumentError,
      );
      expect(
        () => Circuit(
          3,
        ).addSchmittTrigger(1, 2, 3, lowerThreshold: 0.2, upperThreshold: 0.1),
        throwsArgumentError,
      );
      expect(() => Circuit(3).addComparator(1, 4, 3), throwsArgumentError);
    });

    test('op-amp terminal currents include both inputs and output branch', () {
      final circuit = Circuit(3);
      circuit.addVoltageSource(1, 0, 1.0);
      circuit.addResistor(2, 0, 10000.0);
      circuit.addResistor(3, 0, 1000.0);
      final opAmp = circuit.addIdealOpAmp(1, 2, 3);
      final solution = circuit.solveDC();
      final currents = opAmp.terminalCurrents(solution);
      expect(currents, hasLength(3));
      expect(currents[0], closeTo(-currents[1], 1e-15));
      expect(currents[2], lessThan(0.0));
      expect(currents.every((value) => value.isFinite), isTrue);
    });
  });
}
