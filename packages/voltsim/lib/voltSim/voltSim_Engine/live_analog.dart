// live_analog.dart
//
// Live models of the "advanced analog" blocks and of sources that used to be
// frozen Thevenin/Norton equivalents.
//
//   timer555 [VCC, GND, trigger, threshold, output]
//       two comparators (1/3 and 2/3 of the supply), SR latch, push-pull
//       output with a drop and output resistance, quiescent current. With no
//       discharge pin it free-runs as the single-resistor astable (R from OUT
//       to the tied trigger+threshold pins, C to ground).
//   voltageRegulator / adjustableVoltageRegulator [input, output, ground]
//       series pass with dropout, current limit, source-only output stage,
//       quiescent current.
//   battery / electrochemicalCell [+, -]
//       state-of-charge dependent EMF, series R0, RC polarisation branch.
//   voltageReference [+, -]
//       Thevenin reference with a turn-on ramp and temperature coefficient.
//   activeLowPassFilter / activeHighPassFilter / bandPassFilter /
//   bandStopFilter / integrator / differentiator [IN, OUT, REF]
//       true dynamic blocks (trapezoidal state space) with soft output limit.
//   rectifier [anode, cathode], clipper [signal, reference],
//   clamper [IN, OUT], peakDetector [IN, OUT(hold)]
//       real diode circuits (Shockley diode with series resistance).

import 'dart:math' as math;

import 'component.dart';
import 'live_base.dart';
import 'mna_solver.dart';

double _expc(double x) => math.exp(x.clamp(-80.0, 80.0));

// ---------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------

class _Diode {
  const _Diode(this.i, this.g);
  final double i;
  final double g;
}

/// Shockley diode with series resistance [rs] and reverse leakage
/// conductance [gRev]; current is positive for positive [v].
_Diode _diodeLaw(double v, double isat, double nVt, double rs, double gRev) {
  if (rs <= 1e-9) {
    final ex = _expc(v / nVt);
    return _Diode(isat * (ex - 1.0) + gRev * v, isat / nVt * ex + gRev);
  }
  var vj = v < 0.0 ? v : math.min(v, 0.8);
  for (var it = 0; it < 80; it++) {
    final ex = _expc(vj / nVt);
    final f = isat * (ex - 1.0) + (vj - v) / rs;
    final df = isat / nVt * ex + 1.0 / rs;
    var step = f / df;
    if (step > 0.3) step = 0.3;
    if (step < -0.3) step = -0.3;
    vj -= step;
    if (step.abs() < 1e-12) break;
  }
  final ex = _expc(vj / nVt);
  final gd = isat / nVt * ex;
  final i = (v - vj) / rs + gRev * v;
  final g = gd / (1.0 + gd * rs) + gRev;
  return _Diode(i, g);
}

/// Trapezoidal capacitor companion state.
class LiveCapState {
  double vPrev = 0.0;
  double iPrev = 0.0;
  bool trap = false;

  double g(double c, double dt) => (trap ? 2.0 : 1.0) * c / dt;

  void stamp(
    List<List<double>> A,
    List<double> b,
    int a,
    int cn,
    double c,
    double dt,
  ) {
    if (dt <= 0.0) return;
    final gc = g(c, dt);
    stampConductance(A, a, cn, gc);
    stampInjection(b, cn, a, gc * vPrev + (trap ? iPrev : 0.0));
  }

  void commit(double c, double v, double dt) {
    if (dt <= 0.0) {
      vPrev = v;
      iPrev = 0.0;
      trap = false;
    } else {
      final gc = g(c, dt);
      final inew = gc * (v - vPrev) - (trap ? iPrev : 0.0);
      iPrev = inew;
      vPrev = v;
      trap = true;
    }
  }

  List<double> save() => [vPrev, iPrev, trap ? 1.0 : 0.0];

  void restore(List<double> s, int offset) {
    if (s.length < offset + 3) return;
    vPrev = s[offset];
    iPrev = s[offset + 1];
    trap = s[offset + 2] > 0.5;
  }
}

// ---------------------------------------------------------------------
// 555 timer
// ---------------------------------------------------------------------

class Live555 extends LiveElement implements EventSource {
  Live555(
    int vcc,
    int gnd,
    int trig,
    int thr,
    int out, {
    int? discharge,
    this.dischargeResistance = 20.0,
    required this.supplyVoltage,
    required this.outputResistance,
    required this.highDrop,
    required this.lowDrop,
    required this.supplyCurrent,
    required bool initialHigh,
  }) : _q = initialHigh,
       _initialHigh = initialHigh,
       super([vcc, gnd, trig, thr, out, ?discharge]);

  /// On-resistance of the open-collector discharge transistor, which
  /// conducts to ground while the output is low.
  final double dischargeResistance;

  bool get _hasDischarge => liveNodes.length > 5;

  final double supplyVoltage;
  final double outputResistance;
  final double highDrop;
  final double lowDrop;
  final double supplyCurrent;
  final bool _initialHigh;
  bool _q;

  bool get outputHigh => _q;

