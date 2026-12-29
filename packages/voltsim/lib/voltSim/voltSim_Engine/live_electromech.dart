// live_electromech.dart
//
// Live (stateful) models of coils, relays, motors, generators, switches and
// protection devices. They replace the old frozen resistor equivalents.
//
//   electromagneticCoil / solenoid / electromagneticActuator  [a, b]
//       winding R + L. Solenoid and actuator have a plunger that pulls in when
//       the current exceeds `pullInCurrent`; inductance rises as it seats
//       (flux-based companion model, so the classic current dip appears).
//   relay  [coil a, coil b, contact a, contact b]
//       coil R + L, armature with operate/release lag and pull-in/drop-out
//       current hysteresis, contact conductance blends between open/closed.
//   dcMotor  [a, b]
//       armature R + L, back-EMF Ke*w, torque Kt*i, rotor inertia and friction,
//       mechanics solved implicitly inside the electrical equation.
//   acMotor  [a, b]
//       series R + L whose resistance falls as the rotor spins up (inrush).
//   generator  [+, -]
//       EMF scales with a spin-up state; DC (frequencyHz = 0) or AC.
//   magneticCore / saturableReactor  [a, b]
//       nonlinear inductor psi = L0 * Isat * atan(i / Isat) with winding R.
//   analogSwitch / voltageControlledSwitch / currentControlledSwitch
//       [a, b, control]  smooth, hysteretic switch driven by the control pin.
//   fuse / circuitBreaker  [a, b]
//       I^2*t heating; the fuse opens permanently, the breaker trips (and the
//       UI `closed` handle re-arms it).
//
// All states advance in commit(); stamps are side-effect free.

import 'dart:math' as math;

import 'component.dart';
import 'live_base.dart';
import 'mna_solver.dart';

/// Companion state of an inductive branch (flux based, trapezoidal rule with
/// backward Euler on the first step after a (re)start).
class LiveRlState {
  double psiPrev = 0.0;
  double vLPrev = 0.0;
  bool trap = false;

  double _m() => trap ? 2.0 : 1.0;

  /// Series resistance seen by the KVL row for winding resistance [r] and
  /// (differential) inductance [l].
  double seriesR(double r, double l, double dt) =>
      dt <= 0.0 ? r : r + _m() * l / dt;

  /// Right-hand side for a LINEAR inductor (psi = l * i).
  double rhs(double dt) {
    if (dt <= 0.0) return 0.0;
    return -(_m() / dt) * psiPrev - (trap ? vLPrev : 0.0);
  }

  /// Right-hand side when the flux is linearised as psi0 + ld*(i - i0).
  double rhsLinearised(double dt, double psi0, double ld, double i0) {
    if (dt <= 0.0) return 0.0;
    return (_m() / dt) * (psi0 - ld * i0 - psiPrev) - (trap ? vLPrev : 0.0);
  }

  void commit(double psi, double vL, double dt) {
    psiPrev = psi;
    if (dt <= 0.0) {
      vLPrev = 0.0;
      trap = false;
    } else {
      vLPrev = vL;
      trap = true;
    }
  }

  List<double> save() => [psiPrev, vLPrev, trap ? 1.0 : 0.0];

  void restore(List<double> s, int offset) {
    if (s.length < offset + 3) return;
    psiPrev = s[offset];
    vLPrev = s[offset + 1];
    trap = s[offset + 2] > 0.5;
  }

  void reset() {
    psiPrev = 0.0;
    vLPrev = 0.0;
    trap = false;
  }
}

// ---------------------------------------------------------------------
// Coil / solenoid / actuator
// ---------------------------------------------------------------------

class LiveCoil extends LiveElement {
  LiveCoil(
    int a,
    int b, {
    required this.resistance,
    required this.inductance,
    this.hasPlunger = false,
    this.inductanceRatio = 3.0,
    this.pullInCurrent = 0.1,
    this.mechanicalTime = 0.02,
  }) : super([a, b]);

  final double resistance;
  final double inductance;
  final bool hasPlunger;
  final double inductanceRatio;
  final double pullInCurrent;
  final double mechanicalTime;

  final LiveRlState _rl = LiveRlState();
  double _x = 0.0; // plunger position 0 (out) .. 1 (seated)
  bool _pulled = false;

