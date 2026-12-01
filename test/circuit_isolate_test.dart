import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';

import '../lib/voltSim/voltSim_Engine/circuit_isolate.dart';

import '../lib/voltSim/voltSim_Engine/mna_solver.dart';
import '../lib/voltSim/voltSim_Engine/component.dart';

Future<String> _getLoadError(
  ComponentSpec? spec, {
  int nodeCount = 1,
  double dt = 1e-5,
}) async {
  final engine = CircuitEngineHandle();

  await engine.start();
  await engine.ready;

  final errors = <EngineErrorEvent>[];
  final subscription = engine.events.listen((event) {
    if (event is EngineErrorEvent) {
      errors.add(event);
    }
  });

  engine.loadCircuit(nodeCount, spec == null ? [] : [spec], dt: dt);

  await Future<void>.delayed(const Duration(milliseconds: 200));

  await subscription.cancel();
  engine.dispose();

  expect(errors, isNotEmpty);
  return errors.first.message;
}

Future<List<String>> _getSetValueErrors(
  List<({String label, double value})> updates,
) async {
  final engine = CircuitEngineHandle();

  await engine.start();
  await engine.ready;

  final errors = <EngineErrorEvent>[];
  final subscription = engine.events.listen((event) {
    if (event is EngineErrorEvent) {
      errors.add(event);
    }
  });

  // A valid circuit for testing live updates.
  engine.loadCircuit(1, [
    ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
    ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
  ]);

  await Future<void>.delayed(const Duration(milliseconds: 200));

  for (final update in updates) {
    engine.setValue(update.label, update.value);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  await subscription.cancel();
  engine.dispose();

  return errors.map((e) => e.message).toList();
}

Future<SimulationSnapshot> _nextSnapshotWhere(
  CircuitEngineHandle engine,
  bool Function(SimulationSnapshot) condition,
) {
  return engine.events
      .where((event) => event is SimulationSnapshot && condition(event))
      .cast<SimulationSnapshot>()
      .first
      .timeout(const Duration(seconds: 3));
}

class TransientFailureElement implements Element, NonlinearElement {
  int transientStampCount = 0;

  @override
  int get extraUnknowns => 0;

  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    // DC operating point: 0 V.
    if (dt == 0) {
      A[0][0] = 1.0;
      b[0] = 0.0;
      return;
    }

    transientStampCount++;

    // First transient solve: 0 V.
    // Subsequent transient solves: alternate between 0 V and 10 V.
    final target = transientStampCount == 1
        ? 0.0
        : (guess!.voltage(1) < 5.0 ? 10.0 : 0.0);

    A[0][0] = 1.0;
    b[0] = target;
  }
}

