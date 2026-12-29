/// Circuits with independently derived answers, run on VoltSim's own engine.
/// Used by ../validation_test.dart and by tool/validation_report.dart.
library;

import 'dart:math' as math;

import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

const vt = 0.025852;
const defaultDt = 2e-4; // the application's default step

class Result {
  Result(this.group, this.name, this.quantity, this.expected, this.actual, this.tolerance, this.basis, this.ms, [this.error]);
  final String group, name, quantity, basis;
  final double expected, actual, tolerance; // tolerance is relative
  final double ms;
  final String? error;
  double get absError => (actual - expected).abs();
  double get relError => absError / math.max(expected.abs(), 1e-12);
  bool get passed => error == null && relError <= tolerance;
}

class Case {
  Case(this.group, this.name, this.quantity, this.expected, this.tolerance, this.basis, this.measure);
  final String group, name, quantity, basis;
  final double expected, tolerance;
  final double Function() measure;

  static bool adaptive = true; // as the application runs it

  Result run() {
    final w = Stopwatch()..start();
    try {
      final v = measure();
      return Result(group, name, quantity, expected, v, tolerance, basis, w.elapsedMicroseconds / 1000);
    } catch (e) {
      return Result(group, name, quantity, expected, double.nan, tolerance, basis, w.elapsedMicroseconds / 1000, '$e');
    }
  }
}

/// Root of an increasing function, by bisection.
double solve(double Function(double) f, double lo, double hi) {
  for (var i = 0; i < 200; i++) {
    final m = (lo + hi) / 2;
    f(m) > 0 ? hi = m : lo = m;
  }
  return (lo + hi) / 2;
}

/// Collector voltage of a saturated switch from 5 V, from the Ebers-Moll
/// relation Vce = Vt ln((1 + 1/BR + beta/BR) / (1 - beta/BF)), beta = Ic/Ib.
double saturation(double rBase, double rLoad) {
  var vce = 0.1, vbe = 0.7;
  for (var i = 0; i < 100; i++) {
    final ib = (5 - vbe) / rBase, beta = (5 - vce) / rLoad / ib;
    vce = vt * math.log((1 + 1 / 4 + beta / 4) / (1 - beta / 100));
    vbe = vt * math.log(ib / (1e-14 / 100 + 1e-14 / 4 * math.exp(-vce / vt)));
  }
  return vce;
}

/// The bridge reduced by hand to one differential equation and integrated
/// separately from the engine: C dv/dt = i - v/R, where the charging current i
/// satisfies |e(t)| = v + i Rs + 2 Vt ln(i/Is + 1).
double bridgeRippleReference() {
  const rs = 0.5, cap = 1000e-6, load = 100.0, step = 2e-6;
  var v = 0.0, lo = 1e9, hi = -1e9;
  for (var t = step; t < 0.2; t += step) {
    final e = (12 * math.sqrt2 * math.sin(2 * math.pi * 50 * t)).abs();
    double current(double out) => e <= out ? 0.0 : solve((i) => out + i * rs + 2 * vt * math.log(i / 1e-14 + 1) - e, 0, 100);
    // Implicit step, so the small diode resistance cannot make it unstable.
    v = solve((next) => next - v - step / cap * (current(next) - next / load), 0, 20);
    if (t > 0.16) {
      lo = math.min(lo, v);
      hi = math.max(hi, v);
    }
  }
  return hi - lo;
}

/// Runs to [t] and returns the last solution.
Solution runTo(Circuit c, double t, [double dt = defaultDt, void Function(double time, Solution s)? see]) {
  late Solution s;
  c.adaptiveTimestep = Case.adaptive;
  while (c.simulationTime < t - dt / 2) {
    s = c.step(dt);
    see?.call(c.simulationTime, s);
  }
  return s;
}