  @override
  String get modelName => '555 timer';

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final vcc = liveNodes[0];
    final gnd = liveNodes[1];
    final trig = liveNodes[2];
    final thr = liveNodes[3];
    final out = liveNodes[4];
    final g = 1.0 / outputResistance;

    stampConductance(A, vcc, gnd, supplyCurrent / supplyVoltage);
    stampConductance(A, trig, gnd, 1e-9);
    stampConductance(A, thr, gnd, 1e-9);
    if (_hasDischarge) {
      stampConductance(A, liveNodes[5], gnd, _q ? 1e-9 : 1 / dischargeResistance);
    }
    if (_q) {
      stampConductance(A, out, vcc, g);
      stampInjection(b, vcc, out, -g * highDrop);
    } else {
      stampConductance(A, out, gnd, g);
      stampInjection(b, gnd, out, g * lowDrop);
    }
  }

  @override
  void commit(Solution s, double dt) {
    final vgnd = s.voltage(liveNodes[1]);
    final vs = s.voltage(liveNodes[0]) - vgnd;
    if (vs < 1.0) {
      _q = false;
      return;
    }
    final hi = vgnd + vs * 2.0 / 3.0;
    final lo = vgnd + vs / 3.0;
    // As in the real part, a low trigger overrides the threshold.
    if (s.voltage(liveNodes[2]) < lo) {
      _q = true;
    } else if (s.voltage(liveNodes[3]) > hi) {
      _q = false;
    }
  }

  @override
  void eventValues(Solution s, List<double> out) {
    final vgnd = s.voltage(liveNodes[1]);
    final vs = s.voltage(liveNodes[0]) - vgnd;
    out.add(
      _q
          ? vgnd + vs * 2.0 / 3.0 - s.voltage(liveNodes[3])
          : s.voltage(liveNodes[2]) - vgnd - vs / 3.0,
    );
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final vcc = s.voltage(liveNodes[0]);
    final gnd = s.voltage(liveNodes[1]);
    final out = s.voltage(liveNodes[4]);
    final g = 1.0 / outputResistance;
    final iq = (vcc - gnd) * supplyCurrent / supplyVoltage;
    final iTrig = (s.voltage(liveNodes[2]) - gnd) * 1e-9;
    final iThr = (s.voltage(liveNodes[3]) - gnd) * 1e-9;
    double iVcc = iq;
    double iGnd = -iq - iTrig - iThr;
    double iOut;
    if (_q) {
      final flow = g * (vcc - highDrop - out); // VCC -> OUT inside the chip
      iVcc += flow;
      iOut = -flow;
    } else {
      final flow = g * (gnd + lowDrop - out); // GND -> OUT inside the chip
      iGnd -= flow;
      iOut = -flow;
    }
    if (!_hasDischarge) return [iVcc, iGnd, iTrig, iThr, iOut];
    final iDis = (s.voltage(liveNodes[5]) - gnd) *
        (_q ? 1e-9 : 1 / dischargeResistance);
    return [iVcc, iGnd - iDis, iTrig, iThr, iOut, iDis];
  }

  @override
  List<double> saveState() => [_q ? 1.0 : 0.0];

  @override
  void restoreState(List<double> state) {
    if (state.length == 1) _q = state[0] > 0.5;
  }

  @override
  void resetState() => _q = _initialHigh;
}

// ---------------------------------------------------------------------
// Linear regulator
// ---------------------------------------------------------------------

class LiveRegulator extends LiveElement implements NonlinearElement {
  LiveRegulator(
    int input,
    int output,
    int ground, {
    required this.setVoltage,
    required this.outputResistance,
    required this.dropout,
    required this.currentLimit,
    required this.quiescentCurrent,
  }) : super([input, output, ground]);

  final double setVoltage;
  final double outputResistance;
  final double dropout;
  final double currentLimit;
  final double quiescentCurrent;

  static const double _wSoft = 0.01;

  @override
  String get modelName => 'linear regulator';

  /// Returns [Vt, dVt/dVin_rel].
  List<double> _target(double vinRel) {
    final h = vinRel - dropout;
    final d = setVoltage - h;
    final sq = math.sqrt(d * d + _wSoft * _wSoft);
    final vt = 0.5 * (setVoltage + h - sq);
    final dvt = 0.5 * (1.0 + d / sq);
    return [vt, dvt];
  }

  /// Returns [Iout, dIout/dx] for x = Vt - Vout_rel.
  List<double> _stage(double x) {
    // Thevenin output: I = x / Rout, so Vout = Vt - Rout*I exactly at light
    // load (and Newton solves it in one step). Only the positive current is
    // limited, through a soft knee that keeps a residual slope (kFold) so
    // the Newton iteration never sees a flat region and flip-flops.
    const kFold = 0.05;
    final u = x / outputResistance;
    final z = u - currentLimit;
    final w = 0.05 * currentLimit;
    final sq = math.sqrt(z * z + w * w);
    final over = 0.5 * (z + sq);
    final overSlope = 0.5 * (1.0 + z / sq);
    final i = u - (1.0 - kFold) * over + 1e-6 * x;
    final di =
        (1.0 - (1.0 - kFold) * overSlope) / outputResistance + 1e-6;
    return [i, di];
  }

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final nin = liveNodes[0];
    final nout = liveNodes[1];
    final ngnd = liveNodes[2];