  @override
  String get modelName => 'coil';

  @override
  int get extraUnknowns => 1;

  double get plungerPosition => _x;

  double get _l => hasPlunger
      ? inductance * (1.0 + (inductanceRatio - 1.0) * _x)
      : inductance;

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
      _rl.seriesR(resistance, _l, dt),
      _rl.rhs(dt),
    );
  }

  @override
  void commit(Solution s, double dt) {
    final i = s.branchCurrent(this);
    final vab = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    final l = _l;
    _rl.commit(l * i, vab - resistance * i, dt);
    if (hasPlunger) {
      final mag = i.abs();
      if (mag >= pullInCurrent) {
        _pulled = true;
      } else if (mag <= 0.4 * pullInCurrent) {
        _pulled = false;
      }
      final target = _pulled ? 1.0 : 0.0;
      if (dt <= 0.0) {
        _x = target;
      } else {
        _x += (target - _x) * (1.0 - math.exp(-dt / mechanicalTime));
      }
    }
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final i = s.branchCurrent(this);
    return [i, -i];
  }

  @override
  List<double> saveState() => [..._rl.save(), _x, _pulled ? 1.0 : 0.0];

  @override
  void restoreState(List<double> state) {
    if (state.length != 5) return;
    _rl.restore(state, 0);
    _x = state[3];
    _pulled = state[4] > 0.5;
  }

  @override
  void resetState() {
    _rl.reset();
    _x = 0.0;
    _pulled = false;
  }
}

// ---------------------------------------------------------------------
// Relay
// ---------------------------------------------------------------------

class LiveRelay extends LiveElement implements EventSource {
  LiveRelay(
    int coilA,
    int coilB,
    int contactA,
    int contactB, {
    required this.coilResistance,
    required this.coilInductance,
    required this.contactResistance,
    required this.openResistance,
    required this.pullInCurrent,
    required this.dropOutCurrent,
    required this.operateTime,
    required this.releaseTime,
    this.forcedClosed = false,
  }) : super([coilA, coilB, contactA, contactB]);

  final double coilResistance;
  final double coilInductance;
  final double contactResistance;
  final double openResistance;
  final double pullInCurrent;
  final double dropOutCurrent;
  final double operateTime;
  final double releaseTime;
  final bool forcedClosed;

  final LiveRlState _rl = LiveRlState();
  double _x = 0.0; // armature position
  bool _energised = false;

  @override
  String get modelName => 'relay';

  @override
  int get extraUnknowns => 1;

  double get armaturePosition => _x;

  double get _contactConductance {
    final x = forcedClosed ? 1.0 : _x;
    final openR = math.min(openResistance, 1e9);
    return liveLogMix(1.0 / openR, 1.0 / contactResistance, x);
  }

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
      _rl.seriesR(coilResistance, coilInductance, dt),
      _rl.rhs(dt),
    );
    stampConductance(A, liveNodes[2], liveNodes[3], _contactConductance);
  }

  @override
  void eventValues(Solution s, List<double> out) {
    final i = s.branchCurrent(this).abs();
    out.add(_energised ? i - dropOutCurrent : pullInCurrent - i);
  }

  @override
  void commit(Solution s, double dt) {
    final i = s.branchCurrent(this);
    final vab = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    _rl.commit(coilInductance * i, vab - coilResistance * i, dt);
    final mag = i.abs();
    if (mag >= pullInCurrent) {
      _energised = true;
    } else if (mag <= dropOutCurrent) {
      _energised = false;
    }
    final target = _energised ? 1.0 : 0.0;
    if (dt <= 0.0) {
      _x = target;
    } else {
      final tau = _energised ? operateTime : releaseTime;
      _x += (target - _x) * (1.0 - math.exp(-dt / tau));
    }
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final i = s.branchCurrent(this);
    final ic =
        (s.voltage(liveNodes[2]) - s.voltage(liveNodes[3])) *
        _contactConductance;
    return [i, -i, ic, -ic];
  }

  @override
  List<double> saveState() => [..._rl.save(), _x, _energised ? 1.0 : 0.0];

  @override
  void restoreState(List<double> state) {
    if (state.length != 5) return;
    _rl.restore(state, 0);
    _x = state[3];
    _energised = state[4] > 0.5;
  }

  @override
  void resetState() {
    _rl.reset();
    _x = 0.0;
    _energised = false;
  }
}

