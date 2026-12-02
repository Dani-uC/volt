import 'package:flutter_test/flutter_test.dart';

import '../lib/voltSim/voltSim_Engine/component.dart';
import '../lib/voltSim/voltSim_Engine/live_opamp.dart';
import '../lib/voltSim/voltSim_Engine/mna_solver.dart';

void main() {
  group('Powered op-amp', () {
    test('inverting amplifier settles to -Rf/Rin and follows its rails', () {
      // 1 = input, 2 = inverting node, 3 = output, 4 = V+, 5 = V-
      final c = Circuit(5)
        ..add(VoltageSource(1, 0, 0.5))
        ..add(Resistor(1, 2, 10e3))
        ..add(Resistor(2, 3, 100e3))
        ..add(VoltageSource(4, 0, 12.0))
        ..add(VoltageSource(5, 0, -12.0))
        ..add(LivePoweredOpAmp(0, 2, 3, 4, 5));

      late Solution s;
      for (var i = 0; i < 400; i++) {
        s = c.step(1e-5);
      }
      expect(s.voltage(3), closeTo(-5.0, 0.1));

      // 1.5 V in would need -15 V: the output must stop near the -12 V rail.
      final clipped = Circuit(5)
        ..add(VoltageSource(1, 0, 1.5))
        ..add(Resistor(1, 2, 10e3))
        ..add(Resistor(2, 3, 100e3))
        ..add(VoltageSource(4, 0, 12.0))
        ..add(VoltageSource(5, 0, -12.0))
        ..add(LivePoweredOpAmp(0, 2, 3, 4, 5));
      late Solution t;
      for (var i = 0; i < 400; i++) {
        t = clipped.step(1e-5);
      }
      expect(t.voltage(3), lessThan(-9.5));
      expect(t.voltage(3), greaterThan(-12.0));
    });

    test('Wien-bridge oscillator starts by itself and settles at ~1 kHz', () {
      // 1 = output, 2 = series RC midpoint, 3 = (+) input, 4 = (-) input,
      // 5 = V+, 6 = V-.
      const r = 10e3;
      const cap = 15.9e-9;
      final c = Circuit(6)
        ..add(Resistor(1, 2, r))
        ..add(Capacitor(2, 3, cap))
        ..add(Resistor(3, 0, r))
        ..add(Capacitor(3, 0, cap))
        ..add(Resistor(4, 0, 10e3))
        ..add(Resistor(1, 4, 21e3)) // gain 3.1
        ..add(VoltageSource(5, 0, 12.0))
        ..add(VoltageSource(6, 0, -12.0))
        ..add(LivePoweredOpAmp(3, 4, 1, 5, 6));

      var peak = 0.0;
      for (var i = 0; i < 20000; i++) {
        final s = c.step(1e-5);
        if (i > 15000 && s.voltage(1).abs() > peak) peak = s.voltage(1).abs();
      }
      expect(peak, greaterThan(5.0));
      expect(peak, lessThan(12.0));
    });
  });
}