    stampConductance(A, nin, ngnd, quiescentCurrent / 10.0);

    final vin = liveV(guess, nin);
    final vout = liveV(guess, nout);
    final vgnd = liveV(guess, ngnd);
    final t = _target(vin - vgnd);
    final x = t[0] - (vout - vgnd);
    final st = _stage(x);
    final i0 = st[0];
    final dx = st[1];
    final kin = dx * t[1];
    final kout = -dx;
    final kgnd = dx * (1.0 - t[1]);
    final ieq = i0 - (kin * vin + kout * vout + kgnd * vgnd);
    stampLaw(A, b, nin, nout, [nin, nout, ngnd], [kin, kout, kgnd], ieq);
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final vin = s.voltage(liveNodes[0]);
    final vout = s.voltage(liveNodes[1]);
    final vgnd = s.voltage(liveNodes[2]);
    final t = _target(vin - vgnd);
    final iout = _stage(t[0] - (vout - vgnd))[0];
    final iq = (vin - vgnd) * quiescentCurrent / 10.0;
    return [iout + iq, -iout, -iq];
  }
}

// ---------------------------------------------------------------------
// Battery / electrochemical cell
// ---------------------------------------------------------------------

class LiveBattery extends LiveElement {
  LiveBattery(
    int plus,
    int minus, {
    required this.fullVoltage,
    required this.r0,
    required this.r1,
    required this.c1,
    required this.capacityAh,
    required this.initialSoc,
    required this.timeAcceleration,
  }) : _soc = initialSoc,
       super([plus, minus]);

  final double fullVoltage;
  final double r0;
  final double r1;
  final double c1;
  final double capacityAh;
  final double initialSoc;
  final double timeAcceleration;

  double _soc;
  double _v1 = 0.0;

  double get stateOfCharge => _soc;

  @override
  String get modelName => 'battery';

  @override
  int get extraUnknowns => 1;

  double _emf(double soc) {
    final x = soc.clamp(0.0, 1.0);
    return fullVoltage * (0.9 + 0.1 * x) - 0.25 * fullVoltage * math.exp(-x / 0.05);
  }

  // v1_n = a + c2 * i   (backward Euler of C1*dv1/dt = i - v1/R1)
  double _a(double dt) => _v1 / (1.0 + dt / (r1 * c1));
  double _c2(double dt) => (dt / c1) / (1.0 + dt / (r1 * c1));

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final e = _emf(_soc);
    final rs = dt <= 0.0 ? r0 + r1 : r0 + _c2(dt);
    final rhs = dt <= 0.0 ? e : e + _a(dt);
    stampVoltageBranch(
      A,
      b,
      branchIndex!,
      liveNodes[0],
      liveNodes[1],
      rs,
      rhs,
    );
  }

  @override
  void commit(Solution s, double dt) {
    final i = s.branchCurrent(this);
    if (dt <= 0.0) {
      _v1 = r1 * i;
      return;
    }
    _v1 = _a(dt) + _c2(dt) * i;
    _soc += i * dt * timeAcceleration / (3600.0 * capacityAh);
    if (_soc > 1.0) _soc = 1.0;
    if (_soc < 0.0) _soc = 0.0;
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final i = s.branchCurrent(this);
    return [i, -i];
  }

  @override
  List<double> saveState() => [_soc, _v1];

  @override
  void restoreState(List<double> state) {
    if (state.length != 2) return;
    _soc = state[0];
    _v1 = state[1];
  }

  @override
  void resetState() {
    _soc = initialSoc;
    _v1 = 0.0;
  }
}

// ---------------------------------------------------------------------
// Voltage reference
// ---------------------------------------------------------------------

class LiveVoltageReference extends LiveElement {
  LiveVoltageReference(
    int plus,
    int minus, {
    required this.voltage,
    required this.outputResistance,
    required this.startupTime,
    required this.tempcoPpm,
    required this.temperatureK,
  }) : super([plus, minus]);

  final double voltage;
  final double outputResistance;
  final double startupTime;
  final double tempcoPpm;
  final double temperatureK;

  double _ramp = 1.0;

  @override
  String get modelName => 'voltage reference';

  @override
  int get extraUnknowns => 1;

  double get _target =>
      voltage * _ramp * (1.0 + tempcoPpm * 1e-6 * (temperatureK - 298.15));

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    stampVoltageBranch(
      A,
      b,
      branchIndex!,
      liveNodes[0],
      liveNodes[1],
      outputResistance,
      _target,
    );
  }

  @override
  void commit(Solution s, double dt) {
    if (dt <= 0.0) {
      _ramp = 1.0;
    } else {
      _ramp += (1.0 - _ramp) * (1.0 - math.exp(-dt / startupTime));
      if (_ramp > 0.99999) _ramp = 1.0;
    }
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final i = s.branchCurrent(this);
    return [i, -i];
  }

  @override
  List<double> saveState() => [_ramp];

  @override
  void restoreState(List<double> state) {
    if (state.length == 1) _ramp = state[0];
  }

  @override
  void resetState() => _ramp = 0.0;
}