// ---------------------------------------------------------------------
// DC motor
// ---------------------------------------------------------------------

class LiveDcMotor extends LiveElement {
  LiveDcMotor(
    int a,
    int b, {
    required this.resistance,
    required this.inductance,
    required this.torqueConstant,
    required this.inertia,
    required this.friction,
    required this.loadTorque,
    required this.fixedBackEmf,
  }) : super([a, b]);

  final double resistance;
  final double inductance;
  final double torqueConstant; // V*s/rad == N*m/A
  final double inertia;
  final double friction;
  final double loadTorque;
  final double fixedBackEmf;

  final LiveRlState _rl = LiveRlState();
  double _omega = 0.0;

  @override
  String get modelName => 'dc motor';

  @override
  int get extraUnknowns => 1;

  double get speedRadPerSec => _omega;
  double get rpm => _omega * 60.0 / (2.0 * math.pi);

  // omega_n = c1 + c2 * i_n  (implicit Euler of the mechanical equation)
  double _c1(double dt) {
    final d = 1.0 + dt * friction / inertia;
    return (_omega - dt * loadTorque / inertia) / d;
  }

  double _c2(double dt) {
    final d = 1.0 + dt * friction / inertia;
    return dt * torqueConstant / inertia / d;
  }

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    double rSeries;
    double e;
    if (dt <= 0.0) {
      // DC steady state: Kt*i = B*w + Tl  ->  w = (Kt*i - Tl)/B
      final bf = math.max(friction, 1e-6);
      rSeries = resistance + torqueConstant * torqueConstant / bf;
      e = fixedBackEmf - torqueConstant * loadTorque / bf;
    } else {
      rSeries =
          _rl.seriesR(resistance, inductance, dt) +
          torqueConstant * _c2(dt);
      e = _rl.rhs(dt) + torqueConstant * _c1(dt) + fixedBackEmf;
    }
    stampVoltageBranch(
      A,
      b,
      branchIndex!,
      liveNodes[0],
      liveNodes[1],
      rSeries,
      e,
    );
  }

  @override
  void commit(Solution s, double dt) {
    final i = s.branchCurrent(this);
    final vab = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    if (dt <= 0.0) {
      final bf = math.max(friction, 1e-6);
      _omega = (torqueConstant * i - loadTorque) / bf;
    } else {
      _omega = _c1(dt) + _c2(dt) * i;
    }
    // Speed cannot reverse through friction alone; keep it finite.
    if (!_omega.isFinite) _omega = 0.0;
    _rl.commit(inductance * i, vab - resistance * i - _backEmf(), dt);
  }

  double _backEmf() => torqueConstant * _omega + fixedBackEmf;

  @override
  List<double> terminalCurrents(Solution s) {
    final i = s.branchCurrent(this);
    return [i, -i];
  }

  @override
  List<double> saveState() => [..._rl.save(), _omega];

  @override
  void restoreState(List<double> state) {
    if (state.length != 4) return;
    _rl.restore(state, 0);
    _omega = state[3];
  }

  @override
  void resetState() {
    _rl.reset();
    _omega = 0.0;
  }
}

// ---------------------------------------------------------------------
// AC motor
// ---------------------------------------------------------------------

class LiveAcMotor extends LiveElement {
  LiveAcMotor(
    int a,
    int b, {
    required this.runResistance,
    required this.inductance,
    required this.startVoltage,
    required this.spinUpTime,
    required this.lockedResistanceRatio,
  }) : super([a, b]);

  final double runResistance;
  final double inductance;
  final double startVoltage;
  final double spinUpTime;
  final double lockedResistanceRatio;

  final LiveRlState _rl = LiveRlState();
  double _speed = 0.0; // 0 standstill .. 1 running
  double _vAvg = 0.0; // smoothed |v|

  @override
  String get modelName => 'ac motor';

  @override
  int get extraUnknowns => 1;

  double get speedFraction => _speed;

