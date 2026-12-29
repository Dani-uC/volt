import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/voltSim/voltSim_Engine/live_analog.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// Switching times against closed-form answers, at the application's coarse
/// 200 us step.
const dt = 2e-4;

typedef Edge = ({double t, bool high});

/// Runs to [end] and lists every time node [node] crosses [level].
List<Edge> edges(Circuit c, int node, double end, {double level = 2.5}) {
  final out = <Edge>[];
  c.adaptiveTimestep = true;
  c.solveDC();
  bool? high;
  c.onSubstep = (t, s) {
    final now = s.voltage(node) > level;
    if (high != null && now != high) out.add((t: t, high: now));
    high = now;
  };
  while (c.simulationTime < end - dt / 2) {
    c.step(dt);
  }
  return out;
}

Live555 timer(int vcc, int trig, int thr, int out, int dis, {bool high = false}) => Live555(
  vcc,
  0,
  trig,
  thr,
  out,
  discharge: dis,
  supplyVoltage: 5,
  outputResistance: 50,
  highDrop: 0,
  lowDrop: 0,
  supplyCurrent: 0.003,
  initialHigh: high,
);

void main() {
  group('555', () {
    test('astable: period and duty cycle', () {
      const ra = 10000.0, rb = 47000.0, cap = 100e-9, rOn = 20.0;
      // 1 VCC, 2 discharge, 3 capacitor, 4 output
      final c = Circuit(4)
        ..addVoltageSource(1, 0, 5)
        ..add(timer(1, 3, 3, 4, 2, high: true))
        ..addResistor(1, 2, ra)
        ..addResistor(2, 3, rb)
        ..addCapacitor(3, 0, cap);
      final e = edges(c, 4, 0.2);
      final rises = [for (final x in e.skip(2)) if (x.high) x.t];
      final falls = [for (final x in e.skip(2)) if (!x.high) x.t];

      final high = (ra + rb) * cap * math.ln2;
      const floor = 5 * rOn / (ra + rOn);
      final low = (rb + ra * rOn / (ra + rOn)) * cap * math.log((10 / 3 - floor) / (5 / 3 - floor));
      final period = (rises.last - rises.first) / (rises.length - 1);
      final measuredLow = rises.firstWhere((t) => t > falls.first) - falls.first;
      expect(period, closeTo(high + low, (high + low) * 0.002));
      expect(measuredLow, closeTo(low, low * 0.005));
    });

    test('monostable: pulse width', () {
      const r = 10000.0, cap = 1e-6, rOn = 20.0;
      // 1 VCC, 2 threshold and discharge, 3 trigger, 4 output
      final c = Circuit(4)
        ..addVoltageSource(1, 0, 5)
        ..add(timer(1, 3, 2, 4, 2))
        ..addResistor(1, 2, r)
        ..addCapacitor(2, 0, cap)
        ..addPulseVoltageSource(3, 0, low: 5, high: 0, delay: 1.03e-3, pulseWidth: 2e-5, period: 1.0);
      final e = edges(c, 4, 0.02);
      expect(e, hasLength(2));
      final expected = r * cap * math.log((5 - 5 * rOn / (r + rOn)) / (5 / 3));
      expect(e[0].t, closeTo(1.03e-3, 2e-7));
      expect(e[1].t - e[0].t, closeTo(expected, expected * 0.002));
    });
  });

  group('comparators', () {
    const f = 100.0, w = 2 * math.pi * f;

    test('comparator against a 2 V reference', () {
      // 1 sine, 2 reference, 3 output
      final c = Circuit(3)
        ..addSinusoidalVoltageSource(1, 0, 5, f)
        ..addVoltageSource(2, 0, 2)
        ..addGeneralPurposeComparator(1, 2, 3)
        ..addResistor(3, 0, 10000);
      final e = edges(c, 3, 0.03);
      final a = math.asin(0.4);
      final expected = [for (var k = 0; k < 3; k++) ...[(a + 2 * math.pi * k) / w, (math.pi - a + 2 * math.pi * k) / w]];
      expect(e, hasLength(expected.length));
      for (var i = 0; i < e.length; i++) {
        expect(e[i].t, closeTo(expected[i], 1e-6), reason: 'edge $i');
      }
    });

    test('Schmitt trigger switches at both thresholds', () {
      final c = Circuit(2)
        ..addSinusoidalVoltageSource(1, 0, 5, f)
        ..addSchmittTrigger(1, 0, 2, upperThreshold: 1, lowerThreshold: -1)
        ..addResistor(2, 0, 10000);
      final e = edges(c, 2, 0.02);
      final a = math.asin(0.2);
      final expected = [a, math.pi + a, 2 * math.pi + a, 3 * math.pi + a];
      expect(e, hasLength(expected.length));
      for (var i = 0; i < e.length; i++) {
        expect(e[i].t, closeTo(expected[i] / w, 1e-6), reason: 'edge $i');
      }
    });
  });

  group('source edges', () {
    /// Time-weighted mean of a node from [from] to [end].
    double mean(Circuit c, int node, double from, double end) {
      var sum = 0.0, last = 0.0;
      c.adaptiveTimestep = true;
      c.solveDC();
      c.onSubstep = (t, s) {
        if (t > from) sum += s.voltage(node) * (t - math.max(last, from));
        last = t;
      };
      while (c.simulationTime < end - dt / 2) {
        c.step(dt);
      }
      return sum / (end - from);
    }

    /// Voltage across an on transistor feeding [load] from 12 V (level 1).
    double onDrop(double k, double vov, double load) {
      var lo = 0.0, hi = vov;
      for (var i = 0; i < 100; i++) {
        final v = (lo + hi) / 2;
        k * (vov * v - v * v / 2) > (12 - v) / load ? hi = v : lo = v;
      }
      return lo;
    }

    test('PWM MOSFET, 1 kHz 30 %: edges that fall between steps', () {
      final c = Circuit(3)
        ..addVoltageSource(1, 0, 12)
        ..addResistor(1, 2, 100)
        ..addMOSFET(2, 3, 0, k: 1, vth: 2)
        ..addSquareWaveVoltageSource(3, 0, 5, 1000, offset: 5, dutyCycle: 0.3);
      final expected = 0.7 * 12 + 0.3 * onDrop(1, 8, 100);
      expect(mean(c, 2, 2e-3, 12e-3), closeTo(expected, expected * 1e-3));
    });

    test('half bridge, 1 kHz 35 %', () {
      final c = Circuit(3)
        ..addVoltageSource(1, 0, 12)
        ..addMOSFET(2, 3, 1, k: 1, vth: 2, isPmos: true)
        ..addMOSFET(2, 3, 0, k: 1, vth: 2)
        ..addSquareWaveVoltageSource(3, 0, 6, 1000, offset: 6, dutyCycle: 0.35)
        ..addResistor(2, 0, 100);
      // Gate high (35 %): output pulled to ground. Gate low: to the supply.
      final expected = 0.65 * (12 - onDrop(1, 10, 100));
      expect(mean(c, 2, 2e-3, 12e-3), closeTo(expected, expected * 1e-3));
    });
  });
}
