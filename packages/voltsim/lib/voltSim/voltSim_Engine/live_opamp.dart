// live_opamp.dart
//
// Op-amp with real external supply pins (engine type 'poweredOpAmp').
//
// Pins (palette order): 0 = non-inverting (+), 1 = inverting (-), 2 = output,
// 3 = V+ (positive supply), 4 = V- (negative supply).
//
// Model (Boyle-style macromodel, one dominant pole):
//   vd  = V(+) - V(-) + Vos
//   u'  = (A0 * vd - u) / tau,   tau = A0 / (2*pi*GBW)       (u is measured
//                                  relative to mid-rail; trapezoid-free
//                                  backward Euler, A-stable for any dt)
//   half = (V+ - V-)/2 - headroom
//   Vtarget = (V+ + V-)/2 + half * tanh(u / half)   (smooth rail limiting
//                                  that follows the REAL supply pins)
//   V(out) - Rout * i(out) = Vtarget
// plus an input resistance between the inputs and a quiescent supply current
// drawn between V+ and V-. Output current is taken from V+ when sourcing and
// returned to V- when sinking (split by a smooth fraction), so the supplies
// really load and sag.
//
// Why a separate part: the fixed-rail op-amps (LM741, TL081 ...) have no
// supply pins, so circuits that need real supply behaviour (single-supply
// biasing, unequal rails, power-up, Wien-bridge / phase-shift oscillators)
// could not be wired. With no supply the output simply sits at mid-rail.
//
// Start-up: the dominant-pole state starts at 0 while the load-time DC solve
// leaves capacitors charged to their DC values, and a small input offset
// voltage (default 0.5 mV, like a real part) is applied, so a marginally
// unstable feedback loop (Wien bridge) always gets a kick and starts to
// oscillate by itself; the tanh limiter then sets the amplitude.
//
// Params (all optional):
//   openLoopGain      A0, V/V          (default 2e5)
//   gbwHz             unity-gain bandwidth, Hz (default 1e6)
//   inputResistance   ohms (default 2e6)
//   outputResistance  ohms (default 75)
//   outputHeadroom    V lost to each rail when saturated (default 1.5)
//   offsetVoltage     V (default 5e-4)
//   quiescentCurrent  A drawn from the supplies at 15 V (default 1.7e-3)

import 'dart:math' as math;

import 'component.dart';
import 'live_base.dart';
import 'mna_solver.dart';

const double _kMinHalf = 1e-3;

class LivePoweredOpAmp extends LiveElement implements NonlinearElement {
  LivePoweredOpAmp(
    int nonInverting,
    int inverting,
    int output,
    int supplyPositive,
    int supplyNegative, {
    this.openLoopGain = 2e5,
    this.gbwHz = 1e6,
    this.inputResistance = 2e6,
    this.outputResistance = 75.0,
    this.outputHeadroom = 1.5,
    this.offsetVoltage = 5e-4,
    this.quiescentCurrent = 1.7e-3,
  }) : super([nonInverting, inverting, output, supplyPositive, supplyNegative]);

  final double openLoopGain;
  final double gbwHz;
  final double inputResistance;
  final double outputResistance;
  final double outputHeadroom;
  final double offsetVoltage;
  final double quiescentCurrent;

  /// Dominant-pole state relative to mid-rail (volts, may exceed the rails).
  double _u = 0.0;

  /// Open-loop gain used for the DC (dt == 0) solve. A full 2e5 makes the
  /// first Newton solve extremely stiff; the transient steps that follow use
  /// the true gain through the pole.
  static const double _dcGainLimit = 2000.0;

  int get _np => liveNodes[0];
  int get _nn => liveNodes[1];
  int get _no => liveNodes[2];
  int get _vp => liveNodes[3];
  int get _vn => liveNodes[4];

  @override
  String get modelName => 'powered op-amp';

  @override
  int get extraUnknowns => 1;

  double get _tau => openLoopGain / (2.0 * math.pi * gbwHz);

  double _alpha(double dt) => dt <= 0.0 ? 1.0 : dt / (_tau + dt);

  double _gainFor(double dt) =>
      dt <= 0.0 ? math.min(openLoopGain, _dcGainLimit) : openLoopGain;

  double _halfSwing(double vp, double vn) {
    final h = (vp - vn) / 2.0 - outputHeadroom;
    return h < _kMinHalf ? _kMinHalf : h;
  }

  bool _halfClamped(double vp, double vn) =>
      (vp - vn) / 2.0 - outputHeadroom < _kMinHalf;

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    // Input resistance between the inputs.
    stampConductance(A, _np, _nn, 1.0 / inputResistance);

    // Quiescent supply current.
    stampConductance(A, _vp, _vn, quiescentCurrent / 15.0);

    final vp0 = liveV(guess, _vp);
    final vn0 = liveV(guess, _vn);
    final vpl0 = liveV(guess, _np);
    final vnl0 = liveV(guess, _nn);
    final vd0 = vpl0 - vnl0 + offsetVoltage;