  double get _r =>
      runResistance *
      (lockedResistanceRatio + (1.0 - lockedResistanceRatio) * _speed);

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
      _rl.seriesR(_r, inductance, dt),
      _rl.rhs(dt),
    );
  }

  @override
  void commit(Solution s, double dt) {
    final i = s.branchCurrent(this);
    final vab = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    _rl.commit(inductance * i, vab - _r * i, dt);
    if (dt <= 0.0) {
      _vAvg = vab.abs();
      _speed = _vAvg >= startVoltage ? 1.0 : 0.0;
    } else {
      _vAvg += (vab.abs() - _vAvg) * (1.0 - math.exp(-dt / 0.02));
      final up = _vAvg >= startVoltage;
      final tau = up ? spinUpTime : spinUpTime * 3.0;
      _speed += ((up ? 1.0 : 0.0) - _speed) * (1.0 - math.exp(-dt / tau));
    }
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final i = s.branchCurrent(this);
    return [i, -i];
  }

  @override
  List<double> saveState() => [..._rl.save(), _speed, _vAvg];

  @override
  void restoreState(List<double> state) {
    if (state.length != 5) return;
    _rl.restore(state, 0);
    _speed = state[3];
    _vAvg = state[4];
  }

  @override
  void resetState() {
    _rl.reset();
    _speed = 0.0;
    _vAvg = 0.0;
  }
}

// ---------------------------------------------------------------------
// Generator
// ---------------------------------------------------------------------

class LiveGenerator extends LiveElement implements TimeDependentElement {
  LiveGenerator(
    int plus,
    int minus, {
    required this.emf,
    required this.resistance,
    required this.inductance,
    required this.frequencyHz,
    required this.spinUpTime,
  }) : super([plus, minus]);

  final double emf;
  final double resistance;
  final double inductance;
  final double frequencyHz;
  final double spinUpTime;

  final LiveRlState _rl = LiveRlState();
  double _speed = 1.0;
  double _time = 0.0;

  @override
  String get modelName => 'generator';

  @override
  int get extraUnknowns => 1;

  @override
  void setTime(double t) => _time = t;

  double _emfAt(double speed) {
    if (frequencyHz > 0.0) {
      return emf * speed * math.sin(2.0 * math.pi * frequencyHz * speed * _time);
    }
    return emf * speed;
  }

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    // Speed advances in commit(); use the committed value for this step.
    final e = _emfAt(_speed);
    stampVoltageBranch(
      A,
      b,
      branchIndex!,
      liveNodes[0],
      liveNodes[1],
      _rl.seriesR(resistance, inductance, dt),
      _rl.rhs(dt) + e,
    );
  }

  @override
  void commit(Solution s, double dt) {
    final i = s.branchCurrent(this);
    final vab = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    final e = _emfAt(_speed);
    _rl.commit(inductance * i, vab - resistance * i - e, dt);
    if (dt > 0.0 && _speed < 1.0) {
      _speed += (1.0 - _speed) * (1.0 - math.exp(-dt / spinUpTime));
      if (_speed > 0.9999) _speed = 1.0;
    }
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final i = s.branchCurrent(this);
    return [i, -i];
  }

  @override
  List<double> saveState() => [..._rl.save(), _speed];

  @override
  void restoreState(List<double> state) {
    if (state.length != 4) return;
    _rl.restore(state, 0);
    _speed = state[3];
  }

  @override
  void resetState() {
    _rl.reset();
    _speed = 0.0;
  }
}

// ---------------------------------------------------------------------
// Saturable inductor (magnetic core / saturable reactor)
// ---------------------------------------------------------------------

class LiveSaturableInductor extends LiveElement implements NonlinearElement {
  LiveSaturableInductor(
    int a,
    int b, {
    required this.resistance,
    required this.inductance,
    required this.saturationCurrent,
    required this.coreLossResistance,
  }) : super([a, b]);

  final double resistance;
  final double inductance; // unsaturated L0
  final double saturationCurrent;
  final double coreLossResistance;

  final LiveRlState _rl = LiveRlState();

  @override
  String get modelName => 'saturable inductor';

  @override
  int get extraUnknowns => 1;

  double _psi(double i) =>
      inductance * saturationCurrent * math.atan(i / saturationCurrent);

