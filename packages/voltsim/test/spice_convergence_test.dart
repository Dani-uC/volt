import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/voltSim_Engine/component.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// Regression tests for the SPICE-style convergence aids: junction limiting,
/// gmin, gmin/source stepping and transient timestep cutting.
void main() {
  group('Stiff diode circuits (used to hit the 200-iteration cap)', () {
    test('100 V into a diode through 10 ohms', () {
      final c = Circuit(2)
        ..add(VoltageSource(1, 0, 100))
        ..add(Resistor(1, 2, 10))
        ..add(Diode(2, 0));
      final s = c.solveDC();
      expect(s.voltage(1), closeTo(100.0, 1e-6));
      expect(s.voltage(2), closeTo(0.89, 0.05));
    });

    test('1000 V into a diode through 100 ohms', () {
      final c = Circuit(2)
        ..add(VoltageSource(1, 0, 1000))
        ..add(Resistor(1, 2, 100))
        ..add(Diode(2, 0));
      final s = c.solveDC();
      expect(s.voltage(2), closeTo(0.89, 0.05));
    });

    test('blue LED string from 48 V with NPN driver', () {
      final c = Circuit(7)
        ..add(VoltageSource(1, 0, 48))
        ..add(Resistor(1, 2, 100))
        ..add(LED(2, 3, color: LedColor.blue))
        ..add(LED(3, 4, color: LedColor.blue))
        ..add(LED(4, 5, color: LedColor.white))
        ..add(BJT(5, 6, 0))
        ..add(VoltageSource(7, 0, 5))
        ..add(Resistor(7, 6, 2200));
      final s = c.solveDC();
      expect(s.voltage(6), closeTo(0.79, 0.05));
      expect(s.voltage(2) - s.voltage(5), greaterThan(8.0));
    });
  });

  group('Transistor circuits', () {
    test('NPN saturation from a stiff base drive', () {
      final c = Circuit(4)
        ..add(VoltageSource(1, 0, 48))
        ..add(Resistor(1, 2, 20))
        ..add(VoltageSource(3, 0, 48))
        ..add(Resistor(3, 4, 100))
        ..add(BJT(2, 4, 0));
      final s = c.solveDC();
      expect(s.voltage(2), lessThan(0.2));
      expect(s.voltage(4), closeTo(0.87, 0.05));
    });

    test('Zener-regulated pass transistor', () {
      final c = Circuit(3)
        ..add(VoltageSource(1, 0, 24))
        ..add(Resistor(1, 2, 470))
        ..add(ZenerDiode(0, 2, breakdownVoltage: 12.0))
        ..add(BJT(1, 2, 3))
        ..add(Resistor(3, 0, 47));
      final s = c.solveDC();
      // About 23 mA in a 12 V (at 5 mA) zener: 12 V + Vt ln(23 / 5).
      expect(s.voltage(2), closeTo(12.04, 0.05));
      expect(s.voltage(3), closeTo(11.24, 0.1));
    });

    test('PNP high-side switch', () {
      final c = Circuit(3)
        ..add(VoltageSource(1, 0, 12))
        ..add(Resistor(2, 0, 470))
        ..add(Resistor(1, 3, 10000))
        ..add(Resistor(3, 0, 100000))
        ..add(BJT(2, 3, 1, isPnp: true));
      final s = c.solveDC();
      expect(s.voltage(2), greaterThan(1.0));
    });
  });

  group('Gmin', () {
    test('a diode into an otherwise floating node still solves', () {
      final c = Circuit(2)
        ..add(VoltageSource(1, 0, 5))
        ..add(Diode(1, 2));
      final s = c.solveDC();
      expect(s.voltage(2), closeTo(5.0, 0.2));
    });

    test('limiting and gmin are off outside the Newton loop', () {
      // A hand-driven stamp must behave exactly like the plain tangent model.
      final d = Diode(1, 0);
      final a = [
        [0.0],
      ];
      final b = [0.0];
      final guess = Solution([0.6], {});
      d.stamp(a, b, 0.0, guess);
      final expectedG = 1e-14 / 0.025852 * math.exp(0.6 / 0.025852);
      expect(a[0][0], closeTo(expectedG, expectedG * 1e-9));
    });
  });

  group('Transient', () {
    test('full-wave bridge into a 1000 uF filter completes', () {
      final c = Circuit(4)
        ..add(
          WaveformVoltageSource(
            nodePlus: 1,
            nodeMinus: 2,
            waveform: SourceWaveform.sine,
            amplitude: 24,
            frequency: 50,
          ),
        )
        ..add(Resistor(2, 0, 1e6))
        ..add(Resistor(1, 3, 0.5))
        ..add(Diode(3, 4))
        ..add(Diode(2, 4))
        ..add(Diode(0, 3))
        ..add(Diode(0, 2))
        ..add(Capacitor(4, 0, 1000e-6))
        ..add(Resistor(4, 0, 100));
      c.solveDC();
      var peak = 0.0;
      for (var i = 0; i < 4000; i++) {
        peak = math.max(peak, c.step(10e-6).voltage(4));
      }
      expect(peak, greaterThan(20.0));
      expect(peak, lessThan(23.5));
    });

    test('BJT astable multivibrator oscillates at the textbook rate', () {
      final c = Circuit(5)
        ..add(VoltageSource(1, 0, 9))
        ..add(Resistor(1, 2, 1000))
        ..add(Resistor(1, 3, 1000))
        ..add(Resistor(1, 4, 47000))
        ..add(Resistor(1, 5, 47000))
        ..add(Capacitor(2, 5, 10e-9))
        ..add(Capacitor(3, 4, 10e-9, initialVoltage: 2.0))
        ..add(BJT(2, 4, 0))
        ..add(BJT(3, 5, 0));
      c.solveDC();
      final edges = <double>[];
      var prev = 0.0;
      var t = 0.0;
      for (var i = 0; i < 20000; i++) {
        final v = c.step(2e-6).voltage(2);
        t += 2e-6;
        if (prev < 4.5 && v >= 4.5) edges.add(t);
        prev = v;
      }
      expect(edges.length, greaterThan(40));
      final period = (edges.last - edges[2]) / (edges.length - 3);
      // ~1.39 * R * C * 2 = 0.65 ms
      expect(period, closeTo(0.65e-3, 0.08e-3));
    });
  });

  group('Failure behaviour', () {
    test('ConvergenceError is a StateError', () {
      expect(ConvergenceError('x'), isA<StateError>());
    });
  });

  test('randomized nonlinear circuits all converge to true solutions', () {
    var checked = 0;
    for (var seed = 0; seed < 400; seed++) {
      final c = _randomCircuit(seed);
      if (!c.hasNonlinearElements) continue;
      final s = c.solveDC();
      final again = c.solve(guess: s);
      for (var i = 0; i < c.nodeCount; i++) {
        final err =
            (again.nodeVoltages[i] - s.nodeVoltages[i]).abs() /
            (1.0 + s.nodeVoltages[i].abs());
        expect(err, lessThan(1e-3), reason: 'seed $seed node ${i + 1}');
      }
      checked++;
    }
    expect(checked, greaterThan(300));
  });

  group('Trapezoidal integration and floating DC nodes', () {
    test('LC tank keeps its amplitude (no backward-Euler damping)', () {
      const l = 1e-3, cap = 1e-6;
      final period = 2 * math.pi * math.sqrt(l * cap);
      final dt = period / 50;
      final c = Circuit(1)
        ..add(Capacitor(1, 0, cap, initialVoltage: 1.0))
        ..add(Inductor(1, 0, l));
      var peak = 0.0;
      for (var i = 0; i < 50 * 20; i++) {
        final s = c.step(dt);
        if (i >= 50 * 19) peak = math.max(peak, s.voltage(1).abs());
      }
      // Backward Euler would have decayed to ~0.2 by now.
      expect(peak, greaterThan(0.95));
      expect(peak, lessThan(1.05));
    });

    Circuit colpitts() {
      // Nodes: 1 VCC, 2 base, 3 collector, 4 emitter, 5 tank-left, 6 out.
      return Circuit(6)
        ..add(VoltageSource(1, 0, 9.0))
        ..add(Resistor(1, 2, 100e3))
        ..add(Resistor(2, 0, 22e3))
        ..add(Resistor(1, 3, 2.2e3))
        ..add(Resistor(4, 0, 10e3))
        ..add(Capacitor(2, 5, 10e-9)) // C3
        ..add(Capacitor(3, 6, 10e-9)) // C5
        ..add(Capacitor(5, 0, 10e-9)) // C1
        ..add(Capacitor(6, 0, 10e-9)) // C2
        ..add(Capacitor(4, 0, 100e-9)) // C4
        ..add(Inductor(5, 6, 10e-3)) // L1
        ..add(BJT(3, 2, 4));
    }

    test('Colpitts DC operating point solves (floating tank nodes)', () {
      final s = colpitts().solveDC();
      expect(s.voltage(1), closeTo(9.0, 1e-6));
      expect(s.voltage(2), closeTo(1.6, 0.3)); // biased on
    });

    test('Colpitts oscillator starts and sustains oscillation', () {
      final c = colpitts();
      var lo = double.infinity, hi = -double.infinity;
      for (var i = 0; i < 5000; i++) {
        final s = c.step(2e-6);
        if (i >= 2500) {
          lo = math.min(lo, s.voltage(6));
          hi = math.max(hi, s.voltage(6));
        }
      }
      expect(hi - lo, greaterThan(1.0));
    });
  });
}