    final alpha = _alpha(dt);
    final gain = _gainFor(dt);
    final history = dt <= 0.0 ? 0.0 : (1.0 - alpha) * _u;
    final u0 = history + alpha * gain * vd0;

    final half = _halfSwing(vp0, vn0);
    final x = u0 / half;
    final th = liveTanh(x);
    final sech2 = 1.0 - th * th;
    final mid = (vp0 + vn0) / 2.0;
    final t0 = mid + half * th;

    final tvd = sech2 * alpha * gain;
    final c = _halfClamped(vp0, vn0) ? 0.0 : 1.0;
    final dHalfTerm = th - x * sech2;
    final tvp = 0.5 + 0.5 * c * dHalfTerm;
    final tvn = 0.5 - 0.5 * c * dHalfTerm;

    final k = branchIndex!;
    final constant = t0 - tvd * (vpl0 - vnl0) - tvp * vp0 - tvn * vn0;

    if (_no != 0) A[k][_no - 1] += 1.0;
    if (_np != 0) A[k][_np - 1] -= tvd;
    if (_nn != 0) A[k][_nn - 1] += tvd;
    if (_vp != 0) A[k][_vp - 1] -= tvp;
    if (_vn != 0) A[k][_vn - 1] -= tvn;
    A[k][k] -= outputResistance;
    b[k] += constant;

    // Branch current is positive INTO the output pin.
    if (_no != 0) A[_no - 1][k] += 1.0;

    // Output current is supplied by V+ when sourcing (ik < 0) and returned
    // to V- when sinking (ik > 0). The split uses the previous iterate.
    final ik0 = guess == null ? 0.0 : guess.branchCurrent(this);
    final s = liveSigmoid(-ik0 / 1e-3);
    // Current entering the amplifier through V+ is  -s * ik ; through V- it
    // is -(1 - s) * ik.  Rows are "current leaving the node".
    if (_vp != 0) A[_vp - 1][k] += -s;
    if (_vn != 0) A[_vn - 1][k] += -(1.0 - s);
  }

  @override
  void commit(Solution s, double dt) {
    // The load-time DC solve does not seed the pole state (see header).
    if (dt <= 0.0) return;
    final vp = s.voltage(_vp);
    final vn = s.voltage(_vn);
    final vd = s.voltage(_np) - s.voltage(_nn) + offsetVoltage;
    final alpha = _alpha(dt);
    var u = (1.0 - alpha) * _u + alpha * openLoopGain * vd;
    final limit = 4.0 * _halfSwing(vp, vn);
    if (u > limit) u = limit;
    if (u < -limit) u = -limit;
    _u = u;
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final vin = s.voltage(_np) - s.voltage(_nn);
    final inputCurrent = vin / inputResistance;
    final ik = s.branchCurrent(this);
    final frac = liveSigmoid(-ik / 1e-3);
    final iq = (s.voltage(_vp) - s.voltage(_vn)) * quiescentCurrent / 15.0;
    // Into-component currents. Output pin: ik. Supplies: quiescent plus the
    // share of the output current; the total is zero by construction.
    final intoVp = iq - frac * ik;
    final intoVn = -iq - (1.0 - frac) * ik;
    return [inputCurrent, -inputCurrent, ik, intoVp, intoVn];
  }

  @override
  List<double> saveState() => [_u];

  @override
  void restoreState(List<double> state) {
    if (state.length == 1 && state[0].isFinite) _u = state[0];
  }

  @override
  void resetState() {
    _u = 0.0;
  }
}

/// Builds engine type 'poweredOpAmp'. Returns null for any other type.
Element? buildLiveOpAmp(
  Circuit c,
  String type,
  List<int> n,
  Map<String, dynamic> p,
) {
  if (type != 'poweredOpAmp') return null;
  final e = LivePoweredOpAmp(
    n[0],
    n[1],
    n[2],
    n[3],
    n[4],
    openLoopGain: livePositive(p, 'openLoopGain', 2e5),
    gbwHz: livePositive(p, 'gbwHz', 1e6),
    inputResistance: livePositive(p, 'inputResistance', 2e6),
    outputResistance: livePositive(p, 'outputResistance', 75.0),
    outputHeadroom: liveParam(p, 'outputHeadroom', 1.5),
    offsetVoltage: liveParam(p, 'offsetVoltage', 5e-4),
    quiescentCurrent: liveParam(p, 'quiescentCurrent', 1.7e-3),
  );
  c.add(e);
  return e;
}

const Map<String, dynamic> kLivePoweredOpAmpDefaults = {
  'openLoopGain': 200000.0,
  'gbwHz': 1e6,
  'inputResistance': 2e6,
  'outputResistance': 75.0,
  'outputHeadroom': 1.5,
  'offsetVoltage': 5e-4,
  'quiescentCurrent': 1.7e-3,
};