  double _ld(double i) {
    final r = i / saturationCurrent;
    return inductance / (1.0 + r * r);
  }

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    stampConductance(
      A,
      liveNodes[0],
      liveNodes[1],
      1.0 / coreLossResistance,
    );
    final i0 = guess == null ? 0.0 : guess.branchCurrent(this);
    final ld = _ld(i0);
    stampVoltageBranch(
      A,
      b,
      branchIndex!,
      liveNodes[0],
      liveNodes[1],
      _rl.seriesR(resistance, ld, dt),
      _rl.rhsLinearised(dt, _psi(i0), ld, i0),
    );
  }

  @override
  void commit(Solution s, double dt) {
    final i = s.branchCurrent(this);
    final vab = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    _rl.commit(_psi(i), vab - resistance * i, dt);
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final i = s.branchCurrent(this);
    final iLoss =
        (s.voltage(liveNodes[0]) - s.voltage(liveNodes[1])) /
        coreLossResistance;
    return [i + iLoss, -(i + iLoss)];
  }

  @override
  List<double> saveState() => _rl.save();

  @override
  void restoreState(List<double> state) => _rl.restore(state, 0);

  @override
  void resetState() => _rl.reset();
}

// ---------------------------------------------------------------------
// Controlled switch
// ---------------------------------------------------------------------

class LiveControlledSwitch extends LiveElement
    implements NonlinearElement, EventSource {
  LiveControlledSwitch(
    int a,
    int b,
    int control, {
    required this.onResistance,
    required this.offResistance,
    required this.onThreshold,
    required this.offThreshold,
    this.senseResistance = 0.0,
    this.forcedOn = false,
  }) : super([a, b, control]);

  final double onResistance;
  final double offResistance;
  final double onThreshold;
  final double offThreshold;

  /// > 0 for the current-controlled variant: control current is
  /// V(control) / senseResistance and the thresholds are in amps.
  final double senseResistance;
  final bool forcedOn;

  bool _latched = false;

  @override
  String get modelName => 'controlled switch';

  double get _gOn => 1.0 / onResistance;
  double get _gOff => 1.0 / math.min(offResistance, 1e9);
  double get _width => math.max((onThreshold - offThreshold).abs() / 6.0, 1e-9);

  double _measure(double vc) =>
      senseResistance > 0.0 ? vc / senseResistance : vc;

  double _blend(double measure) {
    final thr = _latched ? offThreshold : onThreshold;
    return liveSigmoid((measure - thr) / _width);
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
    final ctl = liveNodes[2];

    // Control input loading.
    if (senseResistance > 0.0) {
      stampConductance(A, ctl, 0, 1.0 / senseResistance);
    } else {
      stampConductance(A, ctl, 0, 1e-9);
    }

    final vc0 = liveV(guess, ctl);
    final vab0 = liveV(guess, a) - liveV(guess, c);
    final m0 = _measure(vc0);
    final s = forcedOn ? 1.0 : _blend(m0);
    final g = liveLogMix(_gOff, _gOn, s);
    final lnRatio = math.log(_gOn) - math.log(_gOff);
    double kc = 0.0;
    if (!forcedOn) {
      final dsdm = s * (1.0 - s) / _width;
      final dmdv = senseResistance > 0.0 ? 1.0 / senseResistance : 1.0;
      kc = vab0 * g * lnRatio * dsdm * dmdv;
    }
    // i = g * vab flows a -> c.
    stampLaw(A, b, a, c, [a, c, ctl], [g, -g, kc], -kc * vc0);
  }

  @override
  void eventValues(Solution s, List<double> out) {
    if (forcedOn) return;
    final m = _measure(s.voltage(liveNodes[2]));
    out.add(_latched ? m - offThreshold : onThreshold - m);
  }

  @override
  void commit(Solution s, double dt) {
    final m = _measure(s.voltage(liveNodes[2]));
    if (m >= onThreshold) {
      _latched = true;
    } else if (m <= offThreshold) {
      _latched = false;
    }
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final vc = s.voltage(liveNodes[2]);
    final m = _measure(vc);
    final sBlend = forcedOn ? 1.0 : _blend(m);
    final g = liveLogMix(_gOff, _gOn, sBlend);
    final i = (s.voltage(liveNodes[0]) - s.voltage(liveNodes[1])) * g;
    final ictl = senseResistance > 0.0 ? vc / senseResistance : vc * 1e-9;
    return [i, -i, ictl];
  }

  @override
  List<double> saveState() => [_latched ? 1.0 : 0.0];

  @override
  void restoreState(List<double> state) {
    if (state.length == 1) _latched = state[0] > 0.5;
  }

  @override
  void resetState() => _latched = false;
}