// ---------------------------------------------------------------------
// State-space block (filters, integrator, differentiator)
// ---------------------------------------------------------------------

class LiveStateSpaceBlock extends LiveElement implements NonlinearElement {
  LiveStateSpaceBlock(
    int input,
    int output,
    int reference, {
    required this.a11,
    required this.a12,
    required this.a21,
    required this.a22,
    required this.b1,
    required this.b2,
    required this.c1,
    required this.c2,
    required this.d,
    required this.inputResistance,
    required this.outputResistance,
    required this.outputLimit,
    required this.stateLimit,
    this.alwaysBackwardEuler = false,
  }) : super([input, output, reference]);

  final double a11, a12, a21, a22, b1, b2, c1, c2, d;
  final double inputResistance;
  final double outputResistance;
  final double outputLimit;
  final double stateLimit;
  final bool alwaysBackwardEuler;

  double _x1 = 0.0;
  double _x2 = 0.0;
  double _up = 0.0;
  bool _trap = false;

  @override
  String get modelName => 'dynamic block';

  @override
  int get extraUnknowns => 1;

  /// [x1_0, x2_0, q1, q2, y0, Kd] for the step of size [dt].
  List<double> _dyn(double dt) {
    if (dt <= 0.0) {
      final det = a11 * a22 - a12 * a21;
      final xq1 = -(a22 * b1 - a12 * b2) / det;
      final xq2 = -(-a21 * b1 + a11 * b2) / det;
      return [0.0, 0.0, xq1, xq2, 0.0, c1 * xq1 + c2 * xq2 + d];
    }
    final useTrap = _trap && !alwaysBackwardEuler;
    final theta = useTrap ? 0.5 : 1.0;
    final h = dt;
    final m11 = 1.0 - h * theta * a11;
    final m12 = -h * theta * a12;
    final m21 = -h * theta * a21;
    final m22 = 1.0 - h * theta * a22;
    final det = m11 * m22 - m12 * m21;
    final p11 = m22 / det;
    final p12 = -m12 / det;
    final p21 = -m21 / det;
    final p22 = m11 / det;
    final hp = h * (1.0 - theta);
    final k1 = _x1 + hp * (a11 * _x1 + a12 * _x2) + hp * b1 * _up;
    final k2 = _x2 + hp * (a21 * _x1 + a22 * _x2) + hp * b2 * _up;
    final x01 = p11 * k1 + p12 * k2;
    final x02 = p21 * k1 + p22 * k2;
    final ht = h * theta;
    final q1 = ht * (p11 * b1 + p12 * b2);
    final q2 = ht * (p21 * b1 + p22 * b2);
    return [x01, x02, q1, q2, c1 * x01 + c2 * x02, c1 * q1 + c2 * q2 + d];
  }

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final nin = liveNodes[0];
    final nout = liveNodes[1];
    final nref = liveNodes[2];

    stampConductance(A, nin, nref, 1.0 / inputResistance);
    stampConductance(A, nref, 0, 1e-6);

    final dyn = _dyn(dt);
    final y0 = dyn[4];
    final kd = dyn[5];
    final vin0 = liveV(guess, nin) - liveV(guess, nref);
    final yl = kd * vin0 + y0;
    final th = liveTanh(yl / outputLimit);
    final yc = outputLimit * th;
    final slope = (1.0 - th * th) * kd;

    final k = branchIndex!;
    if (nout != 0) A[k][nout - 1] += 1.0;
    if (nref != 0) A[k][nref - 1] += -1.0 + slope;
    if (nin != 0) A[k][nin - 1] -= slope;
    A[k][k] -= outputResistance;
    b[k] += yc - slope * vin0;
    stampBranchCurrent(A, k, nout, nref);
  }

  @override
  void commit(Solution s, double dt) {
    final u = s.voltage(liveNodes[0]) - s.voltage(liveNodes[2]);
    final dyn = _dyn(dt);
    var x1 = dyn[0] + dyn[2] * u;
    var x2 = dyn[1] + dyn[3] * u;
    if (x1 > stateLimit) x1 = stateLimit;
    if (x1 < -stateLimit) x1 = -stateLimit;
    if (x2 > stateLimit) x2 = stateLimit;
    if (x2 < -stateLimit) x2 = -stateLimit;
    _x1 = x1;
    _x2 = x2;
    _up = u;
    _trap = dt > 0.0;
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final iin =
        (s.voltage(liveNodes[0]) - s.voltage(liveNodes[2])) / inputResistance;
    final ik = s.branchCurrent(this);
    return [iin, ik, -iin - ik];
  }

  @override
  List<double> saveState() => [_x1, _x2, _up, _trap ? 1.0 : 0.0];

  @override
  void restoreState(List<double> state) {
    if (state.length != 4) return;
    _x1 = state[0];
    _x2 = state[1];
    _up = state[2];
    _trap = state[3] > 0.5;
  }

  @override
  void resetState() {
    _x1 = 0.0;
    _x2 = 0.0;
    _up = 0.0;
    _trap = false;
  }
}

