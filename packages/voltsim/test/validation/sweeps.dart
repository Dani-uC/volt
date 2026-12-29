/// Sweeps across timestep, tolerance, initial condition and component values.
library;

import 'dart:math' as math;

import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// RMS error of a waveform as a fraction of its amplitude, and solves used.
typedef Fit = ({double rms, int solves});

Fit _fit(Circuit c, double dt, double end, double amplitude, int node, double Function(double t) exact) {
  var sum = 0.0, n = 0;
  while (c.simulationTime < end - dt / 2) {
    final s = c.step(dt);
    final e = s.voltage(node) - exact(c.simulationTime);
    sum += e * e;
    n++;
  }
  return (rms: math.sqrt(sum / n) / amplitude, solves: c.acceptedSteps);
}

/// Capacitor charging from [v0] towards 5 V through 1 k (tau = 1 ms).
Fit rcStep(double dt, {double v0 = 0, bool adaptive = true, double tolerance = 1e-3}) {
  final c = Circuit(2)
    ..addVoltageSource(1, 0, 5)
    ..addResistor(1, 2, 1000)
    ..addCapacitor(2, 0, 1e-6, initialVoltage: v0)
    ..adaptiveTimestep = adaptive
    ..truncationTolerance = tolerance;
  return _fit(c, dt, 4e-3, math.max(5.0, (5 - v0).abs()), 2, (t) => 5 + (v0 - 5) * math.exp(-t / 1e-3));
}

/// Free ringing of a series RLC (1.59 kHz, Q = 10) from 1 V on the capacitor.
Fit rlcRing(double dt, {bool adaptive = true, double tolerance = 1e-3}) {
  const r = 10.0, l = 10e-3, cap = 1e-6;
  const alpha = r / (2 * l);
  final wd = math.sqrt(1 / (l * cap) - alpha * alpha);
  final c = Circuit(2)
    ..addCapacitor(1, 0, cap, initialVoltage: 1)
    ..addInductor(1, 2, l)
    ..addResistor(2, 0, r)
    ..adaptiveTimestep = adaptive
    ..truncationTolerance = tolerance;
  return _fit(c, dt, 4e-3, 1, 1, (t) => math.exp(-alpha * t) * (math.cos(wd * t) + alpha / wd * math.sin(wd * t)));
}

/// Relative error of a diode drop at a given Newton tolerance.
double diodeError(double relativeTolerance) {
  const vt = 0.025852;
  var lo = 0.0, hi = 1.0;
  for (var i = 0; i < 100; i++) {
    final m = (lo + hi) / 2;
    1e-14 * (math.exp(m / vt) - 1) > (5 - m) / 1000 ? hi = m : lo = m;
  }
  final c = Circuit(2)
    ..addVoltageSource(1, 0, 5)
    ..addResistor(1, 2, 1000)
    ..addDiode(2, 0)
    ..relativeTolerance = relativeTolerance;
  return (c.solveDC().voltage(2) - lo).abs() / lo;
}

typedef Rate = ({int solved, int total, List<String> failures});

Rate _rate(Iterable<(String, void Function())> runs) {
  var solved = 0, total = 0;
  final failures = <String>[];
  for (final (name, run) in runs) {
    total++;
    try {
      run();
      solved++;
    } catch (e) {
      final why = '$e';
      failures.add('$name: ${why.substring(0, math.min(160, why.length))}');
    }
  }
  return (solved: solved, total: total, failures: failures);
}

/// Bridge rectifiers over supply, capacitor, load and step: 3 mains cycles.
Rate rectifierRate() => _rate([
  for (final vrms in [5.0, 12.0, 230.0])
    for (final cap in [0.0, 10e-6, 1000e-6, 10000e-6])
      for (final load in [10.0, 1000.0, 100000.0])
        for (final dt in [1e-5, 2e-4])
          for (final adaptive in [false, true])
            (
              'V=$vrms C=$cap R=$load dt=$dt adaptive=$adaptive',
              () {
                final c = Circuit(4)
                  ..addACVoltageSource(4, 2, vrms, 50)
                  ..addResistor(4, 1, 0.5)
                  ..addDiode(1, 3)
                  ..addDiode(2, 3)
                  ..addDiode(0, 1)
                  ..addDiode(0, 2)
                  ..addResistor(3, 0, load)
                  ..adaptiveTimestep = adaptive;
                if (cap > 0) c.addCapacitor(3, 0, cap);
                c.solveDC();
                while (c.simulationTime < 0.06 - dt / 2) {
                  c.step(dt);
                }
              },
            ),
]);

/// DC operating point of random transistor stages.
Rate biasRate({int count = 1000}) {
  final r = math.Random(1);
  double ohms() => 100 * math.pow(10, r.nextDouble() * 5).toDouble();
  return _rate([
    for (var i = 0; i < count; i++)
      () {
        final pnp = r.nextBool(), mos = r.nextBool();
        final supply = (pnp ? -1 : 1) * (1 + r.nextDouble() * 29);
        final r1 = ohms(), r2 = ohms(), rc = ohms(), re = ohms() / 20;
        final name = '${mos ? 'MOSFET' : 'BJT'} ${pnp ? 'P' : 'N'} V=${supply.toStringAsFixed(1)} '
            'R=${r1.round()},${r2.round()},${rc.round()},${re.round()}';
        return (
          name,
          () {
            final c = Circuit(4)
              ..addVoltageSource(1, 0, supply)
              ..addResistor(1, 2, r1)
              ..addResistor(2, 0, r2)
              ..addResistor(1, 3, rc)
              ..addResistor(4, 0, re);
            if (mos) {
              c.addMOSFET(3, 2, 4, k: 0.1, vth: 2, isPmos: pnp, bodyIs: 1e-12);
            } else {
              c.addBJT(3, 2, 4, isPnp: pnp, vaf: 100, rb: 10);
            }
            c.solveDC();
          },
        );
      }(),
  ]);
}
