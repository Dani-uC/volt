import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/voltSim/voltSim_Engine/component.dart';
import 'package:voltsim/voltSim/voltSim_Engine/live_analog.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// AC analysis against transfer functions worked out by hand.
const vt = 0.025852;

/// Just enough complex arithmetic to write the expected answers.
class C {
  const C(this.re, [this.im = 0]);
  final double re, im;
  C operator +(C o) => C(re + o.re, im + o.im);
  C operator -(C o) => C(re - o.re, im - o.im);
  C operator *(C o) => C(re * o.re - im * o.im, re * o.im + im * o.re);
  C operator /(C o) {
    final d = o.re * o.re + o.im * o.im;
    return C((re * o.re + im * o.im) / d, (im * o.re - re * o.im) / d);
  }
}

/// Compares magnitude and phase at every point of the sweep.
void expectResponse(AcSweep sweep, int node, C Function(double w) h, {double tolerance = 1e-6}) {
  for (var i = 0; i < sweep.frequencies.length; i++) {
    final f = sweep.frequencies[i];
    final want = h(2 * math.pi * f), got = sweep.voltage(node, i);
    final size = math.sqrt(want.re * want.re + want.im * want.im);
    final error = math.sqrt(math.pow(got.re - want.re, 2) + math.pow(got.im - want.im, 2));
    expect(error, lessThanOrEqualTo(tolerance * size + 1e-9), reason: 'at $f Hz: got $got, want (${want.re}, ${want.im})');
  }
}

double bisect(double Function(double) f, double lo, double hi) {
  for (var i = 0; i < 200; i++) {
    final m = (lo + hi) / 2;
    f(m) > 0 ? hi = m : lo = m;
  }
  return lo;
}