// ---------------------------------------------------------------------
// Fuse and circuit breaker
// ---------------------------------------------------------------------

class LiveProtection extends LiveElement {
  LiveProtection(
    int a,
    int b, {
    required this.isBreaker,
    required this.onResistance,
    required this.offResistance,
    required this.ratedCurrent,
    required this.coolingTime,
    required this.instantCurrent,
    required this.armed,
    this.startOpen = false,
  }) : super([a, b]) {
    _open = startOpen || !armed;
  }

  final bool isBreaker;
  final double onResistance;
  final double offResistance;
  final double ratedCurrent;
  final double coolingTime;
  final double instantCurrent;

  /// False when the UI handle holds a breaker open.
  final bool armed;
  final bool startOpen;

  double _heat = 0.0; // A^2*s
  bool _open = false;

  bool get isOpen => _open;

  @override
  String get modelName => isBreaker ? 'circuit breaker' : 'fuse';

  double get _meltHeat {
    final threshold = 1.5 * ratedCurrent;
    return threshold * threshold * coolingTime;
  }

  @override
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) {
    final r = _open ? math.min(offResistance, 1e9) : onResistance;
    stampConductance(A, liveNodes[0], liveNodes[1], 1.0 / r);
  }

  @override
  void commit(Solution s, double dt) {
    if (_open) return;
    final vab = s.voltage(liveNodes[0]) - s.voltage(liveNodes[1]);
    final i = vab / onResistance;
    if (dt <= 0.0) return;
    _heat += dt * (i * i - _heat / coolingTime);
    if (_heat < 0.0) _heat = 0.0;
    if (_heat >= _meltHeat || (isBreaker && i.abs() >= instantCurrent)) {
      _open = true;
    }
  }

  @override
  List<double> terminalCurrents(Solution s) {
    final r = _open ? math.min(offResistance, 1e9) : onResistance;
    final i = (s.voltage(liveNodes[0]) - s.voltage(liveNodes[1])) / r;
    return [i, -i];
  }

  @override
  List<double> saveState() => [_heat, _open ? 1.0 : 0.0];

  @override
  void restoreState(List<double> state) {
    if (state.length != 2) return;
    _heat = state[0];
    // A tripped breaker re-arms on any rebuild (toggling the UI handle
    // rebuilds the circuit); a blown fuse stays blown.
    _open = (!isBreaker && state[1] > 0.5) || !armed || startOpen;
  }

  @override
  void resetState() {
    _heat = 0.0;
    _open = startOpen || !armed;
  }
}

// ---------------------------------------------------------------------
// Builder, defaults, pins, units
// ---------------------------------------------------------------------

const List<String> kLiveElectromechTypes = [
  'relay',
  'electromagneticCoil',
  'solenoid',
  'electromagneticActuator',
  'dcMotor',
  'acMotor',
  'generator',
  'magneticCore',
  'saturableReactor',
  'analogSwitch',
  'voltageControlledSwitch',
  'currentControlledSwitch',
  'fuse',
  'circuitBreaker',
];