Circuit _randomCircuit(int seed) {
  final r = math.Random(seed);
  final n = 3 + r.nextInt(5);
  final c = Circuit(n + 2);
  const volts = [3.3, 5.0, 9.0, 12.0, 24.0, 48.0, 120.0];
  const rvals = [1.0, 10.0, 47.0, 100.0, 330.0, 1e3, 4.7e3, 10e3, 100e3, 1e6];
  const rsupply = [10.0, 47.0, 100.0, 330.0, 1e3];
  double rv() => rvals[r.nextInt(rvals.length)];
  c.add(VoltageSource(n + 1, 0, volts[r.nextInt(volts.length)]));
  c.add(Resistor(n + 1, 1, rsupply[r.nextInt(rsupply.length)]));
  if (r.nextInt(3) == 0) {
    c.add(
      VoltageSource(
        n + 2,
        0,
        volts[r.nextInt(volts.length)] * (r.nextBool() ? 1 : -1),
      ),
    );
    c.add(Resistor(n + 2, 2, rsupply[r.nextInt(rsupply.length)]));
  } else {
    c.add(Resistor(n + 2, 0, 1e6));
  }
  for (var i = 2; i <= n; i++) {
    c.add(Resistor(r.nextInt(i), i, rv()));
  }
  final extra = 2 + r.nextInt(7);
  for (var k = 0; k < extra; k++) {
    final a = r.nextInt(n + 1);
    var b = r.nextInt(n + 1);
    if (a == b) b = (a + 1) % (n + 1);
    switch (r.nextInt(9)) {
      case 0:
        c.add(Resistor(a, b, rv()));
      case 1 || 2:
        c.add(Diode(a, b));
      case 3:
        c.add(
          LED(a, b, color: LedColor.values[r.nextInt(LedColor.values.length)]),
        );
      case 4:
        c.add(
          ZenerDiode(
            a,
            b,
            breakdownVoltage: [3.3, 5.1, 9.1, 12.0][r.nextInt(4)],
          ),
        );
      case 5 || 6:
        final cc = r.nextInt(n + 1),
            bb = r.nextInt(n + 1),
            ee = r.nextInt(n + 1);
        if (cc != bb && bb != ee && cc != ee) {
          c.add(BJT(cc, bb, ee, isPnp: r.nextBool()));
        }
      case 7:
        final d = r.nextInt(n + 1), g = r.nextInt(n + 1), s = r.nextInt(n + 1);
        if (d != g && g != s && d != s) {
          c.add(MOSFET(d, g, s, k: 0.02, vth: 2.0, isPmos: r.nextBool()));
        }
      default:
        c.add(SchottkyDiode(a, b));
    }
  }
  return c;

}
