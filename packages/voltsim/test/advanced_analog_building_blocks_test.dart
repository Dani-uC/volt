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
  group('Category 9: advanced analog building blocks', () {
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
            type: 'timer555',
            nodes: [1, 0, 2, 3, 4],
            count: 4,
            params: {'supplyVoltage': 5.0, 'outputVoltage': 5.0},
          ),
          (
            type: 'voltageRegulator',
            nodes: [1, 2, 0],
            count: 2,
            params: {'outputVoltage': 5.0},
          ),
          (
            type: 'adjustableVoltageRegulator',
            nodes: [1, 2, 0],
            count: 2,
            params: {'outputVoltage': 3.3},
          ),
          (
            type: 'differentialAmplifier',
            nodes: [1, 2, 3],
            count: 3,
            params: {'openLoopGain': 100.0},
          ),
          (
            type: 'instrumentationAmplifier',
            nodes: [1, 2, 3],
            count: 3,
            params: {'gain': 50.0},
          ),
          (
            type: 'currentMirror',
            nodes: [1, 2, 0],
            count: 2,
            params: {'referenceResistance': 1000.0},
          ),
          (
            type: 'voltageReference',
            nodes: [1, 0],
            count: 1,
            params: {'referenceVoltage': 2.5},
          ),
          (
            type: 'oscillator',
            nodes: [1, 0],
            count: 1,
            params: {'amplitude': 2.5, 'frequencyHz': 1000.0},
          ),
          (
            type: 'activeLowPassFilter',
            nodes: [1, 2, 0],
            count: 2,
            params: {'resistance': 1000.0},
          ),
          (
            type: 'activeHighPassFilter',
            nodes: [1, 2, 0],
            count: 2,
            params: {'loadResistance': 10000.0},
          ),
          (
            type: 'bandPassFilter',
            nodes: [1, 2, 0],
            count: 2,
            params: {'inputResistance': 1000.0},
          ),
          (
            type: 'bandStopFilter',
            nodes: [1, 2, 0],
            count: 2,
            params: {'bridgeResistance': 100.0},
          ),
          (
            type: 'integrator',
            nodes: [1, 2, 0],
            count: 2,
            params: {'inputResistance': 10000.0},
          ),
          (
            type: 'differentiator',
            nodes: [1, 2, 0],
            count: 2,
            params: {'feedbackResistance': 10000.0},
          ),
          (
            type: 'rectifier',
            nodes: [1, 0],
            count: 1,
            params: {'forwardBiased': true},
          ),
          (
            type: 'clipper',
            nodes: [1, 0],
            count: 1,
            params: {'clampVoltage': 0.7},
          ),
          (
            type: 'clamper',
            nodes: [1, 0],
            count: 1,
            params: {'clampVoltage': 1.0},
          ),
          (
            type: 'peakDetector',
            nodes: [1, 0],
            count: 1,
            params: {'heldVoltage': 2.0},
          ),
          (
            type: 'sampleAndHold',
            nodes: [1, 2, 0],
            count: 2,
            params: {'heldVoltage': 1.25},
          ),
          (
            type: 'chargePump',
            nodes: [1, 0],
            count: 1,
            params: {'outputVoltage': 5.0},
          ),
          (
            type: 'phaseLockedLoop',
            nodes: [1, 0, 2, 0],
            count: 2,
            params: {'phaseDetectorGain': 0.001},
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

  test('rejects a non-positive regulator output resistance', () async {
    final errors = await _loadErrors(
      ComponentSpec(
        'voltageRegulator',
        'U1',
        [1, 2, 0],
        {'outputVoltage': 5.0, 'outputResistance': 0.0},
      ),
      2,
    );
    expect(errors, isNotEmpty);
    expect(errors.join(' '), contains('outputResistance'));
  });

  test('rejects a non-positive oscillator frequency', () async {
    final errors = await _loadErrors(
      ComponentSpec('oscillator', 'X1', [1, 0], {'frequencyHz': 0.0}),
      1,
    );
    expect(errors, isNotEmpty);
    expect(errors.join(' '), contains('frequencyHz must be positive'));
  });

  test('rejects a negative PLL phase detector gain', () async {
    final errors = await _loadErrors(
      ComponentSpec(
        'phaseLockedLoop',
        'U1',
        [1, 0, 2, 0],
        {'phaseDetectorGain': -0.1},
      ),
      2,
    );
    expect(errors, isNotEmpty);
    expect(errors.join(' '), contains('must be non-negative'));
  });

  test('regulator equivalent supplies a load and reports current', () async {
    final engine = CircuitEngineHandle();
    await engine.start();
    await engine.ready;
    final errors = <EngineErrorEvent>[];
    final subscription = engine.events.listen((event) {
      if (event is EngineErrorEvent) errors.add(event);
    });
    engine.loadCircuit(2, [
      ComponentSpec(
        'voltageRegulator',
        'U1',
        [1, 2, 0],
        {'outputVoltage': 5.0, 'outputResistance': 0.1},
      ),
      // The live regulator needs a real input supply above its dropout.
      ComponentSpec('voltageSource', 'VIN', [1, 0], {'volts': 9.0}),
      ComponentSpec('resistor', 'RLOAD', [2, 0], {'ohms': 1000.0}),
    ]);
    final snapshotFuture = engine.events
        .where((event) => event is SimulationSnapshot)
        .cast<SimulationSnapshot>()
        .first
        .timeout(const Duration(seconds: 3));
    engine.startSimulation(stepsPerFrame: 1);
    final snapshot = await snapshotFuture;
    expect(errors, isEmpty, reason: errors.join('\n'));
    expect(snapshot.nodeVoltages[1], closeTo(5.0 * 1000.0 / 1000.1, 1e-4));
    expect(snapshot.terminalCurrents['U1']!.terminalCurrents, hasLength(3));
    expect(
      snapshot.terminalCurrents['U1']!.terminalCurrents[1],
      closeTo(-snapshot.nodeVoltages[1] / 1000.0, 1e-4),
    );
    await subscription.cancel();
    engine.dispose();
  });
}