// ---------------------------------------------------------------------
// Diode circuits
// ---------------------------------------------------------------------

const double _kIs = 2.5e-9;
const double _kN = 1.8;
const double _kVt = 0.025852;

class LiveRectifier extends LiveElement implements NonlinearElement {
  LiveRectifier(int anode, int cathode, {required this.rs, required this.gRev})
    : super([anode, cathode]);

  final double rs;
  final double gRev;

  @override
  String get modelName => 'rectifier';

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final a = liveNodes[0];
    final c = liveNodes[1];
    final v0 = liveV(guess, a) - liveV(guess, c);
    final d = _diodeLaw(v0, _kIs, _kN * _kVt, rs, gRev);
    stampLaw(A, b, a, c, [a, c], [d.g, -d.g], d.i - d.g * v0);
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final v = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    final i = _diodeLaw(v, _kIs, _kN * _kVt, rs, gRev).i;
    return [i, -i];
  }
}

class LiveClipper extends LiveElement implements NonlinearElement {
  LiveClipper(
    int signal,
    int reference, {
    required this.level,
    required this.rs,
    required this.side,
  }) : super([signal, reference]);

  final double level;
  final double rs;
  final int side; // +1 positive clip, -1 negative clip, 0 both

  @override
  String get modelName => 'clipper';

  /// Returns [i, g] of the whole clipper at signal-to-reference voltage [v].
  List<double> _eval(double v) {
    var i = 0.0;
    var g = 0.0;
    if (side >= 0) {
      final d = _diodeLaw(v - level, _kIs, _kN * _kVt, rs, 0.0);
      i += d.i;
      g += d.g;
    }
    if (side <= 0) {
      final d = _diodeLaw(-v - level, _kIs, _kN * _kVt, rs, 0.0);
      i -= d.i;
      g += d.g;
    }
    return [i, g];
  }

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final a = liveNodes[0];
    final c = liveNodes[1];
    final v0 = liveV(guess, a) - liveV(guess, c);
    final e = _eval(v0);
    stampLaw(A, b, a, c, [a, c], [e[1], -e[1]], e[0] - e[1] * v0);
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final v = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    final i = _eval(v)[0];
    return [i, -i];
  }
}

class LiveClamper extends LiveElement implements NonlinearElement {
  LiveClamper(
    int input,
    int output, {
    required this.capacitance,
    required this.level,
    required this.rs,
    required this.polarity,
  }) : super([input, output]);

  final double capacitance;
  final double level;
  final double rs;
  final int polarity; // +1: output floor at level, -1: output ceiling

  final LiveCapState _cap = LiveCapState();

  @override
  String get modelName => 'clamper';

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final nin = liveNodes[0];
    final nout = liveNodes[1];
    _cap.stamp(A, b, nin, nout, capacitance, dt);
    stampConductance(A, nout, 0, 1e-9);

    final vout0 = liveV(guess, nout);
    if (polarity >= 0) {
      // diode from the reference (anode) to OUT (cathode)
      final d = _diodeLaw(level - vout0, _kIs, _kN * _kVt, rs, 0.0);
      stampLaw(A, b, 0, nout, [nout], [-d.g], d.i + d.g * vout0);
    } else {
      // diode from OUT (anode) to the reference (cathode)
      final d = _diodeLaw(vout0 - level, _kIs, _kN * _kVt, rs, 0.0);
      stampLaw(A, b, nout, 0, [nout], [d.g], d.i - d.g * vout0);
    }
  }

  @override
  void commit(Solution s, double dt) {
    final v = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    _cap.commit(capacitance, v, dt);
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final i = _cap.iPrev;
    return [i, -i];
  }

  @override
  List<double> saveState() => _cap.save();

  @override
  void restoreState(List<double> state) => _cap.restore(state, 0);

  @override
  void resetState() {
    _cap.vPrev = 0.0;
    _cap.iPrev = 0.0;
    _cap.trap = false;
  }
}

class LivePeakDetector extends LiveElement implements NonlinearElement {
  LivePeakDetector(
    int input,
    int hold, {
    required this.capacitance,
    required this.rs,
    required this.leakConductance,
    required this.initialVoltage,
  }) : super([input, hold]);

  final double capacitance;
  final double rs;
  final double leakConductance;
  final double initialVoltage;

  final LiveCapState _cap = LiveCapState();

  @override
  String get modelName => 'peak detector';

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final nin = liveNodes[0];
    final nout = liveNodes[1];
    _cap.stamp(A, b, nout, 0, capacitance, dt);
    stampConductance(A, nout, 0, leakConductance + 1e-12);