/// Time between rising crossings of the mean, averaged.
double frequencyOf(Circuit c, int node, double from, double to, double dt) {
  final t = <double>[], v = <double>[];
  runTo(c, to, dt, (time, s) {
    if (time >= from) {
      t.add(time);
      v.add(s.voltage(node));
    }
  });
  final mid = (v.reduce(math.max) + v.reduce(math.min)) / 2;
  final cross = <double>[];
  for (var i = 1; i < v.length; i++) {
    if (v[i - 1] < mid && v[i] >= mid) {
      cross.add(t[i - 1] + (t[i] - t[i - 1]) * (mid - v[i - 1]) / (v[i] - v[i - 1]));
    }
  }
  return (cross.length - 1) / (cross.last - cross.first);
}

List<Case> allCases() {
  const exact = 'Ohm and Kirchhoff, exact';
  return [
    // ------------------------------------------------------------ passive
    Case('A passive', 'voltage divider', 'Vout', 12 * 2000 / 3000, 1e-9, exact, () {
      final c = Circuit(2)..addVoltageSource(1, 0, 12)..addResistor(1, 2, 1000)..addResistor(2, 0, 2000);
      return c.solveDC().voltage(2);
    }),
    Case('A passive', 'current divider', 'V', 0.01 / (1 / 1000 + 1 / 4000), 1e-9, exact, () {
      final c = Circuit(1)..addCurrentSource(0, 1, 0.01)..addResistor(1, 0, 1000)..addResistor(1, 0, 4000);
      return c.solveDC().voltage(1);
    }),
    Case('A passive', 'RC charge at t = tau (tau = 1 ms)', 'Vc', 5 * (1 - math.exp(-1)), 0.005, 'V(1 - e^-1); 0.5 % numerical', () {
      final c = Circuit(2)..addVoltageSource(1, 0, 5)..addResistor(1, 2, 1000)..addCapacitor(2, 0, 1e-6);
      return runTo(c, 1e-3).voltage(2);
    }),
    Case('A passive', 'RC discharge at t = tau', 'Vc', 5 * math.exp(-1), 0.005, 'V e^-1; 0.5 % numerical', () {
      final c = Circuit(1)..addResistor(1, 0, 1000)..addCapacitor(1, 0, 1e-6, initialVoltage: 5);
      return runTo(c, 1e-3).voltage(1);
    }),
    Case('A passive', 'RL rise at t = tau (tau = 1 ms)', 'i(R) volts', 10 * (1 - math.exp(-1)), 0.005, 'V(1 - e^-1); 0.5 % numerical', () {
      final c = Circuit(3)..addVoltageSource(1, 0, 10)..addInductor(1, 2, 0.1)..addResistor(2, 0, 100);
      return runTo(c, 1e-3).voltage(2);
    }),
    Case('A passive', 'series RLC at resonance (1.59 kHz)', 'peak V(R)', 1.0, 0.01, 'X_L = X_C, so all of the source is across R', () {
      final f0 = 1 / (2 * math.pi * math.sqrt(10e-3 * 1e-6));
      final c = Circuit(3)
        ..addSinusoidalVoltageSource(1, 0, 1, f0)
        ..addInductor(1, 2, 10e-3)
        ..addCapacitor(2, 3, 1e-6)
        ..addResistor(3, 0, 50);
      var peak = 0.0;
      runTo(c, 30e-3, defaultDt, (t, s) {
        if (t > 20e-3) peak = math.max(peak, s.voltage(3).abs());
      });
      return peak;
    }),
    Case('A passive', 'parallel LC ringing', 'frequency', 1 / (2 * math.pi * math.sqrt(1e-3 * 1e-6)), 0.005, '1 / 2 pi sqrt(LC)', () {
      final c = Circuit(1)..addCapacitor(1, 0, 1e-6, initialVoltage: 1)..addInductor(1, 0, 1e-3);
      return frequencyOf(c, 1, 0, 3e-3, 2e-6);
    }),
    Case('A passive', 'LC energy after 100 cycles', 'peak V', 1.0, 0.01, 'lossless tank keeps its amplitude', () {
      final c = Circuit(1)..addCapacitor(1, 0, 1e-6, initialVoltage: 1)..addInductor(1, 0, 1e-3);
      final period = 2 * math.pi * math.sqrt(1e-3 * 1e-6);
      var peak = 0.0;
      runTo(c, 101 * period, period / 100, (t, s) {
        if (t > 100 * period) peak = math.max(peak, s.voltage(1));
      });
      return peak;
    }),
    // ------------------------------------------------------------ diodes
    for (final (v, r) in [(1.0, 10000.0), (5.0, 1000.0), (24.0, 100.0)])
      Case('B diode', 'diode from $v V through $r ohm', 'Vd', solve((x) => 1e-14 * (math.exp(x / vt) - 1) - (v - x) / r, 0, 1), 1e-5, 'Shockley equation by bisection', () {
        final c = Circuit(2)..addVoltageSource(1, 0, v)..addResistor(1, 2, r)..addDiode(2, 0);
        return c.solveDC().voltage(2);
      }),
    Case('B diode', 'bridge + 1000 uF, 100 ohm, 50 Hz', 'ripple p-p', bridgeRippleReference(), 0.01, 'independent one-equation integration of the same circuit, 1 %', () {
      final c = Circuit(4)
        ..addACVoltageSource(4, 2, 12, 50)..addResistor(4, 1, 0.5)
        ..addDiode(1, 3)..addDiode(2, 3)..addDiode(0, 1)..addDiode(0, 2)
        ..addCapacitor(3, 0, 1000e-6)..addResistor(3, 0, 100);
      var lo = 1e9, hi = -1e9;
      runTo(c, 0.2, 5e-5, (t, s) {
        if (t > 0.16) {
          lo = math.min(lo, s.voltage(3));
          hi = math.max(hi, s.voltage(3));
        }
      });
      return hi - lo;
    }),
    for (final (bv, vin, rs, load) in [(5.1, 12.0, 330.0, 1000.0), (5.1, 9.0, 1000.0, 4700.0), (12.0, 24.0, 470.0, 2200.0)])
      // Current balance at the output, with the model's exponential knee.
      Case('B diode', '$bv V zener, $vin V in', 'Vout', solve((v) => 5e-3 * math.exp((v - bv) / vt) + v / load - (vin - v) / rs, 0, vin), 1e-5, 'node equation by bisection', () {
        final c = Circuit(2)..addVoltageSource(1, 0, vin)..addResistor(1, 2, rs)..addZenerDiode(0, 2, breakdownVoltage: bv)..addResistor(2, 0, load);
        return c.solveDC().voltage(2);
      }),
    // ------------------------------------------------------------ BJT
    for (final rBase in [215e3, 430e3, 2.2e6])
      Case('C BJT', 'base-resistor bias, ${rBase / 1000} k', 'Ic', () {
        // Forward active: Ib = Is/BF (e^(Vbe/Vt) - 1) = (5 - Vbe) / rBase
        final vbe = solve((v) => 1e-14 / 100 * (math.exp(v / vt) - 1) - (5 - v) / rBase, 0, 1);
        return 100 * (5 - vbe) / rBase;
      }(), 1e-4, 'Ebers-Moll, independent bisection', () {
        final c = Circuit(4)..addVoltageSource(1, 0, 5)..addVoltageSource(4, 0, 10)..addResistor(1, 2, rBase)..addBJT(3, 2, 0)..addResistor(4, 3, 1000);
        return (10 - c.solveDC().voltage(3)) / 1000;
      }),
    for (final (rBase, rLoad) in [(1000.0, 1000.0), (10000.0, 1000.0), (4700.0, 220.0)])
      Case('C BJT', 'saturated switch Rb=$rBase Rc=$rLoad', 'Vce', saturation(rBase, rLoad), 1e-4, 'Ebers-Moll saturation formula', () {
        final c = Circuit(3)..addVoltageSource(1, 0, 5)..addResistor(1, 2, rBase)..addBJT(3, 2, 0)..addResistor(1, 3, rLoad);
        return c.solveDC().voltage(3);
      }),
    Case('C BJT', 'common emitter gain at 1 kHz', '|gain|', () {
      final vbe = solve((v) => 1e-14 / 100 * (math.exp(v / vt) - 1) - (12 - v) / 1.13e6, 0, 1);
      return 100 * (12 - vbe) / 1.13e6 / vt * 4700; // gm * Rc
    }(), 0.03, 'gm Rc (no Early effect in this model)', () {
      // Coupling capacitor already charged to the bias voltage.
      final vbe = solve((v) => 1e-14 / 100 * (math.exp(v / vt) - 1) - (12 - v) / 1.13e6, 0, 1);
      final c = Circuit(4)
        ..addVoltageSource(1, 0, 12)..addResistor(1, 2, 1.13e6)..addResistor(1, 3, 4700)..addBJT(3, 2, 0)
        ..addSinusoidalVoltageSource(4, 0, 0.001, 1000)..addCapacitor(4, 2, 100e-6, initialVoltage: -vbe);
      var lo = 1e9, hi = -1e9;
      runTo(c, 0.02, 5e-6, (t, s) {
        if (t > 0.018) {
          lo = math.min(lo, s.voltage(3));
          hi = math.max(hi, s.voltage(3));
        }
      });
      return (hi - lo) / 0.002;
    }),
    Case('C BJT', 'astable multivibrator 47k / 10 uF', 'frequency', 1 / (2 * math.ln2 * 47000 * 10e-6), 0.15, '1 / (1.386 R C); textbook estimate, 15 %', () {
      final c = Circuit(5)
        ..addVoltageSource(1, 0, 9)..addResistor(1, 2, 1000)..addResistor(1, 3, 1000)
        ..addResistor(1, 4, 47000)..addResistor(1, 5, 47000)
        ..addCapacitor(2, 4, 10e-6, initialVoltage: 0.1)..addCapacitor(3, 5, 10e-6)
        ..addBJT(2, 5, 0)..addBJT(3, 4, 0);
      return frequencyOf(c, 2, 1.0, 5.0, defaultDt);
    }),
    // ------------------------------------------------------------ MOSFET
    for (final vgs in [2.5, 3.0, 3.5])
      Case('D MOSFET', 'NMOS saturation, Vgs $vgs', 'Id', 0.5 * 2e-3 * (vgs - 2) * (vgs - 2), 1e-6, 'k/2 (Vgs - Vt)^2', () {
        final c = Circuit(3)..addVoltageSource(1, 0, 10)..addVoltageSource(2, 0, vgs)..addResistor(1, 3, 1000)..addMOSFET(3, 2, 0, k: 2e-3, vth: 2);
        return (10 - c.solveDC().voltage(3)) / 1000;
      }),
    Case('D MOSFET', 'NMOS conducting backwards (drain below source)', 'V(drain)', () {
      // Source and drain swap: Vgs' = 5 - v, Vds' = -v, triode.
      return solve((v) {
        final u = -v, vgs = 5 - v;
        final id = 0.05 * ((vgs - 2) * u - u * u / 2);
        return (v + 1) / 100 - id;
      }, -1, 0);
    }(), 1e-4, 'channel is symmetric; independent bisection', () {
      final c = Circuit(3)..addVoltageSource(1, 0, -1)..addResistor(1, 2, 100)..addVoltageSource(3, 0, 5)..addMOSFET(2, 3, 0, k: 0.05, vth: 2);
      return c.solveDC().voltage(2);
    }),
    Case('D MOSFET', 'NMOS off at the source, on at the drain', 'V(drain)', () {
      // Gate and source at 0 V, drain pulled negative: the drain acts as source.
      return solve((v) {
        final u = -v, vov = -v - 2;
        final id = vov <= 0 ? 0.0 : (u < vov ? 0.05 * (vov * u - u * u / 2) : 0.025 * vov * vov);
        return (v + 6) / 1000 - id;
      }, -6, 0);
    }(), 1e-4, 'channel is symmetric; independent bisection', () {
      final c = Circuit(2)..addVoltageSource(1, 0, -6)..addResistor(1, 2, 1000)..addMOSFET(2, 0, 0, k: 0.05, vth: 2);
      return c.solveDC().voltage(2);
    }),
    Case('D MOSFET', 'CMOS inverter, input low', 'Vout', 5.0, 1e-4, 'PMOS on, NMOS off', () {
      final c = Circuit(3)..addVoltageSource(1, 0, 5)..addVoltageSource(2, 0, 0)
        ..addMOSFET(3, 2, 1, k: 0.02, vth: 1, isPmos: true)..addMOSFET(3, 2, 0, k: 0.02, vth: 1)..addResistor(3, 0, 1e6);
      return c.solveDC().voltage(3);
    }),
    // ------------------------------------------------------------ op-amp
    Case('E op-amp', 'inverting, gain -10', 'Vout', -1.0, 0.001, '-Rf / Rin', () {
      final c = Circuit(3)..addVoltageSource(1, 0, 0.1)..addResistor(1, 2, 1000)..addResistor(2, 3, 10000)..addIdealOpAmp(0, 2, 3);
      return c.solveDC().voltage(3);
    }),
    Case('E op-amp', 'non-inverting, gain 11', 'Vout', 1.1, 0.001, '1 + Rf / Rg', () {
      final c = Circuit(3)..addVoltageSource(1, 0, 0.1)..addResistor(2, 0, 1000)..addResistor(2, 3, 10000)..addIdealOpAmp(1, 2, 3);
      return c.solveDC().voltage(3);
    }),
    Case('E op-amp', 'RC low-pass at its corner (159 Hz)', 'peak gain', 1 / math.sqrt2, 0.01, '1 / sqrt(2)', () {
      final c = Circuit(2)..addSinusoidalVoltageSource(1, 0, 1, 1 / (2 * math.pi * 1e-3))..addResistor(1, 2, 1000)..addCapacitor(2, 0, 1e-6);
      var peak = 0.0;
      runTo(c, 0.06, defaultDt, (t, s) {
        if (t > 0.04) peak = math.max(peak, s.voltage(2));
      });
      return peak;
    }),
    // ------------------------------------------------------------ power
    Case('F power', 'buck, 50 % duty, 10 kHz', 'Vout', 0.5 * 12 - 0.5 * 0.7, 0.05, 'D Vin - (1-D) Vd, 5 %', () {
      final c = Circuit(4)
        ..addVoltageSource(1, 0, 12)..addSquareWaveVoltageSource(2, 0, 12, 10000, offset: 12)
        ..addMOSFET(1, 2, 3, k: 5, vth: 2)..addDiode(0, 3)..addInductor(3, 4, 1e-3)
        ..addCapacitor(4, 0, 100e-6)..addResistor(4, 0, 10);
      var sum = 0.0, n = 0;
      runTo(c, 0.02, 1e-6, (t, s) {
        if (t > 0.018) {
          sum += s.voltage(4);
          n++;
        }
      });
      return sum / n;
    }),
    Case('F power', 'boost, 50 % duty, 10 kHz', 'Vout', 5 / 0.5 - 0.7, 0.07, 'Vin / (1-D) - Vd, 7 %', () {
      final c = Circuit(4)
        ..addVoltageSource(1, 0, 5)..addInductor(1, 2, 1e-3)..addSquareWaveVoltageSource(4, 0, 5, 10000, offset: 5)
        ..addMOSFET(2, 4, 0, k: 5, vth: 2)..addDiode(2, 3)..addCapacitor(3, 0, 100e-6)..addResistor(3, 0, 100);
      var sum = 0.0, n = 0;
      runTo(c, 0.1, 1e-6, (t, s) {
        if (t > 0.09) {
          sum += s.voltage(3);
          n++;
        }
      });
      return sum / n;
    }),
  ];
}