Element? buildLiveElectromech(
  Circuit c,
  String type,
  List<int> n,
  Map<String, dynamic> p,
) {
  LiveElement? e;
  switch (type) {
    case 'relay':
      e = LiveRelay(
        n[0],
        n[1],
        n[2],
        n[3],
        coilResistance: livePositive(p, 'coilResistance', 120.0),
        coilInductance: livePositive(p, 'coilInductance', 0.05),
        contactResistance: livePositive(p, 'contactResistance', 0.05),
        openResistance: livePositive(p, 'openResistance', 1e9),
        pullInCurrent: livePositive(p, 'pullInCurrent', 0.03),
        dropOutCurrent: livePositive(p, 'dropOutCurrent', 0.01),
        operateTime: livePositive(p, 'operateTime', 5e-3),
        releaseTime: livePositive(p, 'releaseTime', 3e-3),
        forcedClosed: liveFlag(p, 'closed'),
      );
      break;
    case 'electromagneticCoil':
    case 'solenoid':
    case 'electromagneticActuator':
      final plunger = type != 'electromagneticCoil';
      e = LiveCoil(
        n[0],
        n[1],
        resistance: livePositive(p, 'windingResistance', 20.0),
        inductance: livePositive(p, 'inductance', 0.05),
        hasPlunger: plunger,
        inductanceRatio: livePositive(p, 'inductanceRatio', 3.0),
        pullInCurrent: livePositive(p, 'pullInCurrent', 0.1),
        mechanicalTime: livePositive(p, 'mechanicalTime', 0.02),
      );
      break;
    case 'dcMotor':
      e = LiveDcMotor(
        n[0],
        n[1],
        resistance: livePositive(p, 'armatureResistance', 2.0),
        inductance: livePositive(p, 'armatureInductance', 2e-3),
        torqueConstant: livePositive(p, 'torqueConstant', 0.05),
        inertia: livePositive(p, 'rotorInertia', 1e-4),
        friction: liveParam(p, 'viscousFriction', 1e-5).abs(),
        loadTorque: liveParam(p, 'loadTorque', 0.0),
        fixedBackEmf: liveParam(p, 'backEmfVolts', 0.0),
      );
      break;
    case 'acMotor':
      e = LiveAcMotor(
        n[0],
        n[1],
        runResistance: livePositive(p, 'equivalentResistance', 20.0),
        inductance: livePositive(p, 'inductance', 0.05),
        startVoltage: livePositive(p, 'startVoltage', 5.0),
        spinUpTime: livePositive(p, 'spinUpTime', 0.3),
        lockedResistanceRatio: livePositive(p, 'lockedResistanceRatio', 0.35),
      );
      break;
    case 'generator':
      e = LiveGenerator(
        n[0],
        n[1],
        emf: liveParam(p, 'generatedVoltage', 12.0),
        resistance: livePositive(p, 'internalResistance', 1.0),
        inductance: livePositive(p, 'armatureInductance', 1e-3),
        frequencyHz: liveParam(p, 'frequencyHz', 0.0),
        spinUpTime: livePositive(p, 'spinUpTime', 0.02),
      );
      break;
    case 'magneticCore':
    case 'saturableReactor':
      final reactor = type == 'saturableReactor';
      e = LiveSaturableInductor(
        n[0],
        n[1],
        resistance: livePositive(p, 'equivalentResistance', 100.0),
        inductance: livePositive(p, 'unsaturatedInductance', reactor ? 1.0 : 0.5),
        saturationCurrent: livePositive(
          p,
          'saturationCurrent',
          reactor ? 0.02 : 0.05,
        ),
        coreLossResistance: livePositive(p, 'coreLossResistance', 1e6),
      );
      break;
    case 'analogSwitch':
    case 'voltageControlledSwitch':
    case 'currentControlledSwitch':
      final current = type == 'currentControlledSwitch';
      final defOn = current ? 0.005 : (type == 'analogSwitch' ? 2.5 : 1.0);
      final defOff = current ? 0.002 : (type == 'analogSwitch' ? 1.5 : 0.5);
      e = LiveControlledSwitch(
        n[0],
        n[1],
        n[2],
        onResistance: livePositive(p, 'onResistance', 10.0),
        offResistance: livePositive(p, 'offResistance', 1e12),
        onThreshold: liveParam(p, 'onThreshold', defOn),
        offThreshold: liveParam(p, 'offThreshold', defOff),
        senseResistance: current ? livePositive(p, 'senseResistance', 100.0) : 0.0,
        forcedOn: liveFlag(p, 'closed'),
      );
      break;
    case 'fuse':
      e = LiveProtection(
        n[0],
        n[1],
        isBreaker: false,
        onResistance: livePositive(p, 'onResistance', 1e-3),
        offResistance: livePositive(p, 'offResistance', 1e9),
        ratedCurrent: livePositive(p, 'ratedCurrent', 1.0),
        coolingTime: livePositive(p, 'coolingTime', 0.5),
        instantCurrent: 1e30,
        armed: true,
        startOpen: liveFlag(p, 'blown'),
      );
      break;
    case 'circuitBreaker':
      final rated = livePositive(p, 'tripCurrent', 10.0);
      e = LiveProtection(
        n[0],
        n[1],
        isBreaker: true,
        onResistance: livePositive(p, 'onResistance', 1e-3),
        offResistance: livePositive(p, 'offResistance', 1e9),
        ratedCurrent: rated,
        coolingTime: livePositive(p, 'coolingTime', 0.5),
        instantCurrent: livePositive(p, 'magneticTripCurrent', rated * 10.0),
        armed: liveFlag(p, 'closed', fallback: true),
        startOpen: liveFlag(p, 'blown'),
      );
      break;
    default:
      return null;
  }
  c.add(e);
  return e;
}

