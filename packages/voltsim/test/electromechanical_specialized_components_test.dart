import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/voltSim_Engine/circuit_isolate.dart';

Future<List<String>> _loadErrors(ComponentSpec spec, int nodeCount) async {
  final engine = CircuitEngineHandle();
  await engine.start();
  await engine.ready;
  final errors = <EngineErrorEvent>[];
  final subscription = engine.events.listen((event) {
    if (event is EngineErrorEvent) errors.add(event);
  });
  engine.loadCircuit(nodeCount, [spec]);
  await Future<void>.delayed(const Duration(milliseconds: 250));
  await subscription.cancel();
  engine.dispose();
  return errors.map((event) => event.message).toList();
}

void main() {
  group('Category 7: electromechanical and magnetic models', () {
    final cases =
        <
          ({
            String type,
            List<int> nodes,
            int count,
            Map<String, dynamic> params,
          })
        >[
          (
            type: 'relay',
            nodes: [1, 0, 2, 0],
            count: 2,
            params: {'closed': true},
          ),
          (
            type: 'electromagneticCoil',
            nodes: [1, 0],
            count: 1,
            params: {'windingResistance': 18.0},
          ),
          (
            type: 'solenoid',
            nodes: [1, 0],
            count: 1,
            params: {'windingResistance': 24.0},
          ),
          (
            type: 'dcMotor',
            nodes: [1, 0],
            count: 1,
            params: {'armatureResistance': 2.0, 'backEmfVolts': 3.0},
          ),
          (
            type: 'acMotor',
            nodes: [1, 0],
            count: 1,
            params: {'equivalentResistance': 30.0},
          ),
          (
            type: 'generator',
            nodes: [1, 0],
            count: 1,
            params: {'generatedVoltage': 12.0, 'internalResistance': 1.0},
          ),
          (
            type: 'magneticCore',
            nodes: [1, 0],
            count: 1,
            params: {'equivalentResistance': 80.0},
          ),
          (
            type: 'saturableReactor',
            nodes: [1, 0],
            count: 1,
            params: {'equivalentResistance': 90.0},
          ),
          (
            type: 'electromagneticActuator',
            nodes: [1, 0],
            count: 1,
            params: {'windingResistance': 16.0},
          ),
        ];

    for (final item in cases) {
      test('factory loads ${item.type}', () async {
        final errors = await _loadErrors(
          ComponentSpec(item.type, 'X1', item.nodes, item.params),
          item.count,
        );
        expect(errors, isEmpty, reason: errors.join('\n'));
      });
    }
  });

  group('Category 8: specialized analog models', () {
    final cases =
        <
          ({
            String type,
            List<int> nodes,
            int count,
            Map<String, dynamic> params,
          })
        >[
          (
            type: 'spstSwitch',
            nodes: [1, 0],
            count: 1,
            params: {'closed': true},
          ),
          (
            type: 'spdtSwitch',
            nodes: [1, 0, 2],
            count: 2,
            params: {'position': 1},
          ),
          (
            type: 'dpdtSwitch',
            nodes: [1, 0, 2, 3, 0, 0],
            count: 3,
            params: {'position': 0},
          ),
          (
            type: 'analogSwitch',
            nodes: [1, 0, 2],
            count: 2,
            params: {'closed': true},
          ),
          (
            type: 'voltageControlledSwitch',
            nodes: [1, 0, 2],
            count: 2,
            params: {'closed': true},
          ),
          (
            type: 'currentControlledSwitch',
            nodes: [1, 0, 2],
            count: 2,
            params: {'closed': false},
          ),
          (type: 'fuse', nodes: [1, 0], count: 1, params: {'blown': false}),
          (
            type: 'circuitBreaker',
            nodes: [1, 0],
            count: 1,
            params: {'closed': true},
          ),
          (
            type: 'battery',
            nodes: [1, 0],
            count: 1,
            params: {'voltage': 9.0, 'internalResistance': 0.4},
          ),
          (
            type: 'photovoltaic',
            nodes: [1, 0],
            count: 1,
            params: {'photocurrent': 0.025, 'shuntResistance': 1200.0},
          ),
          (
            type: 'electrochemicalCell',
            nodes: [1, 0],
            count: 1,
            params: {'openCircuitVoltage': 1.5, 'internalResistance': 0.2},
          ),
        ];

    for (final item in cases) {
      test('factory loads ${item.type}', () async {
        final errors = await _loadErrors(
          ComponentSpec(item.type, 'X1', item.nodes, item.params),
          item.count,
        );
        expect(errors, isEmpty, reason: errors.join('\n'));
      });
    }
  });

  test('rejects non-positive switch resistance', () async {
    final errors = await _loadErrors(
      ComponentSpec(
        'spstSwitch',
        'S1',
        [1, 0],
        {'closed': true, 'onResistance': 0.0},
      ),
      1,
    );
    expect(errors, isNotEmpty);
    expect(errors.join(' '), contains('Switch resistances must be positive'));
  });

  test('rejects an invalid multi-throw switch position', () async {
    final errors = await _loadErrors(
      ComponentSpec('spdtSwitch', 'S1', [1, 0, 2], {'position': 2}),
      2,
    );
    expect(errors, isNotEmpty);
    expect(errors.join(' '), contains('position must be 0 or 1'));
  });

  test(
    'battery Norton equivalent solves and reports terminal current',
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
          'battery',
          'BAT1',
          [1, 0],
          {'voltage': 9.0, 'internalResistance': 1.0},
        ),
        ComponentSpec('resistor', 'LOAD', [1, 0], {'ohms': 9.0}),
      ]);
      final snapshotFuture = engine.events
          .where((event) => event is SimulationSnapshot)
          .cast<SimulationSnapshot>()
          .first
          .timeout(const Duration(seconds: 3));
      engine.startSimulation(stepsPerFrame: 1);
      final snapshot = await snapshotFuture;
      expect(errors, isEmpty, reason: errors.join('\n'));
      // The live battery adds its 0.1 ohm polarization resistance in series
      // with the 1 ohm internal resistance: 9 * 9 / (9 + 1.1).
      expect(snapshot.nodeVoltages[0], closeTo(9.0 * 9.0 / 10.1, 1e-3));
      expect(snapshot.terminalCurrents['BAT1']!.terminalCurrents, hasLength(2));
      expect(snapshot.componentCurrents['BAT1'], closeTo(-9.0 / 10.1, 1e-3));
      await subscription.cancel();
      engine.dispose();
    },
  );
}
