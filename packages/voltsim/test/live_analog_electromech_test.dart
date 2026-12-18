import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/voltSim_Engine/component.dart';
import 'package:voltsim/voltSim/voltSim_Engine/live_analog.dart';
import 'package:voltsim/voltSim/voltSim_Engine/live_electromech.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

void main() {
  test('555 with one R and one C free-runs near 1/(1.386 RC)', () {
    // 1 = VCC, 2 = trigger/threshold, 3 = output
    final c = Circuit(3)
      ..add(VoltageSource(1, 0, 5.0))
      ..add(Resistor(3, 2, 10e3))
      ..add(Capacitor(2, 0, 100e-9))
      ;
    buildLiveAnalog(c, 'timer555', [1, 0, 2, 2, 3], {'supplyVoltage': 5.0});
    var edges = 0;
    var high = false;
    const dt = 1e-6;
    for (var i = 0; i < 20000; i++) {
      final s = c.step(dt);
      final h = s.voltage(3) > 2.5;
      if (h && !high) edges++;
      high = h;
    }
    // 20 ms / ~1.39 ms ≈ 14 cycles
    expect(edges, inInclusiveRange(10, 18));
  });

  test('relay contacts close once the coil is energised', () {
    // 1 = coil supply, 2 = contact supply, 3 = load node
    final c = Circuit(3)
      ..add(VoltageSource(1, 0, 12.0))
      ..add(VoltageSource(2, 0, 5.0))
      ..add(Resistor(3, 0, 1e3))
      ;
    buildLiveElectromech(c, 'relay', [1, 0, 2, 3], {});
    late Solution s;
    for (var i = 0; i < 4000; i++) {
      s = c.step(1e-5);
    }
    expect(s.voltage(3), greaterThan(4.5));
  });
}