/// Complete default params (legacy keys unchanged, new keys added).
const Map<String, Map<String, dynamic>> kLiveElectromechDefaults = {
  'relay': {
    'coilResistance': 120.0,
    'contactResistance': 0.05,
    'openResistance': 1e9,
    'closed': false,
    'coilInductance': 0.05,
    'pullInCurrent': 0.03,
    'dropOutCurrent': 0.01,
    'operateTime': 0.005,
    'releaseTime': 0.003,
  },
  'electromagneticCoil': {'windingResistance': 20.0, 'inductance': 0.05},
  'solenoid': {
    'windingResistance': 20.0,
    'inductance': 0.05,
    'inductanceRatio': 3.0,
    'pullInCurrent': 0.1,
    'mechanicalTime': 0.02,
  },
  'electromagneticActuator': {
    'windingResistance': 20.0,
    'inductance': 0.05,
    'inductanceRatio': 3.0,
    'pullInCurrent': 0.1,
    'mechanicalTime': 0.02,
  },
  'dcMotor': {
    'armatureResistance': 2.0,
    'backEmfVolts': 0.0,
    'armatureInductance': 0.002,
    'torqueConstant': 0.05,
    'rotorInertia': 0.0001,
    'viscousFriction': 0.00001,
    'loadTorque': 0.0,
  },
  'acMotor': {
    'equivalentResistance': 20.0,
    'inductance': 0.05,
    'startVoltage': 5.0,
    'spinUpTime': 0.3,
    'lockedResistanceRatio': 0.35,
  },
  'generator': {
    'internalResistance': 1.0,
    'generatedVoltage': 12.0,
    'armatureInductance': 0.001,
    'frequencyHz': 0.0,
    'spinUpTime': 0.02,
  },
  'magneticCore': {
    'equivalentResistance': 100.0,
    'unsaturatedInductance': 0.5,
    'saturationCurrent': 0.05,
    'coreLossResistance': 1e6,
  },
  'saturableReactor': {
    'equivalentResistance': 100.0,
    'unsaturatedInductance': 1.0,
    'saturationCurrent': 0.02,
    'coreLossResistance': 1e6,
  },
  'analogSwitch': {
    'closed': false,
    'onThreshold': 2.5,
    'offThreshold': 1.5,
  },
  'voltageControlledSwitch': {
    'closed': false,
    'onThreshold': 1.0,
    'offThreshold': 0.5,
  },
  'currentControlledSwitch': {
    'closed': false,
    'onThreshold': 0.005,
    'offThreshold': 0.002,
    'senseResistance': 100.0,
  },
  'fuse': {
    'onResistance': 1e-3,
    'offResistance': 1e9,
    'closed': true,
    'ratedCurrent': 1.0,
    'coolingTime': 0.5,
  },
  'circuitBreaker': {
    'closed': true,
    'tripCurrent': 10.0,
    'magneticTripCurrent': 100.0,
    'coolingTime': 0.5,
  },
};

const Map<String, String> kLiveElectromechUnits = {
  'coilInductance': 'H',
  'inductance': 'H',
  'armatureInductance': 'H',
  'unsaturatedInductance': 'H',
  'pullInCurrent': 'A',
  'dropOutCurrent': 'A',
  'saturationCurrent': 'A',
  'tripCurrent': 'A',
  'magneticTripCurrent': 'A',
  'ratedCurrent': 'A',
  'operateTime': 's',
  'releaseTime': 's',
  'mechanicalTime': 's',
  'spinUpTime': 's',
  'coolingTime': 's',
  'torqueConstant': 'V·s/rad',
  'rotorInertia': 'kg·m²',
  'viscousFriction': 'N·m·s',
  'loadTorque': 'N·m',
  'startVoltage': 'V',
  'onThreshold': 'V',
  'offThreshold': 'V',
  'senseResistance': 'Ω',
  'coreLossResistance': 'Ω',
  'frequencyHz': 'Hz',
};