    final v0 = liveV(guess, nin) - liveV(guess, nout);
    final d = _diodeLaw(v0, _kIs, _kN * _kVt, rs, 0.0);
    stampLaw(A, b, nin, nout, [nin, nout], [d.g, -d.g], d.i - d.g * v0);
  }

  @override
  void commit(Solution s, double dt) {
    _cap.commit(capacitance, s.voltage(liveNodes[1]), dt);
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final v = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    final i = _diodeLaw(v, _kIs, _kN * _kVt, rs, 0.0).i;
    return [i, -i];
  }

  @override
  List<double> saveState() => _cap.save();

  @override
  void restoreState(List<double> state) => _cap.restore(state, 0);

  @override
  void resetState() {
    _cap.vPrev = initialVoltage;
    _cap.iPrev = 0.0;
    _cap.trap = false;
  }
}

// ---------------------------------------------------------------------
// Builder, defaults, units
// ---------------------------------------------------------------------

const List<String> kLiveAnalogTypes = [
  'timer555',
  'voltageRegulator',
  'adjustableVoltageRegulator',
  'battery',
  'electrochemicalCell',
  'voltageReference',
  'activeLowPassFilter',
  'activeHighPassFilter',
  'bandPassFilter',
  'bandStopFilter',
  'integrator',
  'differentiator',
  'rectifier',
  'clipper',
  'clamper',
  'peakDetector',
];

LiveStateSpaceBlock _filter(
  List<int> n,
  Map<String, dynamic> p, {
  required double a11,
  double a12 = 0.0,
  double a21 = 0.0,
  double a22 = -1.0,
  required double b1,
  double b2 = 0.0,
  double c1 = 1.0,
  double c2 = 0.0,
  double d = 0.0,
  required double inputResistance,
  required double outputResistance,
  bool integrator = false,
  bool alwaysBackwardEuler = false,
}) {
  final limit = livePositive(p, 'outputLimit', 12.0);
  return LiveStateSpaceBlock(
    n[0],
    n[1],
    n[2],
    a11: a11,
    a12: a12,
    a21: a21,
    a22: a22,
    b1: b1,
    b2: b2,
    c1: c1,
    c2: c2,
    d: d,
    inputResistance: inputResistance,
    outputResistance: outputResistance,
    outputLimit: limit,
    stateLimit: integrator ? limit : limit * 3.0,
    alwaysBackwardEuler: alwaysBackwardEuler,
  );
}

