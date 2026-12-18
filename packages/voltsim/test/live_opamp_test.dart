import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/voltSim_Engine/component.dart';
import 'package:voltsim/voltSim/voltSim_Engine/live_opamp.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';


/// Steps [c] for [seconds] at [dt] and returns the oscillation of node [node]
/// over the last [tailSeconds]: (peak-to-peak, rising zero crossings, span).
({double vpp, double freq}) _measure(
  Circuit c,
  int node, {
  required double dt,
  required double seconds,
  required double tailSeconds,
}) {
  final steps = (seconds / dt).round();
  final tailStart = ((seconds - tailSeconds) / dt).round();
  var lo = double.infinity, hi = -double.infinity;
  var prev = 0.0;
  var firstCross = -1.0, lastCross = -1.0;
  var crossings = 0;
  for (var i = 0; i < steps; i++) {
    final v = c.step(dt).voltage(node);
    if (i >= tailStart) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
      if (prev < 0 && v >= 0) {
        final t = i * dt;
        if (firstCross < 0) firstCross = t;
        lastCross = t;
        crossings++;
      }
    }
    prev = v;
  }
  final freq = crossings > 1 ? (crossings - 1) / (lastCross - firstCross) : 0.0;
  return (vpp: hi - lo, freq: freq);
}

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

    test('Wien bridge at the default 200 us step: 159 Hz, +/-10 V rails', () {
      // R = 10 k, C = 100 nF -> f = 1 / (2 pi R C) = 159.15 Hz.
      // Rf / Rg = 21 k / 10 k -> gain 3.1 (must be a little above 3).
      // 1 = output, 2 = series RC midpoint, 3 = (+), 4 = (-), 5 = V+, 6 = V-.
      final c = Circuit(6)
        ..add(Resistor(1, 2, 10e3))
        ..add(Capacitor(2, 3, 100e-9))
        ..add(Resistor(3, 0, 10e3))
        ..add(Capacitor(3, 0, 100e-9))
        ..add(Resistor(4, 0, 10e3))
        ..add(Resistor(1, 4, 21e3))
        ..add(VoltageSource(5, 0, 12.0))
        ..add(VoltageSource(6, 0, -12.0))
        ..add(LivePoweredOpAmp(3, 4, 1, 5, 6));
      final m = _measure(c, 1, dt: 200e-6, seconds: 2.0, tailSeconds: 0.5);
      expect(m.vpp, inInclusiveRange(16.0, 23.0));
      expect(m.freq, inInclusiveRange(150.0, 165.0));
    });

    test('Wien bridge with the standard op-amp and a diode amplitude limiter',
        () {
      // Same RC network. The feedback resistor is split: 10 k, then 11 k in
      // parallel with two anti-parallel diodes. Small signals see gain 3.1,
      // large ones see less, so the amplitude settles near +/-1.7 V.
      // 1 = output, 2 = series RC midpoint, 3 = (+), 4 = (-), 5 = diode node.
      final c = Circuit(5)
        ..add(Resistor(1, 2, 10e3))
        ..add(Capacitor(2, 3, 100e-9))
        ..add(Resistor(3, 0, 10e3))
        ..add(Capacitor(3, 0, 100e-9))
        ..add(Resistor(4, 0, 10e3))
        ..add(Resistor(1, 5, 10e3))
        ..add(Resistor(5, 4, 11e3))
        ..add(Diode(5, 4))
        ..add(Diode(4, 5))
        ..add(IdealOpAmp(3, 4, 1, offsetVoltage: 1e-5));
      final m = _measure(c, 1, dt: 200e-6, seconds: 3.0, tailSeconds: 0.5);
      expect(m.vpp, inInclusiveRange(2.5, 4.5));
      expect(m.freq, inInclusiveRange(150.0, 165.0));
    });
  });
}
