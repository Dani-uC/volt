import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/digitalSim/engine/digital_build.dart';
import 'package:voltsim/digitalSim/engine/logic.dart';
import 'package:voltsim/voltSim/voltSim_Engine/component.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mixed_signal.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

void main() {
  test('digital output drives an analog node through 50 ohms', () {
    // K1 (constant 1) on digital net 0, bridged to analog node 1, which has
    // a 950 ohm load to ground: 5 V * 950 / (950 + 50) = 4.75 V.
    final host = MixedSignalHost(
      const MixedSetup(
        digitalNetCount: 1,
        digital: [DigitalSpec('dgConst1', 'K1', [0])],
        bridges: [BridgeSpec(node: 1, digitalNet: 0, drives: true)],
      ),
    );
    final circuit = Circuit(1);
    circuit.addResistor(1, 0, 950);
    for (final b in host.buildBridges()) {
      circuit.add(b);
    }
    host.digital.start();

    Solution s = circuit.step(1e-5);
    for (var i = 0; i < 5; i++) {
      s = circuit.step(1e-5);
    }
    expect(s.voltage(1), closeTo(4.75, 0.02));
  });

  test('analog voltage reads as a logic level with hysteresis', () {
    final host = MixedSignalHost(
      const MixedSetup(
        digitalNetCount: 1,
        digital: [],
        bridges: [BridgeSpec(node: 1, digitalNet: 0, drives: false)],
      ),
    );
    final source = VoltageSource(1, 0, 5.0);
    final circuit = Circuit(1);
    circuit.add(source);
    for (final b in host.buildBridges()) {
      circuit.add(b);
    }
    host.digital.start();

    for (var i = 0; i < 4; i++) {
      circuit.step(1e-5);
    }
    expect(host.digital.netValue(0), Logic.one);

    // 2.5 V is between the thresholds (1.5 V and 3.5 V): stays high.
    source.voltage = 2.5;
    for (var i = 0; i < 4; i++) {
      circuit.step(1e-5);
    }
    expect(host.digital.netValue(0), Logic.one);

    // Below 1.5 V: goes low.
    source.voltage = 1.0;
    for (var i = 0; i < 4; i++) {
      circuit.step(1e-5);
    }
    expect(host.digital.netValue(0), Logic.zero);
  });
}
