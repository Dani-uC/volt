import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/voltSim/voltSim_Engine/component.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// Device physics against results derived independently of the engine.
const vt = 0.025852;

double bisect(double Function(double) f, double lo, double hi) {
  for (var i = 0; i < 200; i++) {
    final m = (lo + hi) / 2;
    f(m) > 0 ? hi = m : lo = m;
  }
  return lo;
}

void main() {
  group('diode', () {
    test('series resistance, DC point at three supply voltages', () {
      const rs = 2.0, r = 10.0, isat = 1e-14;
      for (final v in [1.0, 5.0, 24.0]) {
        final i = bisect((i) => i * (r + rs) + vt * math.log(i / isat + 1) - v, 0, 10);
        final d = Diode(2, 0, rs: rs);
        final c = Circuit(2)..addVoltageSource(1, 0, v)..addResistor(1, 2, r)..add(d);
        final s = c.solveDC();
        expect(d.calculateCurrent(s), closeTo(i, i * 1e-6), reason: '$v V');
      }
    });

    test('junction capacitance: reverse-biased charging curve', () {
      const r = 10000.0, cj0 = 1e-9, vj = 0.75, m = 0.5, vs = 10.0;
      // Independent RK4 of dv/dt = (vs - v) / (R C(-v)).
      var v = 0.0;
      const h = 1e-9;
      double slope(double x) => (vs - x) / (r * cj0 * math.pow(1 + x / vj, -m));
      for (var i = 0; i < 5000; i++) {
        final a = slope(v), b = slope(v + h * a / 2), c = slope(v + h * b / 2), d = slope(v + h * c);
        v += h * (a + 2 * b + 2 * c + d) / 6;
      }
      final circuit = Circuit(2)
        ..addPulseVoltageSource(1, 0, low: 0, high: vs, period: 1, pulseWidth: 0.5)
        ..addResistor(1, 2, r)
        ..add(Diode(0, 2, cj0: cj0, vj: vj, m: m));
      circuit.step(1e-12);
      late Solution s;
      while (circuit.simulationTime < 5e-6 - 1e-9) {
        s = circuit.step(5e-9);
      }
      expect(s.voltage(2), closeTo(v, v * 0.005));
    });

    test('reverse recovery storage time equals tt ln(1 + IF/IR)', () {
      for (final tt in [200e-9, 1e-6]) {
        const r = 1000.0, v = 50.0;
        final c = Circuit(2)
          ..addPulseVoltageSource(1, 0, low: v, high: -v, delay: tt / 100, period: 1, pulseWidth: 0.5)
          ..addResistor(1, 2, r)
          ..add(Diode(2, 0, tt: tt));
        c.solveDC();
        final h = tt / 2000;
        var t = 0.0;
        while (t < 3 * tt) {
          final s = c.step(h);
          t = c.simulationTime;
          if (t > tt / 100 && s.voltage(2) < 0) break;
        }
        final forward = (v - 0.74) / r, back = (v + 0.70) / r;
        final expected = tt * math.log(1 + forward / back);
        expect(t - tt / 100, closeTo(expected, expected * 0.02), reason: 'tt=$tt');
      }
    });

    test('forward voltage falls about 2 mV per kelvin', () {
      double drop(double kelvin) {
        final c = Circuit(1)..addCurrentSource(0, 1, 1e-3)..add(Diode(1, 0, temperature: kelvin));
        return c.solveDC().voltage(1);
      }

      final slope = (drop(350) - drop(300)) / 50;
      expect(slope, inInclusiveRange(-2.3e-3, -1.6e-3));
    });

    test('breakdown holds the rated voltage', () {
      final c = Circuit(2)..addVoltageSource(1, 0, -60)..addResistor(1, 2, 10000)..add(Diode(2, 0, bv: 50));
      expect(c.solveDC().voltage(2), closeTo(-50, 0.05));
    });
  });

  group('BJT', () {
    double collector(BJT q, Circuit c) => q.calculateCurrents(c.solveDC())['collector']!;

    test('Early effect slope matches 1 - Vbc / VAF', () {
      double ic(double vce) {
        final q = BJT(2, 1, 0, vaf: 80);
        final c = Circuit(2)..addVoltageSource(1, 0, 0.65)..addVoltageSource(2, 0, vce)..add(q);
        return collector(q, c);
      }

      for (final (a, b) in [(2.0, 5.0), (5.0, 20.0)]) {
        final expected = (1 - (0.65 - b) / 80) / (1 - (0.65 - a) / 80);
        expect(ic(b) / ic(a), closeTo(expected, 1e-6));
      }
    });

    test('base and emitter resistance, bias point', () {
      const rb = 500.0, re = 5.0, r = 100e3;
      for (final vbb in [2.0, 5.0, 12.0]) {
        double ib(double vbe) => 1e-14 / 100 * (math.exp(vbe / vt) - 1);
        final vbe = bisect((x) => ib(x) * (r + rb) + x + 101 * ib(x) * re - vbb, 0, 1);
        final q = BJT(3, 2, 0, rb: rb, re: re);
        final c = Circuit(3)..addVoltageSource(1, 0, vbb)..addResistor(1, 2, r)..addVoltageSource(3, 0, 15)..add(q);
        // 1e-5: the solver's 1e-12 S leakage is about 1e-6 of this base current.
        expect(collector(q, c), closeTo(100 * ib(vbe), 100 * ib(vbe) * 1e-5), reason: '$vbb V');
      }
    });

    test('saturation voltage matches the Ebers-Moll formula, with and without rc', () {
      for (final (rBase, rLoad, rc) in [(1000.0, 1000.0, 0.0), (10000.0, 470.0, 0.0), (1000.0, 1000.0, 10.0)]) {
        var vce = 0.1, vbe = 0.7;
        for (var i = 0; i < 100; i++) {
          final ib = (5 - vbe) / rBase, ic = (5 - vce) / rLoad, forced = ic / ib;
          final inner = vt * math.log((1 + 1 / 4 + forced / 4) / (1 - forced / 100));
          vce = inner + ic * rc;
          // ib = Is/BF e^(vbe/vt) + Is/BR e^((vbe - vce)/vt)
          vbe = vt * math.log(ib / (1e-14 / 100 + 1e-14 / 4 * math.exp(-inner / vt)));
        }
        final c = Circuit(3)
          ..addVoltageSource(1, 0, 5)
          ..addResistor(1, 2, rBase)
          ..addResistor(1, 3, rLoad)
          ..add(BJT(3, 2, 0, rc: rc));
        expect(c.solveDC().voltage(3), closeTo(vce, vce * 1e-4), reason: 'Rb=$rBase Rc=$rLoad rc=$rc');
      }
    });

    test('saturation storage time from charge control', () {
      const tf = 0.5e-9, tr = 100e-9;
      final c = Circuit(4)
        ..addPulseVoltageSource(1, 0, low: 10, high: -10, delay: 20e-9, period: 1, pulseWidth: 0.5)
        ..addResistor(1, 2, 10000)
        ..addVoltageSource(4, 0, 10)
        ..addResistor(4, 3, 1000)
        ..add(BJT(3, 2, 0, tf: tf, tr: tr));
      c.solveDC();
      var t = 0.0;
      while (t < 3e-6) {
        final s = c.step(0.2e-9);
        t = c.simulationTime;
        if (t > 20e-9 && s.voltage(3) > 0.5) break;
      }
      const k = (1 + 1 / 4) / 100 + 1 / 4;
      const tau = (tf * (1 + 1 / 4) + tr) / k;
      const ib1 = (10 - 0.76) / 10000, ib2 = (10 + 0.70) / 10000, ic = 9.9 / 1000;
      final expected = tau * math.log((ib1 + ib2) / (ic / 100 + ib2));
      expect(t - 20e-9, closeTo(expected, expected * 0.04));
    });

    test('PNP mirrors NPN with every option on', () {
      List<double> run(bool pnp) {
        final s = pnp ? -1.0 : 1.0;
        final q = BJT(3, 2, 0, isPnp: pnp, vaf: 60, rb: 200, rc: 5, re: 1, cje: 20e-12, cjc: 5e-12, tf: 1e-9, tr: 50e-9);
        final c = Circuit(4)
          ..addSinusoidalVoltageSource(1, 0, s * 0.5, 1e6, offset: s * 2)
          ..addResistor(1, 2, 10000)
          ..addVoltageSource(4, 0, s * 9)
          ..addResistor(4, 3, 1000)
          ..add(q);
        c.solveDC();
        return [for (var i = 0; i < 200; i++) s * c.step(1e-8).voltage(3)];
      }

      final npn = run(false), pnp = run(true);
      for (var i = 0; i < npn.length; i++) {
        expect(pnp[i], closeTo(npn[i], 1e-6));
      }
    });
  });

  group('MOSFET', () {
    test('body diode carries reverse current with the gate off', () {
      const isat = 1e-12, r = 100.0;
      final i = bisect((i) => i * r + vt * math.log(i / isat + 1) - 5, 0, 1);
      final c = Circuit(2)..addVoltageSource(1, 0, -5)..addResistor(1, 2, r)..addMOSFET(2, 0, 0, k: 1, vth: 2, bodyIs: isat);
      expect(-c.solveDC().voltage(2), closeTo(5 - i * r, 1e-6));
    });

    test('gate charge is conserved through the Miller plateau', () {
      const cgs = 1e-9, cgd = 200e-12, ig = 1e-3, vdd = 12.0;
      final c = Circuit(3)
        ..addVoltageSource(1, 0, vdd)
        ..addResistor(1, 3, 100)
        ..addPulseCurrentSource(0, 2, low: 0, high: ig, delay: 10e-9, period: 1, pulseWidth: 0.5)
        ..addMOSFET(3, 2, 0, k: 2, vth: 2, cgs: cgs, cgd: cgd);
      var plateau = 0.0;
      const h = 2e-9;
      c.solveDC(); // drain at the supply, gate empty
      for (var n = 1; n <= 4000; n++) {
        final s = c.step(h);
        final vg = s.voltage(2), vd = s.voltage(3);
        if (vd < vdd - 0.5 && vd > 0.5) plateau += h;
        if (n % 500 == 0) {
          final charge = cgs * vg + cgd * (vg - vd) + cgd * vdd;
          final put = ig * (n * h - 10e-9);
          expect(charge, closeTo(put, put * 0.01), reason: 'step $n');
        }
      }
      // While the drain swings 11 V the gate current mostly discharges Cgd.
      expect(plateau, closeTo(cgd * 11 / ig, cgd * 11 / ig * 0.25));
    });

    double drainCurrent(double vgs, {double n = 0, double temperature = 300}) {
      final c = Circuit(2)
        ..addVoltageSource(1, 0, vgs)
        ..addVoltageSource(2, 0, 10)
        ..addMOSFET(2, 1, 0, k: 0.5, vth: 2, subthresholdSlope: n, temperature: temperature);
      final q = c.elements.last as MOSFET;
      return q.calculateCurrents(c.solveDC())['drain']!;
    }

    test('subthreshold current is exponential, strong inversion square law', () {
      final ratio = drainCurrent(1.6, n: 1.5) / drainCurrent(1.5, n: 1.5);
      expect(ratio, closeTo(math.exp(0.1 / (1.5 * vt)), ratio * 0.01));
      expect(drainCurrent(4, n: 1.5), closeTo(0.5 / (2 * 1.5) * 4, 1e-3));
      expect(drainCurrent(4), closeTo(0.5 / 2 * 4, 1e-9));
    });

    test('hot: lower threshold wins at low drive, lower mobility at high drive', () {
      expect(drainCurrent(2.3, temperature: 400), greaterThan(drainCurrent(2.3)));
      expect(drainCurrent(8, temperature: 400), lessThan(drainCurrent(8)));
    });

    test('PMOS mirrors NMOS with capacitances and body diode', () {
      List<double> run(bool pmos) {
        final s = pmos ? -1.0 : 1.0;
        final c = Circuit(4)
          ..addSinusoidalVoltageSource(1, 0, s * 5, 1e5)
          ..addResistor(1, 2, 1000)
          ..addSinusoidalVoltageSource(4, 0, s * 8, 3e4)
          ..addResistor(4, 3, 220)
          ..addMOSFET(3, 2, 0, k: 0.1, vth: 2, isPmos: pmos, cgs: 1e-9, cgd: 1e-10, cds: 2e-10, bodyIs: 1e-12);
        c.solveDC();
        return [for (var i = 0; i < 300; i++) s * c.step(1e-7).voltage(3)];
      }

      final n = run(false), p = run(true);
      for (var i = 0; i < n.length; i++) {
        expect(p[i], closeTo(n[i], 1e-6));
      }
    });
  });
}