void main() {
  group('Circuit isolate component factory', () {
    test('loads a CCCS referencing a later-listed voltage source', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      final errors = <EngineErrorEvent>[];
      final subscription = engine.events.listen((event) {
        if (event is EngineErrorEvent) {
          errors.add(event);
        }
      });

      engine.loadCircuit(2, [
        ComponentSpec(
          'cccs',
          'F1',
          [1, 0],
          {'gain': 2.0, 'controlLabel': 'V1'},
        ),
        ComponentSpec('voltageSource', 'V1', [2, 0], {'volts': 5.0}),
        ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ComponentSpec('resistor', 'R2', [2, 0], {'ohms': 1000.0}),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(errors, isEmpty);

      await subscription.cancel();
      engine.dispose();
    });
  });

  test('loads a CCVS referencing a later-listed voltage source', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(2, [
      ComponentSpec(
        'ccvs',
        'H1',
        [1, 0],
        {'transresistance': 100.0, 'controlLabel': 'V1'},
      ),
      ComponentSpec('voltageSource', 'V1', [2, 0], {'volts': 5.0}),
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ComponentSpec('resistor', 'R2', [2, 0], {'ohms': 1000.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isEmpty);

    await subscription.cancel();
    engine.dispose();
  });

  test('publishes terminal currents for all four controlled sources', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) errors.add(event);
    });

    engine.loadCircuit(5, [
      ComponentSpec('vcvs', 'E1', [1, 0, 4, 0], {'gain': 2.0}),
      ComponentSpec('vccs', 'G1', [2, 0, 4, 0], {'gm': 0.001}),
      ComponentSpec(
        'cccs',
        'F1',
        [3, 0],
        {'gain': 2.0, 'controlLabel': 'VCTRL'},
      ),
      ComponentSpec(
        'ccvs',
        'H1',
        [5, 0],
        {'transresistance': 100.0, 'controlLabel': 'VCTRL'},
      ),
      ComponentSpec('voltageSource', 'VCTRL', [4, 0], {'volts': 5.0}),
      ComponentSpec('resistor', 'RCTRL', [4, 0], {'ohms': 1000.0}),
      ComponentSpec('resistor', 'RE1', [1, 0], {'ohms': 1000.0}),
      ComponentSpec('resistor', 'RG1', [2, 0], {'ohms': 1000.0}),
      ComponentSpec('resistor', 'RF1', [3, 0], {'ohms': 1000.0}),
      ComponentSpec('resistor', 'RH1', [5, 0], {'ohms': 1000.0}),
    ]);

    final snapshotFuture = _nextSnapshotWhere(engine, (_) => true);
    engine.startSimulation(stepsPerFrame: 1);
    final snapshot = await snapshotFuture;

    expect(errors, isEmpty);
    expect(snapshot.nodeVoltages[0], closeTo(10.0, 1e-8));
    expect(snapshot.nodeVoltages[1], closeTo(5.0, 1e-8));
    expect(snapshot.nodeVoltages[2], closeTo(10.0, 1e-8));
    expect(snapshot.nodeVoltages[4], closeTo(-0.5, 1e-8));

    expect(snapshot.componentCurrents['E1'], closeTo(-0.01, 1e-8));
    expect(snapshot.componentCurrents['G1'], closeTo(-0.005, 1e-8));
    expect(snapshot.componentCurrents['F1'], closeTo(-0.01, 1e-8));
    expect(snapshot.componentCurrents['H1'], closeTo(0.0005, 1e-8));

    final e1Terminals = snapshot.terminalCurrents['E1']!.terminalCurrents;
    expect(e1Terminals, hasLength(2));
    expect(e1Terminals[0], closeTo(-0.01, 1e-8));
    expect(e1Terminals[1], closeTo(0.01, 1e-8));

    final g1Terminals = snapshot.terminalCurrents['G1']!.terminalCurrents;
    expect(g1Terminals, hasLength(2));
    expect(g1Terminals[0], closeTo(-0.005, 1e-8));
    expect(g1Terminals[1], closeTo(0.005, 1e-8));

    final f1Terminals = snapshot.terminalCurrents['F1']!.terminalCurrents;
    expect(f1Terminals, hasLength(2));
    expect(f1Terminals[0], closeTo(-0.01, 1e-8));
    expect(f1Terminals[1], closeTo(0.01, 1e-8));

    final h1Terminals = snapshot.terminalCurrents['H1']!.terminalCurrents;
    expect(h1Terminals, hasLength(2));
    expect(h1Terminals[0], closeTo(0.0005, 1e-8));
    expect(h1Terminals[1], closeTo(-0.0005, 1e-8));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a CCCS with a missing control label', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec(
        'cccs',
        'F1',
        [1, 0],
        {'gain': 2.0, 'controlLabel': 'MISSING'},
      ),
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('CCCS control component not found'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a CCCS controlled by a resistor', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ComponentSpec('cccs', 'F1', [1, 0], {'gain': 2.0, 'controlLabel': 'R1'}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a CCVS controlled by a resistor', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ComponentSpec(
        'ccvs',
        'H1',
        [1, 0],
        {'transresistance': 100.0, 'controlLabel': 'R1'},
      ),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a resistor with an incorrect node count', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1], {'ohms': 1000.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires 2 nodes'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a VCVS with an incorrect node count', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('vcvs', 'E1', [1, 0, 1], {'gain': 2.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires 4 nodes'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a BJT with an incorrect node count', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('bjt', 'Q1', [1, 0], {'BF': 100.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires 3 nodes'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a MOSFET with an incorrect node count', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('mosfet', 'M1', [1, 0], {}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires 3 nodes'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects an unknown component type', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('unknownComponent', 'X1', [1, 0], {}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(
      errors.first.message,
      contains('Unknown component type: unknownComponent'),
    );

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects an LED with an invalid color index', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('led', 'D1', [1, 0], {'colorIndex': 999.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('Invalid LED color index'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects duplicate component labels', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 2000.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('Duplicate component label: R1'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects an empty component label', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', '', [1, 0], {'ohms': 1000.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('Component labels cannot be empty'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a resistor with negative resistance', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': -1000.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires a positive'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a resistor with zero resistance', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 0.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires a positive'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a resistor with missing resistance parameter', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1, 0], {}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires a finite numeric'));
    expect(errors.first.message, contains('"ohms"'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a resistor with infinite resistance', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': double.infinity}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires a finite numeric'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects a resistor with NaN resistance', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': double.nan}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, isNotEmpty);
    expect(errors.first.message, contains('requires a finite numeric'));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects invalid component parameters', () async {
    final cases = <({String name, ComponentSpec spec, String expected})>[
      // Capacitor
      (
        name: 'zero capacitance',
        spec: ComponentSpec('capacitor', 'C1', [0, 0], {'farads': 0.0}),
        expected: 'requires a positive',
      ),
      (
        name: 'negative capacitance',
        spec: ComponentSpec('capacitor', 'C1', [0, 0], {'farads': -1e-6}),
        expected: 'requires a positive',
      ),
      (
        name: 'missing capacitance',
        spec: ComponentSpec('capacitor', 'C1', [0, 0], {}),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'NaN initial voltage',
        spec: ComponentSpec(
          'capacitor',
          'C1',
          [0, 0],
          {'farads': 1e-6, 'initialVoltage': double.nan},
        ),
        expected: 'requires a finite numeric',
      ),

      // Inductor
      (
        name: 'zero inductance',
        spec: ComponentSpec('inductor', 'L1', [0, 0], {'henries': 0.0}),
        expected: 'requires a positive',
      ),
      (
        name: 'negative inductance',
        spec: ComponentSpec('inductor', 'L1', [0, 0], {'henries': -1e-3}),
        expected: 'requires a positive',
      ),
      (
        name: 'missing inductance',
        spec: ComponentSpec('inductor', 'L1', [0, 0], {}),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'infinite initial current',
        spec: ComponentSpec(
          'inductor',
          'L1',
          [0, 0],
          {'henries': 1e-3, 'initialCurrent': double.infinity},
        ),
        expected: 'requires a finite numeric',
      ),

      // Voltage and current sources
      (
        name: 'missing voltage',
        spec: ComponentSpec('voltageSource', 'V1', [0, 0], {}),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'NaN voltage',
        spec: ComponentSpec(
          'voltageSource',
          'V1',
          [0, 0],
          {'volts': double.nan},
        ),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'missing current',
        spec: ComponentSpec('currentSource', 'I1', [0, 0], {}),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'infinite current',
        spec: ComponentSpec(
          'currentSource',
          'I1',
          [0, 0],
          {'amps': double.infinity},
        ),
        expected: 'requires a finite numeric',
      ),

      // Controlled sources
      (
        name: 'missing VCVS gain',
        spec: ComponentSpec('vcvs', 'E1', [0, 0, 0, 0], {}),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'NaN VCCS transconductance',
        spec: ComponentSpec('vccs', 'G1', [0, 0, 0, 0], {'gm': double.nan}),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'infinite CCCS gain',
        spec: ComponentSpec('cccs', 'F1', [0, 0], {'gain': double.infinity}),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'NaN CCVS transresistance',
        spec: ComponentSpec(
          'ccvs',
          'H1',
          [0, 0],
          {'transresistance': double.nan},
        ),
        expected: 'requires a finite numeric',
      ),

      // Diode
      (
        name: 'zero diode saturation current',
        spec: ComponentSpec('diode', 'D1', [0, 0], {'Is': 0.0}),
        expected: 'requires a positive',
      ),
      (
        name: 'negative diode ideality factor',
        spec: ComponentSpec('diode', 'D1', [0, 0], {'n': -1.0}),
        expected: 'requires a positive',
      ),
      (
        name: 'infinite diode saturation current',
        spec: ComponentSpec('diode', 'D1', [0, 0], {'Is': double.infinity}),
        expected: 'requires a finite numeric',
      ),

      // Zener
      (
        name: 'zero Zener breakdown voltage',
        spec: ComponentSpec('zener', 'Z1', [0, 0], {'breakdownVoltage': 0.0}),
        expected: 'requires a positive',
      ),
      (
        name: 'missing Zener breakdown voltage',
        spec: ComponentSpec('zener', 'Z1', [0, 0], {}),
        expected: 'requires a finite numeric',
      ),

      // BJT
      (
        name: 'zero BJT saturation current',
        spec: ComponentSpec('bjt', 'Q1', [0, 0, 0], {'Is': 0.0}),
        expected: 'requires a positive',
      ),
      (
        name: 'negative BJT forward gain',
        spec: ComponentSpec('bjt', 'Q1', [0, 0, 0], {'BF': -10.0}),
        expected: 'requires a positive',
      ),
      (
        name: 'NaN BJT reverse gain',
        spec: ComponentSpec('bjt', 'Q1', [0, 0, 0], {'BR': double.nan}),
        expected: 'requires a finite numeric',
      ),

      // MOSFET
      (
        name: 'zero MOSFET k',
        spec: ComponentSpec('mosfet', 'M1', [0, 0, 0], {'k': 0.0, 'vth': 2.0}),
        expected: 'requires a positive',
      ),
      (
        name: 'NaN MOSFET threshold voltage',
        spec: ComponentSpec(
          'mosfet',
          'M1',
          [0, 0, 0],
          {'k': 1e-3, 'vth': double.nan},
        ),
        expected: 'requires a finite numeric',
      ),
      (
        name: 'negative MOSFET lambda',
        spec: ComponentSpec(
          'mosfet',
          'M1',
          [0, 0, 0],
          {'k': 1e-3, 'vth': 2.0, 'lambda': -0.01},
        ),
        expected: 'non-negative',
      ),
      (
        name: 'infinite MOSFET lambda',
        spec: ComponentSpec(
          'mosfet',
          'M1',
          [0, 0, 0],
          {'k': 1e-3, 'vth': 2.0, 'lambda': double.infinity},
        ),
        expected: 'requires a finite numeric',
      ),
    ];

    for (final testCase in cases) {
      final error = await _getLoadError(testCase.spec);

      expect(error, contains(testCase.expected), reason: testCase.name);
    }
  });

  test('accepts valid boundary and signed component parameters', () async {
    final cases =
        <({String name, int nodeCount, List<ComponentSpec> components})>[
          (
            name: 'zero voltage source',
            nodeCount: 1,
            components: [
              ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 0.0}),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
            ],
          ),
          (
            name: 'negative voltage source',
            nodeCount: 1,
            components: [
              ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': -5.0}),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
            ],
          ),
          (
            name: 'zero current source',
            nodeCount: 1,
            components: [
              ComponentSpec('currentSource', 'I1', [1, 0], {'amps': 0.0}),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
            ],
          ),
          (
            name: 'negative current source',
            nodeCount: 1,
            components: [
              ComponentSpec('currentSource', 'I1', [1, 0], {'amps': -0.01}),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
            ],
          ),
          (
            name: 'negative VCVS gain',
            nodeCount: 2,
            components: [
              ComponentSpec('vcvs', 'E1', [1, 0, 2, 0], {'gain': -2.0}),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
              ComponentSpec('voltageSource', 'V1', [2, 0], {'volts': 1.0}),
              ComponentSpec('resistor', 'R2', [2, 0], {'ohms': 1000.0}),
            ],
          ),
          (
            name: 'negative VCCS transconductance',
            nodeCount: 2,
            components: [
              ComponentSpec('vccs', 'G1', [1, 0, 2, 0], {'gm': -0.001}),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
              ComponentSpec('voltageSource', 'V1', [2, 0], {'volts': 1.0}),
              ComponentSpec('resistor', 'R2', [2, 0], {'ohms': 1000.0}),
            ],
          ),
          (
            name: 'zero MOSFET lambda',
            nodeCount: 2,
            components: [
              ComponentSpec(
                'mosfet',
                'M1',
                [1, 2, 0],
                {'k': 0.001, 'vth': 2.0, 'lambda': 0.0},
              ),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
              ComponentSpec('voltageSource', 'V1', [2, 0], {'volts': 0.0}),
            ],
          ),
          (
            name: 'negative capacitor initial voltage',
            nodeCount: 1,
            components: [
              ComponentSpec(
                'capacitor',
                'C1',
                [1, 0],
                {'farads': 1e-6, 'initialVoltage': -5.0},
              ),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
            ],
          ),
          (
            name: 'negative inductor initial current',
            nodeCount: 1,
            components: [
              ComponentSpec(
                'inductor',
                'L1',
                [1, 0],
                {'henries': 1e-3, 'initialCurrent': -0.01},
              ),
              ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
            ],
          ),
        ];

    for (final testCase in cases) {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      final errors = <EngineErrorEvent>[];
      final subscription = engine.events.listen((event) {
        if (event is EngineErrorEvent) {
          errors.add(event);
        }
      });

      engine.loadCircuit(testCase.nodeCount, testCase.components);

      await Future<void>.delayed(const Duration(milliseconds: 200));

      if (errors.isNotEmpty) {
        fail(
          '${testCase.name} failed to load:\n'
          '${errors.first.message}',
        );
      }

      await subscription.cancel();
      engine.dispose();
    }
  });

  test('rejects malformed LED, BJT, and MOSFET parameters', () async {
    final cases = <({String name, ComponentSpec spec, String expected})>[
      // LED colour index
      (
        name: 'fractional LED colour index',
        spec: ComponentSpec('led', 'D1', [0, 0], {'colorIndex': 1.5}),
        expected: 'finite integer',
      ),
      (
        name: 'string LED colour index',
        spec: ComponentSpec('led', 'D1', [0, 0], {'colorIndex': 'red'}),
        expected: 'finite integer',
      ),
      (
        name: 'NaN LED colour index',
        spec: ComponentSpec('led', 'D1', [0, 0], {'colorIndex': double.nan}),
        expected: 'finite integer',
      ),

      // BJT polarity
      (
        name: 'invalid BJT polarity value',
        spec: ComponentSpec('bjt', 'Q1', [0, 0, 0], {'isPnp': 2}),
        expected: 'to be a boolean or numeric 0/1',
      ),
      (
        name: 'string BJT polarity value',
        spec: ComponentSpec('bjt', 'Q1', [0, 0, 0], {'isPnp': 'true'}),
        expected: 'to be a boolean or numeric 0/1',
      ),

      // MOSFET polarity
      (
        name: 'negative MOSFET polarity value',
        spec: ComponentSpec(
          'mosfet',
          'M1',
          [0, 0, 0],
          {'k': 0.001, 'vth': 2.0, 'isPmos': -1},
        ),
        expected: 'to be a boolean or numeric 0/1',
      ),
      (
        name: 'infinite MOSFET polarity value',
        spec: ComponentSpec(
          'mosfet',
          'M1',
          [0, 0, 0],
          {'k': 0.001, 'vth': 2.0, 'isPmos': double.infinity},
        ),
        expected: 'to be a boolean or numeric 0/1',
      ),
    ];

    for (final testCase in cases) {
      final error = await _getLoadError(testCase.spec);

      expect(error, contains(testCase.expected), reason: testCase.name);
    }
  });

  group('Inductor start-up', () {
    test('RL current ramps with the L/R time constant', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      try {
        // tau = L / R = 0.1 / 10 = 10 ms
        final loaded = await engine.loadCircuit(2, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 10.0}),
          ComponentSpec('resistor', 'R1', [1, 2], {'ohms': 10.0}),
          ComponentSpec('inductor', 'L1', [2, 0], {'henries': 0.1}),
        ], dt: 1e-4);
        expect(loaded, isTrue);

        engine.startSimulation(timeScale: 1.0);
        final snapshot = await _nextSnapshotWhere(
          engine,
          (s) => s.simTime >= 0.004 && s.componentCurrents.containsKey('L1'),
        );
        final expected = 1.0 * (1 - math.exp(-snapshot.simTime / 0.01));
        expect(snapshot.componentCurrents['L1']!.abs(), closeTo(expected, 0.03));
        expect(snapshot.componentCurrents['L1']!.abs(), lessThan(0.95));
      } finally {
        engine.dispose();
      }
    });
  });

  group('Open switches', () {
    test('an open SPST carries exactly zero current', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      try {
        final loaded = await engine.loadCircuit(2, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 10.0}),
          ComponentSpec('spstSwitch', 'S1', [1, 2], {'closed': false}),
          ComponentSpec('resistor', 'R1', [2, 0], {'ohms': 1000.0}),
        ], dt: 0.001);
        expect(loaded, isTrue);

        engine.startSimulation(stepsPerFrame: 1);
        final snapshot = await _nextSnapshotWhere(
          engine,
          (s) => s.componentCurrents.containsKey('S1'),
        );
        expect(snapshot.componentCurrents['S1'], 0.0);
        expect(snapshot.nodeVoltages[1].abs(), lessThan(1e-6));
      } finally {
        engine.dispose();
      }
    });
  });

  group('Transient energy state across topology rebuilds', () {
    test(
      'preserves capacitor voltage so it discharges after a rebuild',
      () async {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        try {
          final initiallyLoaded = await engine.loadCircuit(2, [
            ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 10.0}),
            ComponentSpec(
              'spstSwitch',
              'S1',
              [1, 2],
              {'closed': true, 'onResistance': 0.001, 'offResistance': 1e9},
            ),
            ComponentSpec('resistor', 'R1', [2, 0], {'ohms': 10.0}),
            ComponentSpec('capacitor', 'C1', [2, 0], {'farads': 0.001}),
          ], dt: 0.01);
          expect(initiallyLoaded, isTrue);

          engine.startSimulation(stepsPerFrame: 1);
          final charged = await _nextSnapshotWhere(
            engine,
            (snapshot) => snapshot.componentCurrents.containsKey('C1'),
          );
          expect(charged.nodeVoltages[1], closeTo(10.0, 1e-3));

          // Flip the same SPST switch open. The source is still present, but
          // isolated from the capacitor's resistor discharge path.
          final replacementLoaded = await engine.loadCircuit(2, [
            ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 10.0}),
            ComponentSpec(
              'spstSwitch',
              'S1',
              [1, 2],
              {'closed': false, 'onResistance': 0.001, 'offResistance': 1e9},
            ),
            ComponentSpec('resistor', 'R1', [2, 0], {'ohms': 10.0}),
            ComponentSpec('capacitor', 'C1', [2, 0], {'farads': 0.001}),
          ], dt: 0.01);
          expect(replacementLoaded, isTrue);

          engine.startSimulation(stepsPerFrame: 1);
          final discharging = await _nextSnapshotWhere(
            engine,
            (snapshot) => snapshot.componentCurrents.containsKey('C1'),
          );
          expect(discharging.nodeVoltages[1], closeTo(5.0, 1e-3));
          expect(discharging.componentCurrents['C1'], closeTo(-0.5, 1e-3));
          expect(discharging.componentCurrents['R1'], closeTo(0.5, 1e-3));
        } finally {
          engine.dispose();
        }
      },
    );

    test('explicit reset clears capacitor voltage to zero', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      try {
        final circuit = [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 0.0}),
          ComponentSpec('resistor', 'R1', [1, 2], {'ohms': 1.0}),
          ComponentSpec('capacitor', 'C1', [2, 0], {'farads': 1.0}),
        ];

        expect(await engine.loadCircuit(2, circuit, dt: 0.1), isTrue);
        engine.setValue('V1', 5.0);
        final chargedFuture = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.simTime >= 0.3,
        );
        engine.startSimulation(stepsPerFrame: 1);
        final charged = await chargedFuture;
        expect(charged.nodeVoltages[1], greaterThan(1.0));

        final stopped = engine.events
            .where((event) => event is EngineStoppedEvent)
            .first;
        engine.stopSimulation();
        await stopped.timeout(const Duration(seconds: 3));

        // Reset differs from a switch/topology rebuild: the capacitor starts
        // at 0 V, even though the DC operating point is 5 V.
        expect(
          await engine.loadCircuit(
            2,
            [
              ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
              ComponentSpec('resistor', 'R1', [1, 2], {'ohms': 1.0}),
              ComponentSpec('capacitor', 'C1', [2, 0], {'farads': 1.0}),
            ],
            dt: 0.1,
            preserveTransientState: false,
          ),
          isTrue,
        );

        final firstAfterResetFuture = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.simTime >= 0.1,
        );
        engine.startSimulation(stepsPerFrame: 1);
        final firstAfterReset = await firstAfterResetFuture;

        // Backward Euler from Vc(0) = 0: Vc(1) = 5 / (1 + R*C/dt).
        expect(firstAfterReset.nodeVoltages[1], closeTo(5.0 / 11.0, 1e-6));
      } finally {
        engine.dispose();
      }
    });

    test(
      'preserves inductor current so it freewheels after a rebuild',
      () async {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        try {
          final initiallyLoaded = await engine.loadCircuit(2, [
            ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 10.0}),
            ComponentSpec('resistor', 'R1', [1, 2], {'ohms': 10.0}),
            ComponentSpec('inductor', 'L1', [2, 0], {'henries': 0.1}),
          ], dt: 0.01);
          expect(initiallyLoaded, isTrue);

          engine.startSimulation(stepsPerFrame: 1);
          // The inductor now starts from zero current and ramps (tau = 10 ms,
          // dt = 10 ms, so the error halves each step). Wait for it to settle.
          final energized = await _nextSnapshotWhere(
            engine,
            (snapshot) =>
                snapshot.simTime >= 0.25 &&
                snapshot.componentCurrents.containsKey('L1'),
          );
          expect(energized.componentCurrents['L1'], closeTo(1.0, 1e-4));

          // Simulate opening the source switch while retaining a valid
          // freewheel path across the inductor.
          final replacementLoaded = await engine.loadCircuit(1, [
            ComponentSpec('inductor', 'L1', [1, 0], {'henries': 0.1}),
            ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 10.0}),
          ], dt: 0.01);
          expect(replacementLoaded, isTrue);

          engine.startSimulation(stepsPerFrame: 1);
          final freewheeling = await _nextSnapshotWhere(
            engine,
            (snapshot) => snapshot.componentCurrents.containsKey('L1'),
          );
          expect(freewheeling.componentCurrents['L1'], closeTo(0.5, 1e-5));
          expect(freewheeling.componentCurrents['L1'], greaterThan(0.0));
          expect(freewheeling.componentCurrents['R1'], closeTo(-0.5, 1e-5));
        } finally {
          engine.dispose();
        }
      },
    );
  });

  group('Circuit load acknowledgement and boolean model flags', () {
    test('loadCircuit acknowledges a successfully committed circuit', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      try {
        final loaded = await engine.loadCircuit(1, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ]);
        expect(loaded, isTrue);
      } finally {
        engine.dispose();
      }
    });

    test(
      'loadCircuit reports a rejected replacement without throwing',
      () async {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        try {
          final loaded = await engine.loadCircuit(1, [
            ComponentSpec('unknownElement', 'X1', [1, 0], {}),
          ]);
          expect(loaded, isFalse);
        } finally {
          engine.dispose();
        }
      },
    );

    test('BJT factory accepts boolean polarity defaults', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      try {
        final loaded = await engine.loadCircuit(1, [
          ComponentSpec('bjt', 'Q1', [1, 0, 0], {'isPnp': true}),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ]);
        expect(loaded, isTrue);
      } finally {
        engine.dispose();
      }
    });

    test('MOSFET factory accepts boolean polarity defaults', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      try {
        final loaded = await engine.loadCircuit(1, [
          ComponentSpec(
            'mosfet',
            'M1',
            [1, 0, 0],
            {'k': 0.001, 'vth': 2.0, 'isPmos': true},
          ),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ]);
        expect(loaded, isTrue);
      } finally {
        engine.dispose();
      }
    });
  });

  test(
    'SPDT and DPDT accept integral double positions from the properties panel',
    () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      try {
        // SPDT has three non-ground terminals, so its circuit node count is 3.
        final spdtLoaded = await engine.loadCircuit(3, [
          ComponentSpec('spdtSwitch', 'S1', [1, 2, 3], {'position': 1.0}),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ]);
        expect(spdtLoaded, isTrue);

        // Reuse the same worker to ensure the second switch can be loaded after
        // the SPDT circuit has been replaced.
        final dpdtLoaded = await engine.loadCircuit(6, [
          ComponentSpec(
            'dpdtSwitch',
            'S2',
            [1, 2, 3, 4, 5, 6],
            {'position': 1.0},
          ),
          ComponentSpec('resistor', 'R2', [1, 0], {'ohms': 1000.0}),
          ComponentSpec('resistor', 'R3', [4, 0], {'ohms': 1000.0}),
        ]);
        expect(dpdtLoaded, isTrue);
      } finally {
        engine.dispose();
      }
    },
  );

  group('Circuit isolate load validation', () {
    test('rejects a negative node count', () async {
      final error = await _getLoadError(null, nodeCount: -1);

      expect(error, contains('Node count cannot be negative'));
    });

    test('rejects invalid simulation timesteps', () async {
      final cases = <({String name, double dt})>[
        (name: 'zero timestep', dt: 0.0),
        (name: 'negative timestep', dt: -1e-5),
        (name: 'infinite timestep', dt: double.infinity),
        (name: 'NaN timestep', dt: double.nan),
      ];

      for (final testCase in cases) {
        final error = await _getLoadError(null, dt: testCase.dt);

        expect(
          error,
          contains('Simulation timestep must be finite and positive'),
          reason: testCase.name,
        );
      }
    });

    test('preserves the previous circuit after failed replacement', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      final errors = <EngineErrorEvent>[];
      final subscription = engine.events.listen((event) {
        if (event is EngineErrorEvent) {
          errors.add(event);
        }
      });

      // First load a valid circuit.
      engine.loadCircuit(1, [
        ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
        ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(errors, isEmpty);

      // Attempt to replace it with an invalid circuit: two ideal voltage
      // sources in parallel (a voltage-source loop is singular). A merely
      // floating node is no longer an error: GMIN cures it, as in SPICE.
      engine.loadCircuit(1, [
        ComponentSpec('voltageSource', 'V2', [1, 0], {'volts': 5.0}),
        ComponentSpec('voltageSource', 'V3', [1, 0], {'volts': 3.0}),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(errors, isNotEmpty);
      expect(errors.first.message, contains('Failed to load circuit'));

      final errorCountAfterFailedLoad = errors.length;

      // R1 must still exist if the original circuit was preserved.
      engine.setValue('R1', 2000.0);

      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(
        errors.length,
        errorCountAfterFailedLoad,
        reason: 'The original component label R1 should still be available.',
      );

      // R2 must not have been committed from the failed replacement.
      engine.setValue('R2', 2000.0);

      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(errors.length, errorCountAfterFailedLoad + 1);
      expect(errors.last.message, contains('Unknown component label: R2'));

      await subscription.cancel();
      engine.dispose();
    });
  });

  group('Live component value validation', () {
    test('rejects invalid resistor values', () async {
      final cases = <({double value, String expectedError})>[
        (
          value: 0.0,
          expectedError: 'Resistor resistance must be finite and positive',
        ),
        (
          value: -100.0,
          expectedError: 'Resistor resistance must be finite and positive',
        ),
        (
          value: double.infinity,
          expectedError: 'Live component values must be finite',
        ),
        (
          value: double.nan,
          expectedError: 'Live component values must be finite',
        ),
      ];

      for (final testCase in cases) {
        final errors = await _getSetValueErrors([
          (label: 'R1', value: testCase.value),
        ]);

        expect(errors, hasLength(1));
        expect(
          errors.first,
          contains(testCase.expectedError),
          reason: 'Invalid resistor value: ${testCase.value}',
        );
      }
    });

    test('rejects non-finite voltage source values', () async {
      final updates = <({String label, double value})>[
        (label: 'V1', value: double.infinity),
        (label: 'V1', value: double.negativeInfinity),
        (label: 'V1', value: double.nan),
      ];

      final errors = await _getSetValueErrors(updates);

      expect(errors, hasLength(3));

      for (final error in errors) {
        expect(error, contains('Live component values must be finite'));
      }
    });

    test('accepts valid negative voltage source values', () async {
      final errors = await _getSetValueErrors([(label: 'V1', value: -5.0)]);

      expect(errors, isEmpty);
    });
  });

  test('valid updates work and rejected updates preserve old values', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    // Invalid update: resistance must remain 1000 ohms.
    engine.setValue('R1', 0.0);

    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(errors, hasLength(1));
    expect(
      errors.first.message,
      contains('Resistor resistance must be finite and positive'),
    );

    // Start simulation and verify the original values remain intact.
    engine.startSimulation();

    final initial = await _nextSnapshotWhere(
      engine,
      (s) => s.componentCurrents.containsKey('R1'),
    );

    expect(initial.nodeVoltages[0], closeTo(5.0, 1e-6));
    expect(initial.componentCurrents['R1'], closeTo(0.005, 1e-6));

    // Valid resistor update: 1k -> 2k.
    final afterResistanceUpdate = _nextSnapshotWhere(
      engine,
      (s) =>
          s.componentCurrents['R1'] != null &&
          (s.componentCurrents['R1']! - 0.0025).abs() < 1e-6,
    );

    engine.setValue('R1', 2000.0);

    final resistanceSnapshot = await afterResistanceUpdate;

    expect(resistanceSnapshot.componentCurrents['R1'], closeTo(0.0025, 1e-6));

    // Valid voltage source update: 5V -> 10V.
    final afterVoltageUpdate = _nextSnapshotWhere(
      engine,
      (s) =>
          s.nodeVoltages[0] > 9.999 &&
          s.componentCurrents['R1'] != null &&
          (s.componentCurrents['R1']! - 0.005).abs() < 1e-6,
    );

    engine.setValue('V1', 10.0);

    final voltageSnapshot = await afterVoltageUpdate;

    expect(voltageSnapshot.nodeVoltages[0], closeTo(10.0, 1e-6));
    expect(voltageSnapshot.componentCurrents['R1'], closeTo(0.005, 1e-6));

    expect(errors, hasLength(1));

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects live updates for unsupported components', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ComponentSpec('capacitor', 'C1', [1, 0], {'farads': 1e-6}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    engine.setValue('C1', 2e-6);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, hasLength(1));
    expect(
      errors.first.message,
      contains('Capacitor has no live-adjustable value'),
    );

    await subscription.cancel();
    engine.dispose();
  });

  test('rejects live updates for unknown component labels', () async {
    final engine = CircuitEngineHandle();

    await engine.start();
    await engine.ready;

    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) {
        errors.add(event);
      }
    });

    engine.loadCircuit(1, [
      ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
      ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
    ]);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    engine.setValue('UNKNOWN', 100.0);

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(errors, hasLength(1));
    expect(errors.first.message, contains('Unknown component label: UNKNOWN'));

    await subscription.cancel();
    engine.dispose();
  });

  group('Wall-clock paced mode', () {
    test('tracks real time and streams waveform samples', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;

      try {
        final loaded = await engine.loadCircuit(1, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ], dt: 1e-4);
        expect(loaded, isTrue);

        final snapshots = <SimulationSnapshot>[];
        final subscription = engine.events.listen((event) {
          if (event is SimulationSnapshot) snapshots.add(event);
        });

        engine.startSimulation(timeScale: 1.0);
        await Future<void>.delayed(const Duration(milliseconds: 700));
        engine.stopSimulation();
        await subscription.cancel();

        expect(snapshots, isNotEmpty);
        final last = snapshots.last;
        // Simulated time cannot run ahead of the wall clock at 1x, and a
        // trivial circuit must keep up with it.
        expect(last.simTime, lessThan(1.0));
        // Generous lower bound: `flutter test` runs files in parallel, so the
        // engine isolate can be starved on a busy laptop.
        expect(last.simTime, greaterThan(0.05));

        final samples = snapshots.expand((s) => s.samples).toList();
        expect(samples.length, greaterThan(snapshots.length));
        for (var i = 1; i < samples.length; i++) {
          expect(samples[i].t, greaterThan(samples[i - 1].t));
        }
        final withSamples = snapshots
            .where((s) => s.samples.isNotEmpty)
            .toList();
        expect(withSamples, isNotEmpty);
        expect(withSamples.last.sampleLabels, contains('R1'));
        expect(
          withSamples.last.samples.first.currents.length,
          withSamples.last.sampleLabels.length,
        );
      } finally {
        engine.dispose();
      }
    });

    test('rejects a non-positive timeScale', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;

      try {
        await engine.loadCircuit(1, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ]);
        final error = engine.events
            .where((e) => e is EngineErrorEvent)
            .cast<EngineErrorEvent>()
            .first
            .timeout(const Duration(seconds: 3));
        engine.startSimulation(timeScale: 0.0);
        expect((await error).message, contains('timeScale'));
      } finally {
        engine.dispose();
      }
    });
  });

  group('Simulation start validation', () {
    test('rejects starting without a loaded circuit', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      final errors = <EngineErrorEvent>[];
      final snapshots = <SimulationSnapshot>[];

      final subscription = engine.events.listen((event) {
        if (event is EngineErrorEvent) {
          errors.add(event);
        } else if (event is SimulationSnapshot) {
          snapshots.add(event);
        }
      });

      engine.startSimulation();

      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(errors, hasLength(1));
      expect(
        errors.first.message,
        contains('Cannot start simulation: no circuit is loaded.'),
      );
      expect(snapshots, isEmpty);

      await subscription.cancel();
      engine.dispose();
    });

    test('rejects zero and negative stepsPerFrame', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      final errors = <EngineErrorEvent>[];

      final subscription = engine.events.listen((event) {
        if (event is EngineErrorEvent) {
          errors.add(event);
        }
      });

      engine.loadCircuit(1, [
        ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
        ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 200));

      engine.startSimulation(stepsPerFrame: 0);

      await Future<void>.delayed(const Duration(milliseconds: 100));

      engine.startSimulation(stepsPerFrame: -1);

      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(errors, hasLength(2));
      for (final error in errors) {
        expect(error.message, contains('stepsPerFrame must be at least 1.'));
      }

      final nextSnapshot = _nextSnapshotWhere(engine, (_) => true);

      engine.startSimulation();

      final snapshot = await nextSnapshot;
      expect(snapshot.nodeVoltages[0], closeTo(5.0, 1e-6));

      await subscription.cancel();
      engine.dispose();
    });
  });

  group('Simulation lifecycle', () {
    test(
      'failed replacement stops simulation but preserves the previous circuit',
      () async {
        final engine = CircuitEngineHandle();

        await engine.start();
        await engine.ready;

        final errors = <EngineErrorEvent>[];
        final snapshots = <SimulationSnapshot>[];

        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) {
            errors.add(event);
          }
          if (event is SimulationSnapshot) {
            snapshots.add(event);
          }
        });

        try {
          // Load and start the original circuit.
          engine.loadCircuit(1, [
            ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
            ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
          ]);

          final firstSnapshot = _nextSnapshotWhere(engine, (_) => true);

          engine.startSimulation(stepsPerFrame: 1);

          final first = await firstSnapshot.timeout(const Duration(seconds: 3));

          expect(first.nodeVoltages[0], closeTo(5.0, 1e-6));

          // Attempt to replace the running circuit with an invalid one:
          // a voltage-source loop (a floating node is cured by GMIN now).
          engine.loadCircuit(1, [
            ComponentSpec('voltageSource', 'V2', [1, 0], {'volts': 5.0}),
            ComponentSpec('voltageSource', 'V3', [1, 0], {'volts': 3.0}),
          ]);

          final loadError = await engine.events
              .where(
                (event) =>
                    event is EngineErrorEvent &&
                    event.message.startsWith('Failed to load circuit:'),
              )
              .first
              .timeout(const Duration(seconds: 3));

          expect(loadError, isA<EngineErrorEvent>());

          // Failed replacement must stop the previous simulation.
          final snapshotCountAfterFailure = snapshots.length;

          await Future<void>.delayed(const Duration(milliseconds: 100));

          expect(
            snapshots.length,
            snapshotCountAfterFailure,
            reason: 'The previous simulation should have stopped.',
          );

          // The original circuit must still be available.
          final recoverySnapshot = _nextSnapshotWhere(
            engine,
            (snapshot) => (snapshot.nodeVoltages[0] - 5.0).abs() < 1e-6,
          );

          engine.startSimulation(stepsPerFrame: 1);

          final recovered = await recoverySnapshot.timeout(
            const Duration(seconds: 3),
          );

          expect(recovered.nodeVoltages[0], closeTo(5.0, 1e-6));
          expect(recovered.simTime, greaterThan(0.0));
        } finally {
          await subscription.cancel();
          engine.dispose();
        }
      },
    );

    test(
      'inductor transient current persists across simulation frames',
      () async {
        final engine = CircuitEngineHandle();

        await engine.start();
        await engine.ready;

        try {
          const dt = 0.1;

          engine.loadCircuit(2, [
            ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 0.0}),
            ComponentSpec('resistor', 'R1', [1, 2], {'ohms': 1.0}),
            ComponentSpec(
              'inductor',
              'L1',
              [2, 0],
              {'henries': 1.0, 'initialCurrent': 0.0},
            ),
          ], dt: dt);

          // Establish zero initial current, then apply 5 V.
          engine.setValue('V1', 5.0);

          final thirdSnapshot = _nextSnapshotWhere(
            engine,
            (snapshot) => snapshot.simTime >= 3 * dt,
          );

          engine.startSimulation(stepsPerFrame: 1);

          final third = await thirdSnapshot.timeout(const Duration(seconds: 3));

          // Step 1 is backward Euler (first step after a start), steps 2-3
          // use the trapezoidal rule (SPICE default):
          //   BE:   I(1) = (5 + 10 * 0) / 11            = 0.454545 A
          //   trap: (R + 2L/dt) I(n) = 5 + (2L/dt) I(n-1) + vL(n-1)
          // I(2) = 0.887446 A
          // I(3) = 1.279118 A
          expect(third.componentCurrents['L1'], closeTo(1.279118, 1e-5));
        } finally {
          engine.dispose();
        }
      },
    );

    test('simulation time advances by the configured timestep', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      try {
        engine.loadCircuit(1, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ], dt: 0.001);

        final firstSnapshot = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.simTime >= 0.001,
        );

        engine.startSimulation(stepsPerFrame: 1);

        final first = await firstSnapshot.timeout(const Duration(seconds: 3));

        expect(first.simTime, closeTo(0.001, 1e-12));

        final laterSnapshot = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.simTime >= 0.002,
        );

        final later = await laterSnapshot.timeout(const Duration(seconds: 3));

        expect(later.simTime, closeTo(0.002, 1e-12));
      } finally {
        engine.dispose();
      }
    });

    test('loading a new circuit resets simulation time', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      try {
        engine.loadCircuit(1, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ], dt: 0.001);

        final firstSnapshot = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.simTime >= 0.003,
        );

        engine.startSimulation(stepsPerFrame: 1);
        final first = await firstSnapshot.timeout(const Duration(seconds: 3));

        expect(first.simTime, greaterThanOrEqualTo(0.003));

        // Loading a replacement circuit should reset time to zero.
        engine.loadCircuit(1, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 10.0}),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 2000.0}),
        ], dt: 0.002);

        final replacementSnapshot = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.nodeVoltages[0] > 9.9,
        );

        engine.startSimulation(stepsPerFrame: 1);

        final replacement = await replacementSnapshot.timeout(
          const Duration(seconds: 3),
        );

        expect(replacement.simTime, closeTo(0.002, 1e-12));
        expect(replacement.nodeVoltages[0], closeTo(10.0, 1e-6));
      } finally {
        engine.dispose();
      }
    });

    test(
      'capacitor transient state persists across simulation frames',
      () async {
        final engine = CircuitEngineHandle();

        await engine.start();
        await engine.ready;

        try {
          const dt = 0.1;

          engine.loadCircuit(2, [
            ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 0.0}),
            ComponentSpec('resistor', 'R1', [1, 2], {'ohms': 1.0}),
            ComponentSpec(
              'capacitor',
              'C1',
              [2, 0],
              {'farads': 1.0, 'initialVoltage': 0.0},
            ),
          ], dt: dt);

          // Change the source only after the capacitor's initial
          // operating point has been established.
          engine.setValue('V1', 5.0);

          final thirdSnapshot = _nextSnapshotWhere(
            engine,
            (snapshot) => snapshot.simTime >= 3 * dt,
          );

          engine.startSimulation(stepsPerFrame: 1);

          final third = await thirdSnapshot.timeout(const Duration(seconds: 3));

          // Step 1 is backward Euler, steps 2-3 use the trapezoidal rule:
          // V1 = 5 / 11 = 0.454545...   (i1 = 10 * V1 = 4.545455)
          // V2 = (5 + 20 * V1 + i1) / 21 = 0.887446...
          // V3 = (5 + 20 * V2 + i2) / 21 = 1.279118...  (i2 = 5 - V2)
          expect(third.nodeVoltages[1], closeTo(1.279118, 1e-5));
        } finally {
          engine.dispose();
        }
      },
    );

    test(
      'stops after transient failure and recovers after loading a valid circuit',
      () async {
        final engine = CircuitEngineHandle();

        await engine.start();
        await engine.ready;

        final snapshots = <SimulationSnapshot>[];
        final subscription = engine.events.listen((event) {
          if (event is SimulationSnapshot) {
            snapshots.add(event);
          }
        });

        try {
          // This circuit has a valid DC operating point.
          // Its capacitor conductance overflows during the transient step:
          // 100 F / 1e-308 seconds = Infinity.
          engine.loadCircuit(1, [
            ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
            ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
            ComponentSpec('capacitor', 'C1', [1, 0], {'farads': 100.0}),
          ], dt: 1e-308);

          final failureFuture = engine.events
              .where(
                (event) =>
                    event is EngineErrorEvent &&
                    event.message.startsWith('Simulation step failed:'),
              )
              .first;

          engine.startSimulation(stepsPerFrame: 1);

          final failure = await failureFuture.timeout(
            const Duration(seconds: 3),
          );

          expect(failure, isA<EngineErrorEvent>());
          expect(snapshots, isEmpty);

          // The failed simulation must remain stopped.
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(snapshots, isEmpty);

          // Load a valid circuit and verify that the engine can run again.
          engine.loadCircuit(1, [
            ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
            ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
          ]);

          final recoverySnapshot = _nextSnapshotWhere(
            engine,
            (snapshot) => (snapshot.nodeVoltages[0] - 5.0).abs() < 1e-6,
          );

          engine.startSimulation(stepsPerFrame: 1);

          final snapshot = await recoverySnapshot;
          expect(snapshot.nodeVoltages[0], closeTo(5.0, 1e-6));
        } finally {
          await subscription.cancel();
          engine.dispose();
        }
      },
    );

    test('start produces simulation snapshots', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      engine.loadCircuit(1, [
        ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
        ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 100));

      final nextSnapshot = _nextSnapshotWhere(engine, (_) => true);

      engine.startSimulation();

      final snapshot = await nextSnapshot;

      expect(snapshot.nodeVoltages[0], closeTo(5.0, 1e-6));

      engine.dispose();
    });

    test('stop prevents further snapshots and emits stopped event', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      engine.loadCircuit(1, [
        ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
        ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 100));

      final snapshots = <SimulationSnapshot>[];
      var stoppedEvents = 0;

      final subscription = engine.events.listen((event) {
        if (event is SimulationSnapshot) {
          snapshots.add(event);
        } else if (event is EngineStoppedEvent) {
          stoppedEvents++;
        }
      });

      engine.startSimulation();

      await Future<void>.delayed(const Duration(milliseconds: 100));

      engine.stopSimulation();

      await Future<void>.delayed(const Duration(milliseconds: 100));

      final countAfterStop = snapshots.length;

      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(countAfterStop, greaterThan(0));
      expect(snapshots.length, countAfterStop);
      expect(stoppedEvents, 1);

      await subscription.cancel();
      engine.dispose();
    });

    test('restart resumes snapshot production after stopping', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      engine.loadCircuit(1, [
        ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
        ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 100));

      final snapshots = <SimulationSnapshot>[];

      final subscription = engine.events.listen((event) {
        if (event is SimulationSnapshot) {
          snapshots.add(event);
        }
      });

      engine.startSimulation();

      await Future<void>.delayed(const Duration(milliseconds: 100));

      engine.stopSimulation();

      await Future<void>.delayed(const Duration(milliseconds: 100));

      final countAfterStop = snapshots.length;
      expect(countAfterStop, greaterThan(0));

      engine.startSimulation();

      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(snapshots.length, greaterThan(countAfterStop));

      await subscription.cancel();
      engine.dispose();
    });
  });

  group('Live updates during transient simulation', () {
    test(
      'live resistor updates affect transient simulation without resetting capacitor state',
      () async {
        final engine = CircuitEngineHandle();

        await engine.start();
        await engine.ready;

        final errors = <EngineErrorEvent>[];
        SimulationSnapshot? latestSnapshot;

        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) {
            errors.add(event);
          } else if (event is SimulationSnapshot) {
            latestSnapshot = event;
          }
        });

        engine.loadCircuit(2, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 0.0}),
          ComponentSpec('resistor', 'R1', [1, 2], {'ohms': 1.0}),
          ComponentSpec(
            'capacitor',
            'C1',
            [2, 0],
            {'farads': 1.0, 'initialVoltage': 0.0},
          ),
        ], dt: 0.1);

        await Future<void>.delayed(const Duration(milliseconds: 200));

        engine.setValue('V1', 5.0);
        engine.startSimulation(stepsPerFrame: 1);

        // Wait for the first transient snapshot.
        await _nextSnapshotWhere(engine, (s) => s.simTime >= 0.1);

        // Stop and wait until the engine confirms it has stopped.
        final stopped = engine.events
            .where((event) => event is EngineStoppedEvent)
            .first;

        engine.stopSimulation();
        await stopped;

        final beforeUpdate = latestSnapshot!;
        final previousVoltage = beforeUpdate.nodeVoltages[1];

        // Update resistance, then restart. FIFO command ordering ensures
        // the update is applied before the simulation starts again.
        engine.setValue('R1', 2.0);
        engine.startSimulation(stepsPerFrame: 1);

        final after = await _nextSnapshotWhere(
          engine,
          (s) => s.simTime > beforeUpdate.simTime,
        );

        // The capacitor keeps its trapezoidal history (voltage AND current)
        // across the stop/restart, so the next step is trapezoidal:
        //   (1/R + 2C/dt) V = 5/R + (2C/dt) V_prev + i_prev,  R = 2, C/dt = 10
        // i_prev is the capacitor current after step 1 = (5 - V_prev) / 1.
        final previousCurrent = (5.0 - previousVoltage) / 1.0;
        final expectedVoltage =
            (5.0 / 2.0 + 20.0 * previousVoltage + previousCurrent) /
            (20.0 + 0.5);

        expect(after.nodeVoltages[1], closeTo(expectedVoltage, 1e-6));

        expect(errors, isEmpty);

        await subscription.cancel();
        engine.dispose();
      },
    );
    // Insert the test here.
  });

  test('Zener current extraction matches its piecewise device law', () async {
    final engine = CircuitEngineHandle();
    await engine.start();
    await engine.ready;

    try {
      final loaded = await engine.loadCircuit(1, [
        ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 0.5}),
        ComponentSpec('zener', 'Z1', [1, 0], {'breakdownVoltage': 5.1}),
      ]);
      expect(loaded, isTrue);

      final nextSnapshot = _nextSnapshotWhere(
        engine,
        (snapshot) => snapshot.componentCurrents.containsKey('Z1'),
      );
      engine.startSimulation(stepsPerFrame: 1);
      final snapshot = await nextSnapshot;

      final zener = ZenerDiode(1, 0, breakdownVoltage: 5.1);
      final expected = zener.calculateCurrent(Solution([0.5], {}));
      expect(snapshot.componentCurrents['Z1'], closeTo(expected, 1e-13));
    } finally {
      engine.dispose();
    }
  });

  group('Potentiometer tests', () {
    test('factory loads and simulates a potentiometer correctly', () async {
      final engine = CircuitEngineHandle();

      await engine.start();
      await engine.ready;

      try {
        final nextSnapshot = _nextSnapshotWhere(engine, (_) => true);

        engine.loadCircuit(2, [
          ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 10.0}),
          ComponentSpec(
            'potentiometer',
            'P1',
            [1, 2, 0],
            {'ohms': 1000.0, 'position': 0.25},
          ),
        ]);

        engine.startSimulation(stepsPerFrame: 1);

        final snapshot = await nextSnapshot;

        expect(snapshot.nodeVoltages[0], closeTo(10.0, 1e-6));
        expect(snapshot.nodeVoltages[1], closeTo(7.5, 1e-6));

        expect(snapshot.componentCurrents['P1'], closeTo(0.01, 1e-6));

        final terminalCurrents =
            snapshot.terminalCurrents['P1']!.terminalCurrents;

        expect(terminalCurrents, hasLength(3));
        expect(terminalCurrents[0], closeTo(0.01, 1e-6));
        expect(terminalCurrents[1], closeTo(0.0, 1e-6));
        expect(terminalCurrents[2], closeTo(-0.01, 1e-6));
      } finally {
        engine.dispose();
      }
    });

    test('factory rejects incorrect terminal count', () async {
      final twoTerminalSpec = ComponentSpec(
        'potentiometer',
        'P1',
        [1, 2],
        {'ohms': 1000.0, 'position': 0.5},
      );

      final fourTerminalSpec = ComponentSpec(
        'potentiometer',
        'P1',
        [1, 2, 3, 4],
        {'ohms': 1000.0, 'position': 0.5},
      );

      final twoTerminalError = await _getLoadError(
        twoTerminalSpec,
        nodeCount: 3,
      );

      final fourTerminalError = await _getLoadError(
        fourTerminalSpec,
        nodeCount: 4,
      );

      expect(twoTerminalError, contains('requires 3 nodes'));
      expect(fourTerminalError, contains('requires 3 nodes'));
    });

    test('factory rejects missing and invalid parameters', () async {
      final invalidSpecs = <ComponentSpec>[
        ComponentSpec('potentiometer', 'P1', [1, 2, 3], {'position': 0.5}),
        ComponentSpec('potentiometer', 'P1', [1, 2, 3], {'ohms': 1000.0}),
        for (final value in [0.0, -100.0, double.nan, double.infinity])
          ComponentSpec(
            'potentiometer',
            'P1',
            [1, 2, 3],
            {'ohms': value, 'position': 0.5},
          ),
        for (final value in [
          0.0,
          1.0,
          -0.1,
          1.1,
          double.nan,
          double.infinity,
          double.negativeInfinity,
        ])
          ComponentSpec(
            'potentiometer',
            'P1',
            [1, 2, 3],
            {'ohms': 1000.0, 'position': value},
          ),
      ];

      for (final spec in invalidSpecs) {
        final error = await _getLoadError(spec, nodeCount: 3);
        expect(error, isNotEmpty);
      }
    });
  });

  group('Remaining passive component isolate factory batch', () {
    test(
      'rejects incorrect terminal counts for the new passive components',
      () async {
        final cases = <ComponentSpec>[
          ComponentSpec(
            'variableResistor',
            'VR1',
            [1],
            {'maxOhms': 1000.0, 'position': 0.5},
          ),
          ComponentSpec(
            'ntc',
            'NTC1',
            [1],
            {'r0': 1000.0, 'beta': 3950.0, 'temperatureK': 298.15},
          ),
          ComponentSpec(
            'ptc',
            'PTC1',
            [1],
            {'r0': 1000.0, 'alpha': 0.004, 'temperatureK': 298.15},
          ),
          ComponentSpec(
            'ldr',
            'LDR1',
            [1],
            {'referenceOhms': 1000.0, 'lux': 10.0},
          ),
          ComponentSpec('varistor', 'MOV1', [1], {}),
          ComponentSpec(
            'crystal',
            'X1',
            [1],
            {
              'motionalResistance': 10.0,
              'motionalInductance': 1e-3,
              'motionalCapacitance': 1e-12,
            },
          ),
          ComponentSpec(
            'coupledInductors',
            'K1',
            [1, 0, 1],
            {'l1': 1e-3, 'l2': 1e-3, 'coupling': 0.9},
          ),
          ComponentSpec('transformer', 'T1', [1, 0, 1], {'turnsRatio': 2.0}),
        ];
        for (final spec in cases) {
          final error = await _getLoadError(spec, nodeCount: 2);
          expect(error, contains('requires'));
        }
      },
    );

    test('loads the new two-terminal passive component factories', () async {
      final valid = <ComponentSpec>[
        ComponentSpec(
          'variableResistor',
          'VR1',
          [1, 0],
          {'maxOhms': 1000.0, 'position': 0.5},
        ),
        ComponentSpec(
          'ntc',
          'NTC1',
          [1, 0],
          {'r0': 1000.0, 'beta': 3950.0, 'temperatureK': 298.15},
        ),
        ComponentSpec(
          'ptc',
          'PTC1',
          [1, 0],
          {'r0': 1000.0, 'alpha': 0.004, 'temperatureK': 298.15},
        ),
        ComponentSpec(
          'ldr',
          'LDR1',
          [1, 0],
          {'referenceOhms': 1000.0, 'lux': 10.0},
        ),
        ComponentSpec('varistor', 'MOV1', [1, 0], {}),
        ComponentSpec(
          'crystal',
          'X1',
          [1, 0],
          {
            'motionalResistance': 10.0,
            'motionalInductance': 1e-3,
            'motionalCapacitance': 1e-12,
          },
        ),
      ];
      for (final spec in valid) {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        final errors = <EngineErrorEvent>[];
        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) errors.add(event);
        });
        engine.loadCircuit(1, [
          spec,
          ComponentSpec('resistor', 'Rload', [1, 0], {'ohms': 1e6}),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(
          errors,
          isEmpty,
          reason:
              'Factory failed for ${spec.type}: ${errors.map((e) => e.message).join('; ')}',
        );
        await subscription.cancel();
        engine.dispose();
      }
    });

    test('loads coupled-inductor and transformer factories', () async {
      Future<List<String>> loadErrors(
        int nodeCount,
        List<ComponentSpec> specs,
      ) async {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        final errors = <EngineErrorEvent>[];
        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) errors.add(event);
        });
        engine.loadCircuit(nodeCount, specs);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await subscription.cancel();
        engine.dispose();
        return errors.map((e) => e.message).toList();
      }

      final coupledErrors = await loadErrors(2, [
        ComponentSpec(
          'coupledInductors',
          'K1',
          [1, 0, 2, 0],
          {'l1': 10e-3, 'l2': 40e-3, 'coupling': 0.9},
        ),
        ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ComponentSpec('resistor', 'R2', [2, 0], {'ohms': 1000.0}),
      ]);
      expect(coupledErrors, isEmpty);

      final transformerErrors = await loadErrors(2, [
        ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 10.0}),
        ComponentSpec('transformer', 'T1', [1, 0, 2, 0], {'turnsRatio': 2.0}),
        ComponentSpec('resistor', 'R1', [2, 0], {'ohms': 100.0}),
      ]);
      expect(transformerErrors, isEmpty);
    });
  });

  group('Independent source isolate factory batch', () {
    test('loads all waveform source types through ComponentSpec', () async {
      final cases = <ComponentSpec>[
        ComponentSpec(
          'acVoltageSource',
          'VAC',
          [1, 0],
          {'rmsVolts': 5.0, 'frequencyHz': 50.0},
        ),
        ComponentSpec(
          'acCurrentSource',
          'IAC',
          [1, 0],
          {'rmsAmps': 0.01, 'frequencyHz': 50.0},
        ),
        ComponentSpec(
          'pulseVoltageSource',
          'VPULSE',
          [1, 0],
          {
            'low': 0.0,
            'high': 5.0,
            'period': 0.01,
            'pulseWidth': 0.004,
            'riseTime': 0.001,
            'fallTime': 0.001,
          },
        ),
        ComponentSpec(
          'pulseCurrentSource',
          'IPULSE',
          [1, 0],
          {
            'low': 0.0,
            'high': 0.01,
            'period': 0.01,
            'pulseWidth': 0.004,
            'riseTime': 0.001,
            'fallTime': 0.001,
          },
        ),
        ComponentSpec(
          'squareWaveVoltageSource',
          'VSQ',
          [1, 0],
          {'amplitude': 5.0, 'frequencyHz': 50.0},
        ),
        ComponentSpec(
          'squareWaveCurrentSource',
          'ISQ',
          [1, 0],
          {'amplitude': 0.01, 'frequencyHz': 50.0},
        ),
        ComponentSpec(
          'triangleWaveSource',
          'VTRI',
          [1, 0],
          {'amplitude': 5.0, 'frequencyHz': 50.0},
        ),
        ComponentSpec(
          'sawtoothWaveSource',
          'VSAW',
          [1, 0],
          {'amplitude': 5.0, 'frequencyHz': 50.0},
        ),
        ComponentSpec(
          'sinusoidalVoltageSource',
          'VSIN',
          [1, 0],
          {'amplitude': 5.0, 'frequencyHz': 50.0},
        ),
        ComponentSpec(
          'sinusoidalCurrentSource',
          'ISIN',
          [1, 0],
          {'amplitude': 0.01, 'frequencyHz': 50.0},
        ),
      ];

      for (final spec in cases) {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        final errors = <EngineErrorEvent>[];
        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) errors.add(event);
        });
        engine.loadCircuit(1, [
          spec,
          ComponentSpec('resistor', 'RLOAD', [1, 0], {'ohms': 1000.0}),
        ]);
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(
          errors,
          isEmpty,
          reason:
              'Failed to load ${spec.type}: ${errors.map((e) => e.message)}',
        );
        await subscription.cancel();
        engine.dispose();
      }
    });

    test(
      'sinusoidal voltage source updates the simulation snapshot over time',
      () async {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        final errors = <EngineErrorEvent>[];
        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) errors.add(event);
        });
        engine.loadCircuit(1, [
          ComponentSpec(
            'sinusoidalVoltageSource',
            'VSIN',
            [1, 0],
            {'amplitude': 5.0, 'frequencyHz': 1.0},
          ),
          ComponentSpec('resistor', 'R1', [1, 0], {'ohms': 1000.0}),
        ], dt: 0.25);
        final snapshotFuture = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.simTime >= 0.25,
        );
        engine.startSimulation(stepsPerFrame: 1);
        final snapshot = await snapshotFuture;
        expect(snapshot.nodeVoltages[0], closeTo(5.0, 1e-6));
        expect(errors, isEmpty);
        await subscription.cancel();
        engine.dispose();
      },
    );
  });

  group('Diodes and semiconductor devices isolate factory batch', () {
    test('constructs all six new semiconductor component types', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      final errors = <EngineErrorEvent>[];
      final subscription = engine.events.listen((event) {
        if (event is EngineErrorEvent) errors.add(event);
      });
      engine.loadCircuit(8, [
        ComponentSpec('schottky', 'Dsch', [1, 0], {}),
        ComponentSpec(
          'photodiode',
          'Dphoto',
          [2, 0],
          {'Is': 1e-14, 'n': 1.0, 'photocurrent': 1e-6},
        ),
        ComponentSpec('tvs', 'DTVS', [3, 0], {'breakdownVoltage': 12.0}),
        ComponentSpec(
          'tunnel',
          'Dtun',
          [4, 0],
          {
            'peakCurrent': 0.005,
            'peakVoltage': 0.1,
            'valleyConductance': 0.001,
          },
        ),
        ComponentSpec('diac', 'DA', [5, 0], {'breakoverVoltage': 30.0}),
        ComponentSpec(
          'triac',
          'Qtriac',
          [6, 7, 8],
          {
            'onConductance': 10.0,
            'offConductance': 1e-8,
            'gateTriggerVoltage': 0.7,
          },
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        errors,
        isEmpty,
        reason: errors.isEmpty ? null : errors.first.message,
      );
      await subscription.cancel();
      engine.dispose();
    });

    test(
      'photodiode current is included in live terminal-current snapshots',
      () async {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        final errors = <EngineErrorEvent>[];
        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) errors.add(event);
        });
        engine.loadCircuit(1, [
          ComponentSpec('voltageSource', 'VBIAS', [1, 0], {'volts': 0.0}),
          ComponentSpec(
            'photodiode',
            'DPH',
            [1, 0],
            {'Is': 1e-14, 'n': 1.0, 'photocurrent': 2e-6},
          ),
        ]);
        final snapshotFuture = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.simTime > 0.0,
        );
        engine.startSimulation(stepsPerFrame: 1);
        final snapshot = await snapshotFuture;
        expect(snapshot.componentCurrents['DPH'], closeTo(-2e-6, 1e-9));
        expect(
          snapshot.terminalCurrents['DPH']!.terminalCurrents,
          hasLength(2),
        );
        expect(errors, isEmpty);
        await subscription.cancel();
        engine.dispose();
      },
    );

    test('rejects invalid new semiconductor parameters', () async {
      expect(
        await _getLoadError(
          ComponentSpec(
            'photodiode',
            'D1',
            [1, 0],
            {'Is': 1e-14, 'n': 1.0, 'photocurrent': -1e-6},
          ),
        ),
        contains('Photodiode photocurrent'),
      );
      expect(
        await _getLoadError(
          ComponentSpec('tvs', 'D1', [1, 0], {'breakdownVoltage': 0.0}),
        ),
        contains('breakdownVoltage'),
      );
      expect(
        await _getLoadError(
          ComponentSpec(
            'triac',
            'Q1',
            [1, 2, 3],
            {
              'onConductance': 0.0,
              'offConductance': 1e-8,
              'gateTriggerVoltage': 0.7,
            },
          ),
        ),
        contains('onConductance'),
      );
      expect(
        await _getLoadError(
          ComponentSpec(
            'triac',
            'Q1',
            [1, 2],
            {
              'onConductance': 10.0,
              'offConductance': 1e-8,
              'gateTriggerVoltage': 0.7,
            },
          ),
        ),
        contains('requires 3 nodes'),
      );
    });
  });

  group('Transistors isolate factory batch', () {
    test('constructs all six additional transistor component types', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      final errors = <EngineErrorEvent>[];
      final subscription = engine.events.listen((event) {
        if (event is EngineErrorEvent) errors.add(event);
      });

      final components = <ComponentSpec>[
        ComponentSpec(
          'jfet',
          'J1',
          [1, 2, 3],
          {'idss': 0.01, 'pinchOffVoltage': 2.0},
        ),
        ComponentSpec('igbt', 'QIGBT', [4, 5, 6], {'k': 0.001, 'vth': 2.0}),
        ComponentSpec(
          'phototransistor',
          'QPHOTO',
          [7, 8, 9],
          {'photocurrent': 0.0},
        ),
        ComponentSpec(
          'depletionMosfet',
          'MD',
          [10, 11, 12],
          {'k': 0.001, 'thresholdMagnitude': 2.0},
        ),
        ComponentSpec(
          'enhancementMosfet',
          'ME',
          [13, 14, 15],
          {'k': 0.001, 'thresholdMagnitude': 2.0},
        ),
        ComponentSpec(
          'jfet',
          'JP1',
          [16, 17, 18],
          {'idss': 0.01, 'pinchOffVoltage': 2.0, 'isPchannel': 1},
        ),
      ];
      for (var node = 1; node <= 18; node++) {
        components.add(
          ComponentSpec('resistor', 'R$node', [node, 0], {'ohms': 1e6}),
        );
      }
      engine.loadCircuit(18, components);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(
        errors,
        isEmpty,
        reason: errors.isEmpty ? null : errors.first.message,
      );
      await subscription.cancel();
      engine.dispose();
    });

    test('rejects invalid transistor parameters and terminal counts', () async {
      expect(
        await _getLoadError(
          ComponentSpec(
            'jfet',
            'J1',
            [1, 2, 3],
            {'idss': 0.0, 'pinchOffVoltage': 2.0},
          ),
        ),
        contains('idss'),
      );
      expect(
        await _getLoadError(
          ComponentSpec(
            'jfet',
            'J1',
            [1, 2, 3],
            {'idss': 0.01, 'pinchOffVoltage': -2.0},
          ),
        ),
        contains('pinchOffVoltage'),
      );
      expect(
        await _getLoadError(
          ComponentSpec('igbt', 'Q1', [1, 2, 3], {'k': 0.001, 'vth': 0.0}),
        ),
        contains('vth'),
      );
      expect(
        await _getLoadError(
          ComponentSpec(
            'phototransistor',
            'Q1',
            [1, 2, 3],
            {'photocurrent': -1e-6},
          ),
        ),
        contains('Phototransistor photocurrent'),
      );
      expect(
        await _getLoadError(
          ComponentSpec(
            'depletionMosfet',
            'MD',
            [1, 2, 3],
            {'k': 0.001, 'thresholdMagnitude': 0.0},
          ),
        ),
        contains('thresholdMagnitude'),
      );
      expect(
        await _getLoadError(
          ComponentSpec(
            'enhancementMosfet',
            'ME',
            [1, 2],
            {'k': 0.001, 'thresholdMagnitude': 2.0},
          ),
        ),
        contains('requires 3 nodes'),
      );
    });

    test(
      'phototransistor terminal currents appear in simulation snapshots',
      () async {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        final errors = <EngineErrorEvent>[];
        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) errors.add(event);
        });
        engine.loadCircuit(4, [
          ComponentSpec('voltageSource', 'VC', [1, 0], {'volts': 5.0}),
          ComponentSpec('voltageSource', 'VB', [2, 0], {'volts': 0.0}),
          ComponentSpec(
            'phototransistor',
            'QPHOTO',
            [1, 2, 0],
            {'photocurrent': 5e-6},
          ),
          ComponentSpec('voltageSource', 'VIC', [3, 0], {'volts': 5.0}),
          ComponentSpec('voltageSource', 'VIG', [4, 0], {'volts': 3.0}),
          ComponentSpec('igbt', 'QIGBT', [3, 4, 0], {'k': 0.001, 'vth': 1.0}),
        ]);
        final snapshotFuture = _nextSnapshotWhere(
          engine,
          (snapshot) => snapshot.simTime > 0.0,
        );
        engine.startSimulation(stepsPerFrame: 1);
        final snapshot = await snapshotFuture;
        final terminals = snapshot.terminalCurrents['QPHOTO']!.terminalCurrents;
        expect(terminals, hasLength(3));
        expect(terminals[0], greaterThan(4.9e-6));
        expect(terminals.reduce((a, b) => a + b), closeTo(0.0, 1e-12));
        final igbtTerminals =
            snapshot.terminalCurrents['QIGBT']!.terminalCurrents;
        expect(igbtTerminals, hasLength(3));
        expect(igbtTerminals[0], closeTo(0.002, 1e-9));
        expect(igbtTerminals.reduce((a, b) => a + b), closeTo(0.0, 1e-12));
        expect(
          errors,
          isEmpty,
          reason: errors.isEmpty ? null : errors.first.message,
        );
        await subscription.cancel();
        engine.dispose();
      },
    );
  });

  group('Operational amplifier isolate factory batch', () {
    test(
      'constructs all eight operational amplifier component types',
      () async {
        final engine = CircuitEngineHandle();
        await engine.start();
        await engine.ready;
        final errors = <EngineErrorEvent>[];
        final subscription = engine.events.listen((event) {
          if (event is EngineErrorEvent) errors.add(event);
        });

        final specs = <ComponentSpec>[];
        final types = [
          'idealOpAmp',
          'nonIdealOpAmp',
          'lm741',
          'lm358',
          'tl081',
          'railToRailOpAmp',
          'comparator',
          'schmittTrigger',
        ];
        for (var i = 0; i < types.length; i++) {
          final base = i * 3;
          specs.add(
            ComponentSpec(
              'voltageSource',
              'VIN$i',
              [base + 1, 0],
              {'volts': 0.001},
            ),
          );
          specs.add(
            ComponentSpec(
              'resistor',
              'RIN$i',
              [base + 2, 0],
              {'ohms': 100000.0},
            ),
          );
          specs.add(
            ComponentSpec(
              'resistor',
              'ROUT$i',
              [base + 3, 0],
              {'ohms': 10000.0},
            ),
          );
          specs.add(
            ComponentSpec(types[i], 'U$i', [base + 1, base + 2, base + 3], {}),
          );
        }

        engine.loadCircuit(24, specs);
        await Future<void>.delayed(const Duration(milliseconds: 250));
        expect(
          errors,
          isEmpty,
          reason: errors.map((e) => e.message).join('\n'),
        );

        await subscription.cancel();
        engine.dispose();
      },
    );

    test('factory rejects invalid op-amp node counts and parameters', () async {
      final invalidSpecs = <ComponentSpec>[
        ComponentSpec('idealOpAmp', 'U1', [1, 2], {}),
        ComponentSpec('nonIdealOpAmp', 'U1', [1, 2, 3], {'openLoopGain': 0.0}),
        ComponentSpec(
          'lm741',
          'U1',
          [1, 2, 3],
          {'inputResistance': double.infinity},
        ),
        ComponentSpec(
          'lm358',
          'U1',
          [1, 2, 3],
          {'outputLow': 5.0, 'outputHigh': 5.0},
        ),
        ComponentSpec('tl081', 'U1', [1, 2, 3], {'outputResistance': 0.0}),
        ComponentSpec(
          'railToRailOpAmp',
          'U1',
          [1, 2, 3],
          {'offsetVoltage': double.nan},
        ),
        ComponentSpec(
          'comparator',
          'U1',
          [1, 2, 3],
          {'outputHigh': double.infinity},
        ),
        ComponentSpec(
          'schmittTrigger',
          'U1',
          [1, 2, 3],
          {'lowerThreshold': 0.2, 'upperThreshold': 0.1},
        ),
      ];

      for (final spec in invalidSpecs) {
        final error = await _getLoadError(spec, nodeCount: 3);
        expect(
          error,
          isNotEmpty,
          reason: 'Expected ${spec.type} to be rejected',
        );
      }
    });

    test('op-amp snapshots expose three terminal currents', () async {
      final engine = CircuitEngineHandle();
      await engine.start();
      await engine.ready;
      final errors = <EngineErrorEvent>[];
      final subscription = engine.events.listen((event) {
        if (event is EngineErrorEvent) errors.add(event);
      });

      // Nodes 1, 2, and 3 are all used by this circuit.
      final loaded = await engine.loadCircuit(3, [
        ComponentSpec('voltageSource', 'VIN', [1, 0], {'volts': 1.0}),
        ComponentSpec('resistor', 'RIN', [2, 0], {'ohms': 10000.0}),
        ComponentSpec('resistor', 'RLOAD', [3, 0], {'ohms': 1000.0}),
        ComponentSpec('idealOpAmp', 'U1', [1, 2, 3], {}),
      ]);
      expect(loaded, isTrue);
      final nextSnapshot = _nextSnapshotWhere(engine, (_) => true);
      engine.startSimulation(stepsPerFrame: 1);
      final snapshot = await nextSnapshot;
      expect(errors, isEmpty, reason: errors.map((e) => e.message).join('\n'));
      final currents = snapshot.terminalCurrents['U1']!.terminalCurrents;
      expect(currents, hasLength(3));
      expect(currents.every((value) => value.isFinite), isTrue);
      expect(currents[2], lessThan(0.0));

      await subscription.cancel();
      engine.dispose();
    });
  });
}