void main() {
  final sweep = logSweep(1, 1e6, pointsPerDecade: 10);

  test('log sweep includes both ends', () {
    expect(sweep.first, 1);
    expect(sweep.last, closeTo(1e6, 1e-3));
    expect(sweep, hasLength(61));
  });

  test('RC low-pass', () {
    const r = 1000.0, cap = 1e-6;
    final c = Circuit(2)..addVoltageSource(1, 0, 0)..addResistor(1, 2, r)..addCapacitor(2, 0, cap);
    expectResponse(c.acAnalysis(input: c.elements.first, frequencies: sweep), 2, (w) => const C(1) / C(1, w * r * cap));
    final corner = c.acAnalysis(input: c.elements.first, frequencies: [1 / (2 * math.pi * r * cap)]);
    expect(corner.voltage(2, 0).decibels, closeTo(-3.0103, 1e-3));
    expect(corner.voltage(2, 0).phaseDegrees, closeTo(-45, 1e-6));
  });

  test('RC high-pass', () {
    const r = 4700.0, cap = 100e-9;
    final c = Circuit(2)..addVoltageSource(1, 0, 3)..addCapacitor(1, 2, cap)..addResistor(2, 0, r);
    expectResponse(c.acAnalysis(input: c.elements.first, frequencies: sweep), 2, (w) => C(0, w * r * cap) / C(1, w * r * cap));
  });

  test('series RLC resonance, three damping values', () {
    for (final r in [2.0, 50.0, 1000.0]) {
      const l = 10e-3, cap = 1e-6;
      final c = Circuit(3)..addVoltageSource(1, 0, 0)..addInductor(1, 2, l)..addCapacitor(2, 3, cap)..addResistor(3, 0, r);
      expectResponse(c.acAnalysis(input: c.elements.first, frequencies: sweep), 3, (w) => C(r) / C(r, w * l - 1 / (w * cap)));
    }
  });

  test('current source into a parallel RC', () {
    final c = Circuit(1)..addCurrentSource(0, 1, 0)..addResistor(1, 0, 2000)..addCapacitor(1, 0, 1e-7);
    expectResponse(c.acAnalysis(input: c.elements.first, frequencies: sweep), 1, (w) => const C(2000) / C(1, w * 2000 * 1e-7));
  });

  test('coupled inductors with a resistive load', () {
    const l1 = 10e-3, l2 = 40e-3, k = 0.9, rs = 10.0, load = 1000.0;
    final m = k * math.sqrt(l1 * l2);
    final c = Circuit(3)
      ..addVoltageSource(1, 0, 0)
      ..addResistor(1, 2, rs)
      ..add(CoupledInductors(2, 0, 3, 0, l1, l2, k))
      ..addResistor(3, 0, load);
    // v1 = jwL1 i1 + jwM i2, v2 = jwM i1 + jwL2 i2 = -i2 load, 1 = rs i1 + v1
    expectResponse(c.acAnalysis(input: c.elements.first, frequencies: sweep), 3, (w) {
      final i2overI1 = C(0, -w * m) / C(load, w * l2);
      final i1 = const C(1) / (C(rs, w * l1) + C(0, w * m) * i2overI1);
      return C(-load) * i2overI1 * i1;
    });
  });

  group('common emitter', () {
    const rb = 1.13e6, rc = 4700.0, source = 1000.0, supply = 12.0, tf = 1e-9, cjc = 20e-12;

    Circuit build({double vaf = 0}) => Circuit(5)
      ..addVoltageSource(1, 0, supply)
      ..addVoltageSource(4, 0, 0) // signal
      ..addResistor(4, 5, source)
      ..addCapacitor(5, 2, 100e-6)
      ..addResistor(1, 2, rb)
      ..addResistor(1, 3, rc)
      ..add(BJT(3, 2, 0, tf: tf, cjc: cjc, vaf: vaf));

    for (final vaf in [0.0, 75.0]) {
      test('hybrid-pi gain and phase, VAF=$vaf', () {
        // Operating point, solved independently.
        final invF = vaf > 0 ? 1 / vaf : 0.0;
        double ib(double vbe) => 1e-14 / 100 * (math.exp(vbe / vt) - 1);
        final vbe = bisect((v) => ib(v) - (supply - v) / rb, 0, 1);
        final it = 1e-14 * math.exp(vbe / vt);
        final vce = bisect((x) => x - (supply - rc * it * (1 + (x - vbe) * invF)), 0, supply);
        final vbc = vbe - vce;
        final ic = it * (1 - vbc * invF);
        final gm = ic / vt, gpi = ib(vbe) / vt, go = it * invF;
        final cpi = tf * gm / (vaf > 0 ? 1 - vbc * invF : 1);
        final cmu = cjc * math.pow(1 - vbc / 0.75, -0.33);

        final c = build(vaf: vaf);
        final response = c.acAnalysis(input: c.elements[1], frequencies: logSweep(10, 1e7, pointsPerDecade: 5));
        expectResponse(response, 3, tolerance: 2e-3, (w) {
          // Source and coupling capacitor in series.
          final zs = C(source) + const C(1) / C(0, w * 100e-6);
          final ys = const C(1) / zs;
          final yb = ys + C(gpi + 1 / rb, w * (cpi + cmu));
          final ymu = C(0, w * cmu);
          final forward = C(-gm, w * cmu) / C(1 / rc + go, w * cmu); // vc / vb
          final vb = ys / (yb - ymu * forward);
          return forward * vb;
        });
      });
    }

    test('agrees with the transient simulation at 1 kHz', () {
      final ac = build();
      final gain = ac.acAnalysis(input: ac.elements[1], frequencies: [1000]).voltage(3, 0).magnitude;

      // Same circuit driven with 1 mV, coupling capacitor pre-charged.
      final vbe = bisect((v) => 1e-14 / 100 * (math.exp(v / vt) - 1) - (supply - v) / rb, 0, 1);
      final c = Circuit(5)
        ..addVoltageSource(1, 0, supply)
        ..addSinusoidalVoltageSource(4, 0, 0.001, 1000)
        ..addResistor(4, 5, source)
        ..addCapacitor(5, 2, 100e-6, initialVoltage: -vbe)
        ..addResistor(1, 2, rb)
        ..addResistor(1, 3, rc)
        ..add(BJT(3, 2, 0, tf: tf, cjc: cjc));
      var lo = 1e9, hi = -1e9;
      while (c.simulationTime < 0.01) {
        final v = c.step(2e-6).voltage(3);
        if (c.simulationTime > 0.008) {
          lo = math.min(lo, v);
          hi = math.max(hi, v);
        }
      }
      expect((hi - lo) / 0.002, closeTo(gain, gain * 0.01));
    });
  });

  test('common source with gate capacitances', () {
    const k = 2e-3, vth = 2.0, rd = 2200.0, rg = 10000.0, cgs = 50e-12, cgd = 5e-12, cds = 8e-12, bias = 3.0;
    final c = Circuit(4)
      ..addVoltageSource(1, 0, 12)
      ..addVoltageSource(4, 0, bias)
      ..addResistor(4, 2, rg)
      ..addResistor(1, 3, rd)
      ..addMOSFET(3, 2, 0, k: k, vth: vth, cgs: cgs, cgd: cgd, cds: cds);
    const gm = k * (bias - vth);
    expectResponse(c.acAnalysis(input: c.elements[1], frequencies: logSweep(10, 1e8, pointsPerDecade: 5)), 3, (w) {
      final forward = C(-gm, w * cgd) / C(1 / rd, w * (cgd + cds)); // vd / vg
      final yg = C(1 / rg, w * (cgs + cgd)) - C(0, w * cgd) * forward;
      return forward * (C(1 / rg) / yg);
    });
  });

  test('op-amp inverting low-pass', () {
    const r = 1000.0, rf = 10000.0, cap = 10e-9;
    final c = Circuit(3)
      ..addVoltageSource(1, 0, 0)
      ..addResistor(1, 2, r)
      ..addResistor(2, 3, rf)
      ..addCapacitor(2, 3, cap)
      ..addIdealOpAmp(0, 2, 3);
    expectResponse(c.acAnalysis(input: c.elements.first, frequencies: sweep), 3, tolerance: 1e-3, (w) => const C(-rf / r) / C(1, w * rf * cap));
  });

  test('parts without an AC model are refused, not guessed', () {
    final c = Circuit(2)..addVoltageSource(1, 0, 5)..addResistor(1, 2, 1000);
    c.add(Live555(1, 0, 2, 2, 2, supplyVoltage: 5, outputResistance: 50, highDrop: 0, lowDrop: 0, supplyCurrent: 0, initialHigh: false));
    expect(() => c.acAnalysis(input: c.elements.first, frequencies: [1000]), throwsA(isA<UnsupportedError>()));
  });
}