Element? buildLiveAnalog(
  Circuit c,
  String type,
  List<int> n,
  Map<String, dynamic> p,
) {
  LiveElement? e;
  switch (type) {
    case 'timer555':
      final vs = livePositive(p, 'supplyVoltage', 5.0);
      e = Live555(
        n[0],
        n[1],
        n[2],
        n[3],
        n[4],
        discharge: n.length > 5 ? n[5] : null,
        dischargeResistance: livePositive(p, 'dischargeResistance', 20.0),
        supplyVoltage: vs,
        outputResistance: livePositive(p, 'outputResistance', 50.0),
        highDrop: liveParam(p, 'highDrop', 0.1),
        lowDrop: liveParam(p, 'lowDrop', 0.05),
        supplyCurrent: liveParam(p, 'supplyCurrent', 3e-3).abs(),
        initialHigh: liveParam(p, 'outputVoltage', 0.0) > 0.5 * vs,
      );
      break;
    case 'voltageRegulator':
    case 'adjustableVoltageRegulator':
      e = LiveRegulator(
        n[0],
        n[1],
        n[2],
        setVoltage: liveParam(
          p,
          'outputVoltage',
          type == 'voltageRegulator' ? 5.0 : 3.3,
        ),
        outputResistance: livePositive(p, 'outputResistance', 0.1),
        dropout: liveParam(p, 'dropoutVoltage', 2.0),
        currentLimit: livePositive(p, 'currentLimit', 1.0),
        quiescentCurrent: liveParam(p, 'quiescentCurrent', 5e-3).abs(),
      );
      break;
    case 'battery':
      e = LiveBattery(
        n[0],
        n[1],
        fullVoltage: livePositive(p, 'voltage', 9.0),
        r0: livePositive(p, 'internalResistance', 0.5),
        r1: livePositive(p, 'polarizationResistance', 0.1),
        c1: livePositive(p, 'polarizationCapacitance', 2.0),
        capacityAh: livePositive(p, 'capacityAh', 0.5),
        initialSoc: liveParam(p, 'stateOfCharge', 1.0).clamp(0.0, 1.0).toDouble(),
        timeAcceleration: livePositive(p, 'timeAcceleration', 1.0),
      );
      break;
    case 'electrochemicalCell':
      e = LiveBattery(
        n[0],
        n[1],
        fullVoltage: livePositive(p, 'openCircuitVoltage', 1.5),
        r0: livePositive(p, 'internalResistance', 0.2),
        r1: livePositive(p, 'polarizationResistance', 0.1),
        c1: livePositive(p, 'polarizationCapacitance', 2.0),
        capacityAh: livePositive(p, 'capacityAh', 2.5),
        initialSoc: liveParam(p, 'stateOfCharge', 1.0).clamp(0.0, 1.0).toDouble(),
        timeAcceleration: livePositive(p, 'timeAcceleration', 1.0),
      );
      break;
    case 'voltageReference':
      e = LiveVoltageReference(
        n[0],
        n[1],
        voltage: liveParam(p, 'referenceVoltage', 2.5),
        outputResistance: livePositive(p, 'outputResistance', 1.0),
        startupTime: livePositive(p, 'startupTime', 1e-3),
        tempcoPpm: liveParam(p, 'temperatureCoefficientPpm', 20.0),
        temperatureK: livePositive(p, 'temperatureK', 298.15),
      );
      break;
    case 'activeLowPassFilter':
      final r = livePositive(p, 'resistance', 1000.0);
      final cap = livePositive(p, 'capacitance', 159.15e-9);
      final w = 1.0 / (r * cap);
      const q = 0.70710678;
      e = _filter(
        n,
        p,
        a11: 0.0,
        a12: 1.0,
        a21: -w * w,
        a22: -w / q,
        b1: 0.0,
        b2: w * w,
        c1: 1.0,
        inputResistance: livePositive(p, 'dcLeakResistance', 1e9),
        outputResistance: livePositive(p, 'outputResistance', 50.0),
      );
      break;
    case 'activeHighPassFilter':
      final r = livePositive(p, 'loadResistance', 10000.0);
      final cap = livePositive(p, 'capacitance', 15.915e-9);
      final w = 1.0 / (r * cap);
      const q = 0.70710678;
      e = _filter(
        n,
        p,
        a11: 0.0,
        a12: 1.0,
        a21: -w * w,
        a22: -w / q,
        b1: 0.0,
        b2: 1.0,
        c1: -w * w,
        c2: -w / q,
        d: 1.0,
        inputResistance: livePositive(p, 'dcInputResistance', 1e9),
        outputResistance: livePositive(p, 'outputResistance', 50.0),
      );
      break;
    case 'bandPassFilter':
    case 'bandStopFilter':
      final f0 = livePositive(p, 'centerFrequencyHz', 1000.0);
      final q = livePositive(
        p,
        'qualityFactor',
        type == 'bandPassFilter' ? 5.0 : 10.0,
      );
      final w = 2.0 * math.pi * f0;
      final stop = type == 'bandStopFilter';
      e = _filter(
        n,
        p,
        a11: 0.0,
        a12: 1.0,
        a21: -w * w,
        a22: -w / q,
        b1: 0.0,
        b2: 1.0,
        c1: 0.0,
        c2: stop ? -w / q : w / q,
        d: stop ? 1.0 : 0.0,
        inputResistance: livePositive(p, 'inputResistance', 1000.0),
        outputResistance: livePositive(p, 'outputResistance', 1000.0),
      );
      break;
    case 'integrator':
      final rin = livePositive(p, 'inputResistance', 10000.0);
      final cf = livePositive(p, 'feedbackCapacitance', 100e-9);
      final rf = livePositive(p, 'dcFeedbackResistance', 1e9);
      e = _filter(
        n,
        p,
        a11: -1.0 / (rf * cf),
        b1: -1.0 / (rin * cf),
        inputResistance: rin,
        outputResistance: livePositive(p, 'outputResistance', 50.0),
        integrator: true,
      );
      break;
    case 'differentiator':
      final rf = livePositive(p, 'feedbackResistance', 10000.0);
      final cin = livePositive(p, 'inputCapacitance', 10e-9);
      final rs = livePositive(p, 'seriesResistance', 1000.0);
      final tau = rs * cin;
      e = _filter(
        n,
        p,
        a11: -1.0 / tau,
        b1: 1.0 / tau,
        c1: rf / rs,
        d: -rf / rs,
        inputResistance: livePositive(p, 'dcInputResistance', 1e9),
        outputResistance: livePositive(p, 'outputResistance', 50.0),
        alwaysBackwardEuler: true,
      );
      break;
    case 'rectifier':
      e = LiveRectifier(
        n[0],
        n[1],
        rs: livePositive(p, 'forwardResistance', 1.0),
        gRev: 1.0 / livePositive(p, 'reverseResistance', 1e9),
      );
      break;
    case 'clipper':
      final side = liveParam(p, 'clipSide', 1.0);
      e = LiveClipper(
        n[0],
        n[1],
        level: liveParam(p, 'clampVoltage', 0.0),
        rs: livePositive(p, 'equivalentResistance', 100.0),
        side: side > 0.5 ? 1 : (side < -0.5 ? -1 : 0),
      );
      break;
    case 'clamper':
      final pol = liveParam(p, 'polarity', 1.0);
      e = LiveClamper(
        n[0],
        n[1],
        capacitance: livePositive(p, 'couplingCapacitance', 10e-6),
        level: liveParam(p, 'clampVoltage', 0.0),
        rs: livePositive(p, 'equivalentResistance', 100.0),
        polarity: pol < 0.0 ? -1 : 1,
      );
      break;
    case 'peakDetector':
      e = LivePeakDetector(
        n[0],
        n[1],
        capacitance: livePositive(p, 'holdCapacitance', 1e-6),
        rs: livePositive(p, 'diodeResistance', 5.0),
        leakConductance:
            1.0 / livePositive(p, 'leakageResistance', 1e9) +
            1.0 / livePositive(p, 'dischargeResistance', 1e9),
        initialVoltage: liveParam(p, 'heldVoltage', 0.0),
      );
      break;
    default:
      return null;
  }
  c.add(e);
  return e;
}

const Map<String, Map<String, dynamic>> kLiveAnalogDefaults = {
  'timer555': {
    'supplyVoltage': 5.0,
    'outputVoltage': 0.0,
    'outputResistance': 50.0,
    'highDrop': 0.1,
    'lowDrop': 0.05,
    'supplyCurrent': 0.003,
  },
  'voltageRegulator': {
    'outputVoltage': 5.0,
    'outputResistance': 0.1,
    'dropoutVoltage': 2.0,
    'currentLimit': 1.0,
    'quiescentCurrent': 0.005,
  },
  'adjustableVoltageRegulator': {
    'outputVoltage': 3.3,
    'outputResistance': 0.1,
    'dropoutVoltage': 2.0,
    'currentLimit': 1.0,
    'quiescentCurrent': 0.005,
  },
  'battery': {
    'voltage': 9.0,
    'internalResistance': 0.5,
    'polarizationResistance': 0.1,
    'polarizationCapacitance': 2.0,
    'capacityAh': 0.5,
    'stateOfCharge': 1.0,
    'timeAcceleration': 1.0,
  },
  'electrochemicalCell': {
    'openCircuitVoltage': 1.5,
    'internalResistance': 0.2,
    'polarizationResistance': 0.1,
    'polarizationCapacitance': 2.0,
    'capacityAh': 2.5,
    'stateOfCharge': 1.0,
    'timeAcceleration': 1.0,
  },
  'voltageReference': {
    'referenceVoltage': 2.5,
    'outputResistance': 1.0,
    'startupTime': 0.001,
    'temperatureCoefficientPpm': 20.0,
    'temperatureK': 298.15,
  },
  'activeLowPassFilter': {
    'resistance': 1000.0,
    'dcLeakResistance': 1e9,
    'capacitance': 1.5915e-7,
    'outputResistance': 50.0,
  },
  'activeHighPassFilter': {
    'loadResistance': 10000.0,
    'dcInputResistance': 1e9,
    'capacitance': 1.5915e-8,
    'outputResistance': 50.0,
  },
  'bandPassFilter': {
    'inputResistance': 1000.0,
    'outputResistance': 1000.0,
    'bridgeResistance': 10000.0,
    'centerFrequencyHz': 1000.0,
    'qualityFactor': 5.0,
  },
  'bandStopFilter': {
    'inputResistance': 1000.0,
    'outputResistance': 1000.0,
    'bridgeResistance': 100.0,
    'centerFrequencyHz': 1000.0,
    'qualityFactor': 10.0,
  },
  'integrator': {
    'inputResistance': 10000.0,
    'dcFeedbackResistance': 1e9,
    'feedbackCapacitance': 1e-7,
    'outputResistance': 50.0,
  },
  'differentiator': {
    'dcInputResistance': 1e9,
    'feedbackResistance': 10000.0,
    'inputCapacitance': 1e-8,
    'seriesResistance': 1000.0,
    'outputResistance': 50.0,
  },
  'rectifier': {
    'forwardResistance': 1.0,
    'reverseResistance': 1e9,
    'forwardBiased': true,
  },
  'clipper': {
    'clampVoltage': 0.0,
    'equivalentResistance': 100.0,
    'clipSide': 1.0,
  },
  'clamper': {
    'clampVoltage': 0.0,
    'equivalentResistance': 100.0,
    'couplingCapacitance': 1e-5,
    'polarity': 1.0,
  },
  'peakDetector': {
    'heldVoltage': 0.0,
    'leakageResistance': 1e9,
    'holdCapacitance': 1e-6,
    'diodeResistance': 5.0,
    'dischargeResistance': 1e9,
  },
};

const Map<String, String> kLiveAnalogUnits = {
  'highDrop': 'V',
  'lowDrop': 'V',
  'supplyCurrent': 'A',
  'dropoutVoltage': 'V',
  'currentLimit': 'A',
  'quiescentCurrent': 'A',
  'polarizationCapacitance': 'F',
  'capacityAh': 'Ah',
  'startupTime': 's',
  'temperatureCoefficientPpm': 'ppm/K',
  'capacitance': 'F',
  'feedbackCapacitance': 'F',
  'inputCapacitance': 'F',
  'couplingCapacitance': 'F',
  'holdCapacitance': 'F',
  'seriesResistance': 'Ω',
  'diodeResistance': 'Ω',
  'dischargeResistance': 'Ω',
  'centerFrequencyHz': 'Hz',
  'outputLimit': 'V',
};
