import 'mna_solver.dart';

import 'dart:math' as math;

double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2.0;
double _cosh(double x) => (math.exp(x) + math.exp(-x)) / 2.0;

const double _defaultVt = 0.025852; // kT/q at ~300K

double _safeExp(double x, {double maxArg = 80.0}) {
  final clamped = x.clamp(-maxArg, maxArg);
  return math.exp(clamped);
}

/// Derivative of [_safeExp] with respect to its argument.
/// Outside the unclamped interval the exponential is constant, so its
/// derivative must be zero rather than the derivative of the unclamped exp.
double _safeExpDerivative(double x, {double maxArg = 80.0}) {
  if (x <= -maxArg || x >= maxArg) return 0.0;
  return math.exp(x);
}

// ---------------------------------------------------------------------
// SPICE-STYLE NEWTON AIDS
// ---------------------------------------------------------------------
//
// Ports of the classic SPICE3 junction-limiting routines (DEVpnjlim,
// DEVfetlim). Each device linearizes at a *limited* junction voltage so
// one Newton step can never throw an exponential junction far past where
// the linear model is still trustworthy. This is what lets SPICE converge
// on stiff diode / transistor circuits where plain Newton oscillates or
// overflows.

/// Default shunt conductance placed across every junction while the
/// Newton loop runs (SPICE `GMIN`). Keeps reverse-biased or cut-off
/// devices from leaving a node with no DC path to anything.
const double kDefaultGmin = 1e-12;

/// Critical junction voltage: where the diode curve's radius of curvature
/// is smallest. Above this, Newton steps must be limited.
double junctionVcrit(double vt, double saturationCurrent) {
  final is_ = saturationCurrent <= 0.0 ? 1e-30 : saturationCurrent;
  return vt * math.log(vt / (math.sqrt2 * is_));
}

/// SPICE3 DEVpnjlim. [vt] is the *effective* thermal voltage (n*Vt).
/// Returns the limited junction voltage; sets [didLimit] when it clipped.
double pnjlim(
  double vnew,
  double vold,
  double vt,
  double vcrit,
  void Function() didLimit,
) {
  if (vnew > vcrit && (vnew - vold).abs() > (vt + vt)) {
    if (vold > 0.0) {
      final arg = (vnew - vold) / vt;
      if (arg > 0.0) {
        vnew = vold + vt * (2.0 + math.log(arg - 2.0));
      } else {
        vnew = vold - vt * (2.0 + math.log(2.0 - arg));
      }
    } else {
      vnew = vt * math.log(vnew / vt);
    }
    didLimit();
  } else if (vnew < 0.0) {
    final arg = vold > 0.0 ? -vold - 1.0 : 2.0 * vold - 1.0;
    if (vnew < arg) {
      vnew = arg;
      didLimit();
    }
  }
  return vnew;
}

/// SPICE3 DEVfetlim: limits the gate-source swing of a MOSFET per
/// iteration so it cannot jump straight across the threshold.
double fetlim(double vnew, double vold, double vto, void Function() didLimit) {
  final vtsthi = (2.0 * (vold - vto)).abs() + 2.0;
  final vtstlo = vtsthi / 2.0 + 2.0;
  final vtox = vto + 3.5;
  final delv = vnew - vold;
  final original = vnew;

  if (vold >= vto) {
    if (vold >= vtox) {
      if (delv <= 0.0) {
        if (vnew >= vtox) {
          if (-delv > vtstlo) vnew = vold - vtstlo;
        } else {
          vnew = math.max(vnew, vto + 2.0);
        }
      } else if (delv >= vtsthi) {
        vnew = vold + vtsthi;
      }
    } else {
      if (delv <= 0.0) {
        vnew = math.max(vnew, vto - 0.5);
      } else {
        vnew = math.min(vnew, vto + 4.0);
      }
    }
  } else {
    if (delv <= 0.0) {
      if (-delv > vtsthi) vnew = vold - vtsthi;
    } else {
      final vtemp = vto + 0.5;
      if (vnew <= vtemp) {
        if (delv > vtstlo) vnew = vold + vtstlo;
      } else {
        vnew = vtemp;
      }
    }
  }

  if (vnew != original) didLimit();
  return vnew;
}

/// Newton-iteration services for devices that apply junction limiting.
///
/// The Circuit switches these on only while its own Newton loop runs.
/// Outside that loop (a direct `solve(guess: ...)` call, unit tests that
/// stamp a device by hand) every device behaves exactly as an un-limited
/// tangent-line model with no gmin, so existing behaviour is unchanged.
mixin NewtonLimiting {
  bool _limitingActive = false;
  bool _limitedThisIteration = false;

  /// Shunt conductance stamped across this device's junction(s).
  double gmin = 0.0;

  /// True if the device clipped a junction voltage while stamping since
  /// the last [clearLimitFlag]. SPICE refuses to declare convergence in
  /// an iteration where any device was limited.
  bool get limitedThisIteration => _limitedThisIteration;
  void clearLimitFlag() => _limitedThisIteration = false;
  void _flagLimited() => _limitedThisIteration = true;
  bool get limitingActive => _limitingActive && !_limitingPaused;
  bool _limitingPaused = false;

  /// Makes [stamp] linearize exactly at the given voltages for a moment,
  /// without losing the limiter's memory.
  void pauseLimiting(bool paused) => _limitingPaused = paused;

  /// Forget previous-iteration junction voltages (start of a Newton run).
  void resetLimitState();

  void beginNewton({required bool limiting, required double gminValue}) {
    _limitingActive = limiting;
    _limitedThisIteration = false;
    gmin = gminValue;
    resetLimitState();
  }

  void endNewton() {
    _limitingActive = false;
    _limitedThisIteration = false;
    gmin = 0.0;
    resetLimitState();
  }
}

/// Implemented by independent sources so the DC solver can ramp them from
/// zero (source stepping) when a plain Newton solve fails.
mixin ScalableSource {
  double sourceScale = 1.0;
}

abstract class Element {
  /// Extra unknowns (branch currents) this element adds beyond node
  /// voltages. 0 for R, sources, capacitor, diode-family, MOSFET.
  int get extraUnknowns => 0;

  /// Assigned by Circuit before stamping; null if extraUnknowns == 0.
  int? branchIndex;

  /// Stamp this element into the shared (n+m) x (n+m) system.
  /// `dt`: 0 for DC, > 0 for a transient step (Capacitor/Inductor only).
  /// `guess`: current Newton iterate, for nonlinear devices. Null on the
  /// first iteration (and always, for elements that ignore it).
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess);
}

/// Implemented by elements with internal state advanced after each
/// transient step (Capacitor, Inductor).
abstract class TransientElement {
  void updateState(Solution s);
}

/// Local truncation error estimate for an element with one stored state (a
/// capacitor's voltage, an inductor's current), used to size timesteps.
mixin TruncationError {
  double _x1 = 0, _x2 = 0, _h1 = 0, _h2 = 0, _peak = 0;
  int _points = 0;

  /// The stored state now, and what it would be after solution [s].
  double get stateValue;
  double stateIn(Solution s);

  /// Smallest error worth resolving, in volts or amps.
  double get stateAbsTol;

  /// Estimated error of a step of [h] seconds ending in [s], divided by the
  /// allowed error. Above 1 the step is too long.
  double truncationRatio(Solution s, double h, double relTol) {
    if (_points < 2) return 0;
    final x0 = stateValue, x = stateIn(s);
    final d1a = (x - x0) / h, d1b = (x0 - _x1) / _h1, d1c = (_x1 - _x2) / _h2;
    final d2a = (d1a - d1b) / (h + _h1), d2b = (d1b - d1c) / (_h1 + _h2);
    // Trapezoidal rule: error = h^3 x''' / 12, and x''' = 6 * third difference.
    final error = h * h * h / 2 * ((d2a - d2b) / (h + _h1 + _h2)).abs();
    final size = math.max(_peak, x.abs());
    return error / (relTol * size + stateAbsTol);
  }

  /// Call before the state advances by [h].
  void rememberState(double h) {
    _x2 = _x1;
    _h2 = _h1;
    _x1 = stateValue;
    _h1 = h;
    _peak = math.max(_peak, _x1.abs());
    if (_points < 2) _points++;
  }

  /// Forget the past after a jump, and integrate the next step with backward
  /// Euler so the trapezoidal rule cannot ring on it.
  void restartIntegration();

  void clearHistory() => _points = 0;
}

/// A part that changes state when a signal reaches a level. Error-controlled
/// stepping finds the moment inside the step instead of waiting for its end.
abstract class EventSource {
  /// Adds one value per level being watched: positive before the event,
  /// negative once it has happened.
  void eventValues(Solution s, List<double> out);
}

/// A part whose impedance depends on frequency. AC analysis starts from the
/// stamp at the operating point (real part [g], imaginary part [b]) and calls
/// this to add the part's behaviour at [omega] rad/s.
abstract class SmallSignal {
  void stampAC(List<List<double>> g, List<List<double>> b, double omega, Solution op);
}

/// Adds admittance value [y] between two nodes.
void _addBetween(List<List<double>> m, int p, int n, double y) {
  if (p != 0) m[p - 1][p - 1] += y;
  if (n != 0) m[n - 1][n - 1] += y;
  if (p != 0 && n != 0) {
    m[p - 1][n - 1] -= y;
    m[n - 1][p - 1] -= y;
  }
}

/// A source with jumps or corners that a step should not stride over.
abstract class Breakpoints {
  /// The first edge later than [t] + [margin].
  double nextBreakpoint(double t, double margin);

  /// Longest step that still follows the shape of the waveform.
  double get maxStep;
}

/// Edge and step limits shared by the voltage and current waveform sources.
mixin WaveformTiming implements Breakpoints {
  SourceWaveform get waveform;
  double get frequency;
  double get phaseRadians;
  double get dutyCycle;
  double get delay;
  double get riseTime;
  double get fallTime;
  double get pulseWidth;
  double get period;

  @override
  double get maxStep => switch (waveform) {
    SourceWaveform.sine ||
    SourceWaveform.triangle ||
    SourceWaveform.sawtooth => 1 / (32 * frequency),
    _ => double.infinity,
  };

  @override
  double nextBreakpoint(double t, double margin) {
    final after = t + margin;
    var next = double.infinity;
    void consider(double edge) {
      if (edge > after && edge < next) next = edge;
    }

    if (waveform == SourceWaveform.pulse) {
      final k = math.max(0, ((after - delay) / period).floor());
      for (var c = k; c <= k + 1; c++) {
        final start = delay + c * period;
        consider(start);
        consider(start + riseTime);
        consider(start + riseTime + pulseWidth);
        consider(start + riseTime + pulseWidth + fallTime);
      }
      return next;
    }
    final corners = switch (waveform) {
      SourceWaveform.square => [0.0, dutyCycle],
      SourceWaveform.triangle => [0.0, 0.5],
      SourceWaveform.sawtooth => [0.0],
      _ => const <double>[],
    };
    final shift = phaseRadians / (2 * math.pi);
    for (final c in corners) {
      final k = (after * frequency + shift - c).floorToDouble();
      consider((k + c - shift) / frequency);
      consider((k + 1 + c - shift) / frequency);
    }
    return next;
  }
}

/// Marker for elements that need Newton-Raphson iteration to solve
/// (anything with an exponential or piecewise current-voltage law).
/// Circuit uses this only to give a clearer error if solve() (the plain
/// linear path) is called on a circuit that actually needs solveDC().
abstract class NonlinearElement {}

// ---------------------------------------------------------------------
// STORED CHARGE AND TEMPERATURE
// ---------------------------------------------------------------------

/// Devices that store charge. [initializeCharge] takes the DC operating
/// point so that a transient starts from the charge already there.
abstract class ChargeStorage implements TransientElement {
  void initializeCharge(Solution operatingPoint);
}

/// History of one stored charge. Integrates with the second-order backward
/// difference formula: unlike the trapezoidal rule it does not ring when the
/// step is far longer than the junction's time constant.
class ChargeState {
  double _q1 = 0, _q2 = 0, _h1 = 0, _a0 = 0, _history = 0;
  int _points = 1;

  /// Current into the charge at the last accepted point.
  double current = 0;

  /// For a step of [h], the current is a0 * charge + history.
  (double, double) companion(double h) {
    if (_points < 2 || h > 2 * _h1) {
      _a0 = 1 / h;
      _history = -_q1 / h;
    } else {
      _a0 = (2 * h + _h1) / (h * (h + _h1));
      _history = -(h + _h1) / (h * _h1) * _q1 + h / (_h1 * (h + _h1)) * _q2;
    }
    return (_a0, _history);
  }

  void commit(double charge, double h) {
    current = _a0 * charge + _history;
    _q2 = _q1;
    _q1 = charge;
    _h1 = h;
    if (_points < 2) _points++;
  }

  void reset(double charge) {
    _q1 = charge;
    _points = 1;
    current = 0;
  }
}

/// Charge and capacitance of a reverse-biasable junction (SPICE CJO, VJ, M,
/// with the usual straight-line continuation above half the built-in voltage).
(double, double) depletionCharge(double v, double cj0, double vj, double m) {
  if (cj0 <= 0) return (0, 0);
  const fc = 0.5;
  if (v < fc * vj) {
    final base = 1 - v / vj;
    final c = cj0 * math.pow(base, -m);
    return (cj0 * vj / (1 - m) * (1 - math.pow(base, 1 - m)), c);
  }
  final f1 = vj / (1 - m) * (1 - math.pow(1 - fc, 1 - m));
  final f2 = math.pow(1 - fc, 1 + m);
  final f3 = 1 - fc * (1 + m);
  final q = cj0 * (f1 + (f3 * (v - fc * vj) + m / (2 * vj) * (v * v - fc * fc * vj * vj)) / f2);
  return (q, cj0 / f2 * (f3 + m * v / vj));
}

/// Device temperature reference, matching the default thermal voltage.
const double kNominalTemperature = 300.0;

/// Thermal voltage kT/q at [kelvin].
double thermalVoltage(double kelvin) => kelvin == kNominalTemperature ? _defaultVt : _defaultVt * kelvin / kNominalTemperature;

/// Saturation current at [kelvin] (SPICE law, silicon band gap).
double saturationAt(double isNominal, double kelvin, {double n = 1, double xti = 3, double eg = 1.11}) {
  if (kelvin == kNominalTemperature) return isNominal;
  final ratio = kelvin / kNominalTemperature;
  return isNominal * math.pow(ratio, xti / n) * math.exp((ratio - 1) * eg / (n * thermalVoltage(kelvin)));
}

class Resistor implements Element {
  final int nodeA, nodeB;
  double resistance; // ohms
  Resistor(this.nodeA, this.nodeB, this.resistance);

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final g = 1.0 / resistance;
    if (nodeA != 0) A[nodeA - 1][nodeA - 1] += g;
    if (nodeB != 0) A[nodeB - 1][nodeB - 1] += g;
    if (nodeA != 0 && nodeB != 0) {
      A[nodeA - 1][nodeB - 1] -= g;
      A[nodeB - 1][nodeA - 1] -= g;
    }
  }
}

/// Three-terminal potentiometer.
///
/// Terminal order: A, W (wiper), B.
/// Positive terminal currents flow INTO the component.
///
/// position is the normalized wiper position:
/// 0.0 = A end, 1.0 = B end.
/// Exact endpoints are currently excluded.
class Potentiometer implements Element {
  final int nodeA, nodeW, nodeB;

  double resistance;
  double position;

  Potentiometer(
    this.nodeA,
    this.nodeW,
    this.nodeB,
    this.resistance,
    this.position,
  );

  @override
  int get extraUnknowns => 0;

  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    // Wiper at either end leaves a (near) zero section; keep it a tiny but
    // non-zero resistance so the matrix stays well defined.
    final pos = position.isNaN ? 0.5 : position.clamp(0.0, 1.0).toDouble();
    final floor = math.max(resistance * 1e-6, 1e-6);
    final resistanceAW = math.max(resistance * pos, floor);
    final resistanceWB = math.max(resistance * (1.0 - pos), floor);

    _stampPotSection(A, nodeA, nodeW, resistanceAW);
    _stampPotSection(A, nodeW, nodeB, resistanceWB);
  }
}

void _stampPotSection(
  List<List<double>> A,
  int node1,
  int node2,
  double resistance,
) {
  final g = 1.0 / resistance;

  if (node1 != 0) A[node1 - 1][node1 - 1] += g;
  if (node2 != 0) A[node2 - 1][node2 - 1] += g;

  if (node1 != 0 && node2 != 0) {
    A[node1 - 1][node2 - 1] -= g;
    A[node2 - 1][node1 - 1] -= g;
  }
}

class CurrentSource with ScalableSource implements Element {
  final int nodeFrom, nodeTo;
  double current; // amps
  CurrentSource(this.nodeFrom, this.nodeTo, this.current);

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final i = current * sourceScale;
    if (nodeFrom != 0) b[nodeFrom - 1] -= i;
    if (nodeTo != 0) b[nodeTo - 1] += i;
  }
}

class VoltageSource with ScalableSource implements Element {
  final int nodePlus, nodeMinus;
  double voltage;
  VoltageSource(this.nodePlus, this.nodeMinus, this.voltage);

  @override
  int get extraUnknowns => 1;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final k = branchIndex!;
    if (nodePlus != 0) A[k][nodePlus - 1] += 1;
    if (nodeMinus != 0) A[k][nodeMinus - 1] -= 1;
    b[k] = voltage * sourceScale;
    if (nodePlus != 0) A[nodePlus - 1][k] += 1;
    if (nodeMinus != 0) A[nodeMinus - 1][k] -= 1;
  }
}

enum SourceWaveform { sine, square, triangle, sawtooth, pulse }

/// Implemented by sources whose output depends on elapsed simulation time.
abstract class TimeDependentElement {
  void setTime(double time);
}

/// Evaluates a voltage waveform. Amplitude is peak amplitude except for AC
/// factory methods, which convert RMS amplitude to peak amplitude.
class WaveformVoltageSource
    with ScalableSource, WaveformTiming
    implements Element, TimeDependentElement {
  final int nodePlus, nodeMinus;
  final SourceWaveform waveform;
  final double amplitude, frequency, offset, phaseRadians, dutyCycle;
  final double low, high, delay, riseTime, fallTime, pulseWidth, period;
  double time = 0.0;

  WaveformVoltageSource({
    required this.nodePlus,
    required this.nodeMinus,
    required this.waveform,
    this.amplitude = 1.0,
    this.frequency = 1.0,
    this.offset = 0.0,
    this.phaseRadians = 0.0,
    this.dutyCycle = 0.5,
    this.low = 0.0,
    this.high = 1.0,
    this.delay = 0.0,
    this.riseTime = 0.0,
    this.fallTime = 0.0,
    this.pulseWidth = 0.5,
    this.period = 1.0,
  });

  double get value => valueAt(time);

  double valueAt(double t) {
    switch (waveform) {
      case SourceWaveform.sine:
        return offset +
            amplitude * math.sin(2.0 * math.pi * frequency * t + phaseRadians);
      case SourceWaveform.square:
        final cycle = _cycle(t, frequency, phaseRadians);
        return offset + (cycle < dutyCycle ? amplitude : -amplitude);
      case SourceWaveform.triangle:
        final cycle = _cycle(t, frequency, phaseRadians);
        return offset + amplitude * (1.0 - 4.0 * (cycle - 0.5).abs());
      case SourceWaveform.sawtooth:
        final cycle = _cycle(t, frequency, phaseRadians);
        return offset + amplitude * (2.0 * cycle - 1.0);
      case SourceWaveform.pulse:
        return _pulseValue(t);
    }
  }

  double _pulseValue(double t) {
    final elapsed = t - delay;
    if (elapsed < 0.0) return low;
    final local = elapsed % period;
    if (riseTime > 0.0 && local < riseTime) {
      return low + (high - low) * (local / riseTime);
    }
    final highStart = riseTime;
    final highEnd = highStart + pulseWidth;
    if (local < highEnd) return high;
    final fallEnd = highEnd + fallTime;
    if (fallTime > 0.0 && local < fallEnd) {
      return high + (low - high) * ((local - highEnd) / fallTime);
    }
    return low;
  }

  static double _cycle(double t, double frequency, double phase) {
    final raw = frequency * t + phase / (2.0 * math.pi);
    return raw - raw.floorToDouble();
  }

  @override
  int get extraUnknowns => 1;
  @override
  int? branchIndex;

  @override
  void setTime(double nextTime) => time = nextTime;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final k = branchIndex!;
    if (nodePlus != 0) A[k][nodePlus - 1] += 1.0;
    if (nodeMinus != 0) A[k][nodeMinus - 1] -= 1.0;
    b[k] = value * sourceScale;
    if (nodePlus != 0) A[nodePlus - 1][k] += 1.0;
    if (nodeMinus != 0) A[nodeMinus - 1][k] -= 1.0;
  }
}

/// Evaluates a current waveform. Positive current flows from nodeFrom to nodeTo.
class WaveformCurrentSource
    with ScalableSource, WaveformTiming
    implements Element, TimeDependentElement {
  final int nodeFrom, nodeTo;
  final SourceWaveform waveform;
  final double amplitude, frequency, offset, phaseRadians, dutyCycle;
  final double low, high, delay, riseTime, fallTime, pulseWidth, period;
  double time = 0.0;

  WaveformCurrentSource({
    required this.nodeFrom,
    required this.nodeTo,
    required this.waveform,
    this.amplitude = 1.0,
    this.frequency = 1.0,
    this.offset = 0.0,
    this.phaseRadians = 0.0,
    this.dutyCycle = 0.5,
    this.low = 0.0,
    this.high = 1.0,
    this.delay = 0.0,
    this.riseTime = 0.0,
    this.fallTime = 0.0,
    this.pulseWidth = 0.5,
    this.period = 1.0,
  });

  double get value => valueAt(time);

  double valueAt(double t) {
    switch (waveform) {
      case SourceWaveform.sine:
        return offset +
            amplitude * math.sin(2.0 * math.pi * frequency * t + phaseRadians);
      case SourceWaveform.square:
        final cycle = _cycle(t, frequency, phaseRadians);
        return offset + (cycle < dutyCycle ? amplitude : -amplitude);
      case SourceWaveform.triangle:
        final cycle = _cycle(t, frequency, phaseRadians);
        return offset + amplitude * (1.0 - 4.0 * (cycle - 0.5).abs());
      case SourceWaveform.sawtooth:
        final cycle = _cycle(t, frequency, phaseRadians);
        return offset + amplitude * (2.0 * cycle - 1.0);
      case SourceWaveform.pulse:
        final elapsed = t - delay;
        if (elapsed < 0.0) return low;
        final local = elapsed % period;
        if (riseTime > 0.0 && local < riseTime) {
          return low + (high - low) * (local / riseTime);
        }
        final highEnd = riseTime + pulseWidth;
        if (local < highEnd) return high;
        if (fallTime > 0.0 && local < highEnd + fallTime) {
          return high + (low - high) * ((local - highEnd) / fallTime);
        }
        return low;
    }
  }

  static double _cycle(double t, double frequency, double phase) {
    final raw = frequency * t + phase / (2.0 * math.pi);
    return raw - raw.floorToDouble();
  }

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void setTime(double nextTime) => time = nextTime;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final i = value * sourceScale;
    if (nodeFrom != 0) b[nodeFrom - 1] -= i;
    if (nodeTo != 0) b[nodeTo - 1] += i;
  }
}

/// Voltage-Controlled Voltage Source: V(outPlus)-V(outMinus)
///   = gain * (V(ctrlPlus)-V(ctrlMinus)). Ideal op-amp-style gain block.
class VCVS implements Element {
  final int outPlus, outMinus, ctrlPlus, ctrlMinus;
  double gain;
  VCVS(this.outPlus, this.outMinus, this.ctrlPlus, this.ctrlMinus, this.gain);

  @override
  int get extraUnknowns => 1;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final k = branchIndex!;
    if (outPlus != 0) A[k][outPlus - 1] += 1;
    if (outMinus != 0) A[k][outMinus - 1] -= 1;
    if (ctrlPlus != 0) A[k][ctrlPlus - 1] -= gain;
    if (ctrlMinus != 0) A[k][ctrlMinus - 1] += gain;
    b[k] = 0;
    if (outPlus != 0) A[outPlus - 1][k] += 1;
    if (outMinus != 0) A[outMinus - 1][k] -= 1;
  }
}

/// Voltage-Controlled Current Source: current gm*(V(ctrlPlus)-V(ctrlMinus))
/// flows into outPlus, out of outMinus.
class VCCS implements Element {
  final int outPlus, outMinus, ctrlPlus, ctrlMinus;
  double gm; // transconductance, siemens
  VCCS(this.outPlus, this.outMinus, this.ctrlPlus, this.ctrlMinus, this.gm);

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    if (outPlus != 0 && ctrlPlus != 0) A[outPlus - 1][ctrlPlus - 1] -= gm;
    if (outPlus != 0 && ctrlMinus != 0) A[outPlus - 1][ctrlMinus - 1] += gm;
    if (outMinus != 0 && ctrlPlus != 0) A[outMinus - 1][ctrlPlus - 1] += gm;
    if (outMinus != 0 && ctrlMinus != 0) A[outMinus - 1][ctrlMinus - 1] -= gm;
  }

  double calculateCurrent(Solution solution) {
    final controlVoltage =
        solution.voltage(ctrlPlus) - solution.voltage(ctrlMinus);

    return gm * controlVoltage;
  }
}

/// Current-Controlled Current Source: current gain*i_ctrl flows from
/// nodeFrom to nodeTo, where i_ctrl is another element's branch current.
class CCCS implements Element {
  final int nodeFrom, nodeTo;
  double gain;
  final Element control; // must have extraUnknowns >= 1
  CCCS(this.nodeFrom, this.nodeTo, this.gain, this.control);

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final ctrlIdx = control.branchIndex!;
    if (nodeTo != 0) A[nodeTo - 1][ctrlIdx] -= gain;
    if (nodeFrom != 0) A[nodeFrom - 1][ctrlIdx] += gain;
  }

  double calculateCurrent(Solution solution) {
    return gain * solution.branchCurrent(control);
  }
}

/// Current-Controlled Voltage Source: V(outPlus)-V(outMinus) = r * i_ctrl.
class CCVS implements Element {
  final int outPlus, outMinus;
  double transresistance; // ohms
  final Element control;
  CCVS(this.outPlus, this.outMinus, this.transresistance, this.control);

  @override
  int get extraUnknowns => 1;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final k = branchIndex!;
    final ctrlIdx = control.branchIndex!;
    if (outPlus != 0) A[k][outPlus - 1] = 1;
    if (outMinus != 0) A[k][outMinus - 1] = -1;
    A[k][ctrlIdx] -= transresistance;
    b[k] = 0;
    if (outPlus != 0) A[outPlus - 1][k] += 1;
    if (outMinus != 0) A[outMinus - 1][k] -= 1;
  }
}

/// Companion model for a capacitor. Uses the trapezoidal rule (SPICE's
/// default integration method) once one step of history exists:
///   i[n] = (2C/dt)(v[n] - v[n-1]) - i[n-1]
/// The very first step after a (re)start uses backward Euler (SPICE does
/// the same after a discontinuity), because the stored current is then not
/// yet a trustworthy history value. Backward Euler alone numerically damps
/// every resonance, which kills LC oscillators. At dt == 0, open circuit.
class Capacitor with TruncationError implements Element, TransientElement, SmallSignal {
  @override
  void stampAC(List<List<double>> g, List<List<double>> b, double omega, Solution op) =>
      _addBetween(b, nodeA, nodeB, omega * capacitance);

  @override
  double get stateValue => _prevVoltage;
  @override
  double stateIn(Solution s) => s.voltage(nodeA) - s.voltage(nodeB);
  @override
  double get stateAbsTol => 1e-6;
  @override
  void restartIntegration() {
    _trapReady = false;
    clearHistory();
  }

  double _current = 0.0;
  double _lastDt = 0.0;
  bool _trapReady = false;
  bool _lastStampTrap = false;

  double get current => _current;
  double get initialVoltage => _prevVoltage;
  final int nodeA, nodeB;
  double capacitance; // farads (live-adjustable)
  double _prevVoltage;
  Capacitor(
    this.nodeA,
    this.nodeB,
    this.capacitance, {
    double initialVoltage = 0.0,
  }) : _prevVoltage = initialVoltage;

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    _lastDt = dt;
    if (dt <= 0) return;
    _lastStampTrap = _trapReady;
    final g = (_lastStampTrap ? 2.0 : 1.0) * capacitance / dt;
    if (nodeA != 0) A[nodeA - 1][nodeA - 1] += g;
    if (nodeB != 0) A[nodeB - 1][nodeB - 1] += g;
    if (nodeA != 0 && nodeB != 0) {
      A[nodeA - 1][nodeB - 1] -= g;
      A[nodeB - 1][nodeA - 1] -= g;
    }
    final ieq = g * _prevVoltage + (_lastStampTrap ? _current : 0.0);
    if (nodeA != 0) b[nodeA - 1] += ieq;
    if (nodeB != 0) b[nodeB - 1] -= ieq;
  }

  @override
  void updateState(Solution s) {
    final voltage = s.voltage(nodeA) - s.voltage(nodeB);

    if (_lastDt > 0) {
      final g = (_lastStampTrap ? 2.0 : 1.0) * capacitance / _lastDt;
      _current =
          g * (voltage - _prevVoltage) - (_lastStampTrap ? _current : 0.0);
      _trapReady = true;
    } else {
      _current = 0.0;
    }

    _prevVoltage = voltage;
  }

  /// Restore energy state after a topology rebuild. The stored voltage is
  /// independent of the circuit's newly assigned node numbers.
  void restoreTransientState({
    required double voltage,
    required double current,
  }) {
    if (!voltage.isFinite || !current.isFinite) {
      throw ArgumentError('Capacitor state must be finite.');
    }
    _prevVoltage = voltage;
    _current = current;
    _trapReady = false;
    clearHistory();
  }
}

/// Companion model for an inductor: trapezoidal rule (SPICE default) once
/// history exists, backward Euler on the first step after a (re)start.
///   v[n] = (2L/dt)(i[n] - i[n-1]) - v[n-1]
/// At dt == 0, short circuit (correct DC steady state for an inductor).
class Inductor with TruncationError implements Element, TransientElement, SmallSignal {
  @override
  void stampAC(List<List<double>> g, List<List<double>> b, double omega, Solution op) {
    // va - vb - j w L i = 0
    b[branchIndex!][branchIndex!] -= omega * inductance;
  }

  @override
  double get stateValue => _prevCurrent;
  @override
  double stateIn(Solution s) => s.branchCurrents[this]!;
  @override
  double get stateAbsTol => 1e-6;
  @override
  void restartIntegration() {
    _trapReady = false;
    clearHistory();
  }

  final int nodeA, nodeB;
  double inductance; // henries (live-adjustable)
  double _prevCurrent;
  double _prevVoltage = 0.0;
  double _lastDt = 0.0;
  bool _trapReady = false;
  bool _lastStampTrap = false;
  double get initialCurrent => _prevCurrent;
  Inductor(
    this.nodeA,
    this.nodeB,
    this.inductance, {
    double initialCurrent = 0.0,
  }) : _prevCurrent = initialCurrent;

  @override
  int get extraUnknowns => 1;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final k = branchIndex!;
    _lastDt = dt;
    if (nodeA != 0) A[k][nodeA - 1] += 1;
    if (nodeB != 0) A[k][nodeB - 1] -= 1;
    if (dt <= 0) {
      b[k] = 0;
    } else {
      _lastStampTrap = _trapReady;
      final req = (_lastStampTrap ? 2.0 : 1.0) * inductance / dt;
      A[k][k] = -req;
      b[k] = -req * _prevCurrent - (_lastStampTrap ? _prevVoltage : 0.0);
    }
    if (nodeA != 0) A[nodeA - 1][k] += 1;
    if (nodeB != 0) A[nodeB - 1][k] -= 1;
  }

  @override
  void updateState(Solution s) {
    _prevCurrent = s.branchCurrents[this]!;
    if (_lastDt > 0) {
      _prevVoltage = s.voltage(nodeA) - s.voltage(nodeB);
      _trapReady = true;
    } else {
      _prevVoltage = 0.0;
    }
  }

  /// Restore magnetic energy state after a topology rebuild. Current
  /// orientation remains the element's nodeA-to-nodeB orientation.
  void restoreTransientState(double current) {
    if (!current.isFinite) {
      throw ArgumentError('Inductor state must be finite.');
    }
    _prevCurrent = current;
    _prevVoltage = 0.0;
    _trapReady = false;
    clearHistory();
  }
}

// ---------------------------------------------------------------------
// REMAINING PASSIVE COMPONENTS
// ---------------------------------------------------------------------

/// Two-terminal adjustable resistor. resistance is the maximum value and
/// position (0..1] selects the fraction currently in circuit.
class VariableResistor implements Element {
  final int nodeA, nodeB;
  double maxResistance;
  double position;
  VariableResistor(this.nodeA, this.nodeB, this.maxResistance, this.position);
  double get resistance => math.max(
    maxResistance * position.clamp(0.0, 1.0),
    math.max(maxResistance * 1e-6, 1e-6),
  );
  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  @override
  void stamp(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) => _stampPassiveResistance(A, nodeA, nodeB, resistance);
}

/// Temperature-dependent NTC resistor. temperature/referenceTemperature are K.
class NTCThermistor implements Element {
  final int nodeA, nodeB;
  double nominalResistance;
  double beta;
  double temperature;
  final double referenceTemperature;
  NTCThermistor(
    this.nodeA,
    this.nodeB,
    this.nominalResistance,
    this.beta,
    this.temperature, {
    this.referenceTemperature = 298.15,
  });
  double get resistance =>
      nominalResistance *
      math.exp(
        (beta * (1.0 / temperature - 1.0 / referenceTemperature)).clamp(
          -80.0,
          80.0,
        ),
      );
  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  @override
  void stamp(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) => _stampPassiveResistance(A, nodeA, nodeB, resistance);
}

/// Linearized PTC thermistor model over the configured temperature range.
class PTCThermistor implements Element {
  final int nodeA, nodeB;
  double nominalResistance;
  double alpha;
  double temperature;
  final double referenceTemperature;
  PTCThermistor(
    this.nodeA,
    this.nodeB,
    this.nominalResistance,
    this.alpha,
    this.temperature, {
    this.referenceTemperature = 298.15,
  });
  double get resistance =>
      nominalResistance * (1.0 + alpha * (temperature - referenceTemperature));
  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  @override
  void stamp(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) => _stampPassiveResistance(A, nodeA, nodeB, resistance);
}

/// Power-law photoresistor: R = Rref * (lux/luxRef)^(-gamma).
class Photoresistor implements Element {
  final int nodeA, nodeB;
  double referenceResistance;
  double illuminationLux;
  double referenceLux;
  double gamma;
  Photoresistor(
    this.nodeA,
    this.nodeB,
    this.referenceResistance,
    this.illuminationLux, {
    this.referenceLux = 10.0,
    this.gamma = 0.7,
  });
  double get resistance =>
      referenceResistance *
      math.pow(illuminationLux / referenceLux, -gamma).toDouble();
  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  @override
  void stamp(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  ) => _stampPassiveResistance(A, nodeA, nodeB, resistance);
}

/// Symmetric MOV approximation: I = Iref*sinh(alpha*V/Vref).
/// This smooth nonlinear law is solved by Newton-Raphson.
class Varistor implements Element, NonlinearElement {
  final int nodeA, nodeB;
  final double referenceVoltage;
  final double referenceCurrent;
  final double alpha;
  Varistor(
    this.nodeA,
    this.nodeB, {
    this.referenceVoltage = 100.0,
    this.referenceCurrent = 1e-3,
    this.alpha = 5.0,
  });
  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final v = guess == null ? 0.0 : guess.voltage(nodeA) - guess.voltage(nodeB);
    final rawX = alpha * v / referenceVoltage;
    final x = rawX.clamp(-40.0, 40.0);
    final i = referenceCurrent * _sinh(x);
    final g = rawX <= -40.0 || rawX >= 40.0
        ? 0.0
        : referenceCurrent * alpha / referenceVoltage * _cosh(x);
    _stampNonlinearTwoTerminal(A, b, nodeA, nodeB, g, i - g * v);
  }

  double calculateCurrent(Solution s) {
    final x = (alpha * (s.voltage(nodeA) - s.voltage(nodeB)) / referenceVoltage)
        .clamp(-40.0, 40.0);
    return referenceCurrent * _sinh(x);
  }
}

/// Crystal equivalent circuit: motional R-L-C series branch in parallel
/// with shunt capacitance. Backward-Euler transient model; DC motional
/// branch is open. Terminal order is nodeA,nodeB.
class CrystalResonator implements Element, TransientElement, SmallSignal {
  @override
  void stampAC(List<List<double>> g, List<List<double>> b, double omega, Solution op) {
    // Replace the DC "open" row by va - vb - (R + jwL + 1/jwC) i = 0.
    final k = branchIndex!;
    if (nodeA != 0) g[k][nodeA - 1] += 1;
    if (nodeB != 0) g[k][nodeB - 1] -= 1;
    g[k][k] = -motionalResistance;
    b[k][k] = -(omega * motionalInductance - 1 / (omega * motionalCapacitance));
    _addBetween(b, nodeA, nodeB, omega * shuntCapacitance);
  }

  final int nodeA, nodeB;
  final double motionalResistance,
      motionalInductance,
      motionalCapacitance,
      shuntCapacitance;
  double _previousMotionalCurrent = 0.0;
  double _previousMotionalCapVoltage = 0.0;
  double _previousTerminalVoltage = 0.0;
  double _lastDt = 0.0;
  double _current = 0.0;
  double get current => _current;
  CrystalResonator(
    this.nodeA,
    this.nodeB, {
    required this.motionalResistance,
    required this.motionalInductance,
    required this.motionalCapacitance,
    this.shuntCapacitance = 1e-12,
  });
  @override
  int get extraUnknowns => 1;
  @override
  int? branchIndex;
  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    _lastDt = dt;
    final k = branchIndex!;
    if (nodeA != 0) A[nodeA - 1][k] += 1;
    if (nodeB != 0) A[nodeB - 1][k] -= 1;
    if (dt <= 0) {
      // DC: motional series capacitor blocks current (open branch).
      A[k][k] = 1.0;
      b[k] = 0.0;
    } else {
      if (nodeA != 0) A[k][nodeA - 1] += 1;
      if (nodeB != 0) A[k][nodeB - 1] -= 1;
      final req =
          motionalResistance +
          motionalInductance / dt +
          dt / motionalCapacitance;
      A[k][k] = -req;
      b[k] =
          -(motionalInductance / dt) * _previousMotionalCurrent -
          _previousMotionalCapVoltage;
      final g = shuntCapacitance / dt;
      if (nodeA != 0) A[nodeA - 1][nodeA - 1] += g;
      if (nodeB != 0) A[nodeB - 1][nodeB - 1] += g;
      if (nodeA != 0 && nodeB != 0) {
        A[nodeA - 1][nodeB - 1] -= g;
        A[nodeB - 1][nodeA - 1] -= g;
      }
      if (nodeA != 0) b[nodeA - 1] += g * _previousTerminalVoltage;
      if (nodeB != 0) b[nodeB - 1] -= g * _previousTerminalVoltage;
    }
  }

  @override
  void updateState(Solution s) {
    final v = s.voltage(nodeA) - s.voltage(nodeB);
    final i = s.branchCurrents[this] ?? 0.0;
    _current =
        i +
        (_lastDt > 0
            ? shuntCapacitance / _lastDt * (v - _previousTerminalVoltage)
            : 0.0);
    if (_lastDt > 0)
      _previousMotionalCapVoltage += _lastDt / motionalCapacitance * i;
    _previousMotionalCurrent = i;
    _previousTerminalVoltage = v;
  }
}

/// Two magnetically coupled windings, with dot convention at nodeA/nodeC.
/// k must be in [0,1); transient companion model uses backward Euler.
class CoupledInductors implements Element, TransientElement, SmallSignal {
  @override
  void stampAC(List<List<double>> g, List<List<double>> b, double omega, Solution op) {
    final k = branchIndex!, j = k + 1;
    b[k][k] -= omega * inductance1;
    b[k][j] -= omega * mutualInductance;
    b[j][k] -= omega * mutualInductance;
    b[j][j] -= omega * inductance2;
  }

  final int nodeA, nodeB, nodeC, nodeD;
  final double inductance1, inductance2, coupling;
  double _i1 = 0.0, _i2 = 0.0;
  double get current1 => _i1;
  double get current2 => _i2;
  double get mutualInductance =>
      coupling * math.sqrt(inductance1 * inductance2);
  CoupledInductors(
    this.nodeA,
    this.nodeB,
    this.nodeC,
    this.nodeD,
    this.inductance1,
    this.inductance2,
    this.coupling,
  );
  @override
  int get extraUnknowns => 2;
  @override
  int? branchIndex;
  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final k = branchIndex!, j = k + 1;
    void winding(int p, int n, int row) {
      if (p != 0) {
        A[row][p - 1] += 1;
        A[p - 1][row] += 1;
      }
      if (n != 0) {
        A[row][n - 1] -= 1;
        A[n - 1][row] -= 1;
      }
    }

    winding(nodeA, nodeB, k);
    winding(nodeC, nodeD, j);
    if (dt <= 0) {
      // DC: ideal inductors are short circuits; winding currents remain unknowns.
      b[k] = 0;
      b[j] = 0;
    } else {
      final m = mutualInductance / dt;
      A[k][k] = -inductance1 / dt;
      A[k][j] = -m;
      A[j][k] = -m;
      A[j][j] = -inductance2 / dt;
      b[k] = -(inductance1 * _i1 + mutualInductance * _i2) / dt;
      b[j] = -(mutualInductance * _i1 + inductance2 * _i2) / dt;
    }
  }

  @override
  void updateState(Solution s) {
    final x = s.branchCurrentsFor(this);
    _i1 = x[0];
    _i2 = x[1];
  }
}

/// Ideal two-winding transformer. Currents are positive into dotted ends.
/// No magnetizing/leakage inductance or winding resistance is modelled.
class Transformer implements Element {
  final int primaryPlus, primaryMinus, secondaryPlus, secondaryMinus;
  final double turnsRatio;
  Transformer(
    this.primaryPlus,
    this.primaryMinus,
    this.secondaryPlus,
    this.secondaryMinus,
    this.turnsRatio,
  );
  @override
  int get extraUnknowns => 2;
  @override
  int? branchIndex;
  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final p = branchIndex!, q = p + 1;
    // KCL contributions for both winding currents.
    if (primaryPlus != 0) A[primaryPlus - 1][p] += 1;
    if (primaryMinus != 0) A[primaryMinus - 1][p] -= 1;
    if (secondaryPlus != 0) A[secondaryPlus - 1][q] += 1;
    if (secondaryMinus != 0) A[secondaryMinus - 1][q] -= 1;
    // Voltage constraint: Vp - (Np/Ns)*Vs = 0.
    if (primaryPlus != 0) A[p][primaryPlus - 1] += 1;
    if (primaryMinus != 0) A[p][primaryMinus - 1] -= 1;
    if (secondaryPlus != 0) A[p][secondaryPlus - 1] -= turnsRatio;
    if (secondaryMinus != 0) A[p][secondaryMinus - 1] += turnsRatio;
    // Ampere-turn constraint with currents positive into dotted terminals.
    A[q][p] = 1;
    A[q][q] = 1.0 / turnsRatio;
    b[p] = 0;
    b[q] = 0;
  }
}

void _stampPassiveResistance(
  List<List<double>> A,
  int a,
  int b,
  double resistance,
) {
  final g = 1.0 / resistance;
  if (a != 0) A[a - 1][a - 1] += g;
  if (b != 0) A[b - 1][b - 1] += g;
  if (a != 0 && b != 0) {
    A[a - 1][b - 1] -= g;
    A[b - 1][a - 1] -= g;
  }
}

void _stampNonlinearTwoTerminal(
  List<List<double>> A,
  List<double> b,
  int a,
  int n,
  double g,
  double ieq,
) {
  if (a != 0) {
    A[a - 1][a - 1] += g;
    b[a - 1] -= ieq;
  }
  if (n != 0) {
    A[n - 1][n - 1] += g;
    b[n - 1] += ieq;
  }
  if (a != 0 && n != 0) {
    A[a - 1][n - 1] -= g;
    A[n - 1][a - 1] -= g;
  }
}

// ---------------------------------------------------------------------
// NONLINEAR DEVICES
// ---------------------------------------------------------------------

/// PN junction diode: Id = Is*(exp(Vd/(n*Vt)) - 1), with optional series
/// resistance, depletion and diffusion charge, reverse breakdown and
/// temperature. Every extra is off by default.
///
/// With series resistance the diode current is an extra unknown and the
/// junction voltage is V(anode) - V(cathode) - Rs*i.
class Diode with NewtonLimiting implements Element, NonlinearElement, ChargeStorage, SmallSignal {
  final int anode, cathode;
  final double Is; // saturation current, amps (at the device temperature)
  final double n; // ideality factor
  final double Vt;

  /// Series resistance, ohms.
  final double rs;

  /// Zero-bias junction capacitance (F), built-in voltage (V), grading.
  final double cj0, vj, m;

  /// Transit time, seconds. The charge tt*Id is what must be removed before
  /// the diode can block (reverse recovery).
  final double tt;

  /// Reverse breakdown voltage (0 = none) and the current there.
  final double bv, ibv;

  Diode(
    this.anode,
    this.cathode, {
    double Is = 1e-14,
    this.n = 1.0,
    double Vt = _defaultVt,
    this.rs = 0,
    this.cj0 = 0,
    this.vj = 0.75,
    this.m = 0.333,
    this.tt = 0,
    this.bv = 0,
    this.ibv = 1e-3,
    double temperature = kNominalTemperature,
  }) : Is = saturationAt(Is, temperature, n: n),
       Vt = temperature == kNominalTemperature ? Vt : thermalVoltage(temperature);

  bool get _stores => cj0 > 0 || tt > 0;

  final ChargeState _charge = ChargeState();
  double _lastDt = 0;

  /// Junction current and conductance at junction voltage [v].
  (double, double) _junction(double v) {
    final x = v / (n * Vt);
    var i = Is * (_safeExp(x) - 1);
    var g = Is / (n * Vt) * _safeExpDerivative(x);
    if (bv > 0) {
      final b = -(v + bv) / Vt;
      i -= ibv * _safeExp(b);
      g += ibv / Vt * _safeExpDerivative(b);
    }
    return (i, g);
  }

  /// Stored charge and capacitance at junction voltage [v].
  (double, double) _stored(double v) {
    final (qj, cj) = depletionCharge(v, cj0, vj, m);
    if (tt <= 0) return (qj, cj);
    final x = v / (n * Vt);
    return (qj + tt * Is * (_safeExp(x) - 1), cj + tt * Is / (n * Vt) * _safeExpDerivative(x));
  }

  double _junctionVoltage(Solution s) =>
      s.voltage(anode) - s.voltage(cathode) - (rs > 0 ? rs * s.branchCurrent(this) : 0);

  @override
  void stampAC(List<List<double>> g, List<List<double>> b, double omega, Solution op) {
    final y = omega * _stored(_junctionVoltage(op)).$2;
    if (rs <= 0) {
      _addBetween(b, anode, cathode, y);
      return;
    }
    final k = branchIndex!;
    b[k][k] += y * rs;
    if (anode != 0) b[k][anode - 1] -= y;
    if (cathode != 0) b[k][cathode - 1] += y;
  }

  /// Current from anode to cathode, including the capacitive part.
  double calculateCurrent(Solution solution) {
    if (rs > 0) return solution.branchCurrent(this);
    return _junction(solution.voltage(anode) - solution.voltage(cathode)).$1 + _charge.current;
  }

  @override
  int get extraUnknowns => rs > 0 ? 1 : 0;
  @override
  int? branchIndex;

  double? _vdOld;

  @override
  void resetLimitState() => _vdOld = null;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    _lastDt = dt;
    var vd0 = guess == null ? 0.0 : _junctionVoltage(guess);

    // SPICE-style junction limiting (only while Circuit's Newton loop runs).
    if (limitingActive) {
      final old = _vdOld;
      if (old != null) {
        if (bv > 0 && vd0 < math.min(0.0, -bv + 10 * Vt)) {
          final mirrored = pnjlim(-(vd0 + bv), -(old + bv), Vt, junctionVcrit(Vt, ibv), _flagLimited);
          vd0 = -(mirrored + bv);
        } else {
          vd0 = pnjlim(vd0, old, n * Vt, junctionVcrit(n * Vt, Is), _flagLimited);
        }
      }
      _vdOld = vd0;
    }

    var (id0, gd) = _junction(vd0);
    id0 += gmin * vd0;
    gd += gmin;
    if (dt > 0 && _stores) {
      final (q, c) = _stored(vd0);
      final (a0, history) = _charge.companion(dt);
      id0 += a0 * q + history;
      gd += a0 * c;
    }
    final ieq = id0 - gd * vd0;

    if (rs > 0) {
      // Row: i = ieq + gd * (Va - Vc - rs*i).
      final k = branchIndex!;
      A[k][k] += 1 + gd * rs;
      if (anode != 0) {
        A[k][anode - 1] -= gd;
        A[anode - 1][k] += 1;
      }
      if (cathode != 0) {
        A[k][cathode - 1] += gd;
        A[cathode - 1][k] -= 1;
      }
      b[k] += ieq;
      return;
    }
    if (anode != 0) A[anode - 1][anode - 1] += gd;
    if (cathode != 0) A[cathode - 1][cathode - 1] += gd;
    if (anode != 0 && cathode != 0) {
      A[anode - 1][cathode - 1] -= gd;
      A[cathode - 1][anode - 1] -= gd;
    }
    if (anode != 0) b[anode - 1] -= ieq;
    if (cathode != 0) b[cathode - 1] += ieq;
  }

  @override
  void updateState(Solution s) {
    if (_stores && _lastDt > 0) _charge.commit(_stored(_junctionVoltage(s)).$1, _lastDt);
  }

  @override
  void initializeCharge(Solution operatingPoint) {
    if (_stores) _charge.reset(_stored(_junctionVoltage(operatingPoint)).$1);
  }
}

/// Stamps a two-terminal nonlinear current law using its local tangent.
/// current and conductance are evaluated at the current Newton guess.
void _stampTwoTerminalLaw(
  List<List<double>> A,
  List<double> b,
  int a,
  int c,
  double voltage,
  double current,
  double conductance,
) {
  final ieq = current - conductance * voltage;
  if (a != 0) {
    A[a - 1][a - 1] += conductance;
    b[a - 1] -= ieq;
  }
  if (c != 0) {
    A[c - 1][c - 1] += conductance;
    b[c - 1] += ieq;
  }
  if (a != 0 && c != 0) {
    A[a - 1][c - 1] -= conductance;
    A[c - 1][a - 1] -= conductance;
  }
}

/// Schottky diode: lower forward drop than a silicon PN diode.
class SchottkyDiode extends Diode {
  SchottkyDiode(int anode, int cathode, {double Is = 2e-8, double n = 1.05})
    : super(anode, cathode, Is: Is, n: n);
}

/// Photodiode with a reverse photocurrent. Positive current is anode to cathode.
class Photodiode with NewtonLimiting implements Element, NonlinearElement {
  final int anode, cathode;
  final double Is, n, Vt, photocurrent;
  Photodiode(
    this.anode,
    this.cathode, {
    this.Is = 1e-14,
    this.n = 1.0,
    this.Vt = _defaultVt,
    this.photocurrent = 1e-6,
  });
  double calculateCurrent(Solution s) {
    final v = s.voltage(anode) - s.voltage(cathode);
    return Is * (_safeExp(v / (n * Vt)) - 1.0) - photocurrent;
  }

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  double? _vOld;

  @override
  void resetLimitState() => _vOld = null;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    var v = guess == null ? 0.0 : guess.voltage(anode) - guess.voltage(cathode);
    if (limitingActive) {
      final old = _vOld;
      if (old != null) {
        v = pnjlim(v, old, n * Vt, junctionVcrit(n * Vt, Is), _flagLimited);
      }
      _vOld = v;
    }
    final ex = _safeExp(v / (n * Vt));
    _stampTwoTerminalLaw(
      A,
      b,
      anode,
      cathode,
      v,
      Is * (ex - 1.0) - photocurrent + gmin * v,
      Is * _safeExpDerivative(v / (n * Vt)) / (n * Vt) + gmin,
    );
  }
}

/// Unidirectional transient-voltage suppressor, modeled as a Zener clamp.
class TVSDiode extends ZenerDiode {
  TVSDiode(
    int anode,
    int cathode, {
    required double breakdownVoltage,
    double Is = 1e-14,
    double breakdownIs = 1e-8,
  }) : super(
         anode,
         cathode,
         breakdownVoltage: breakdownVoltage,
         Is: Is,
         breakdownIs: breakdownIs,
       );
}

/// Educational tunnel-diode model with a peak and negative-differential
/// resistance region, followed by a positive valley conductance.
class TunnelDiode implements Element, NonlinearElement {
  final int anode, cathode;
  final double peakCurrent, peakVoltage, valleyConductance, Is, n, Vt;
  TunnelDiode(
    this.anode,
    this.cathode, {
    this.peakCurrent = 5e-3,
    this.peakVoltage = 0.1,
    this.valleyConductance = 1e-3,
    this.Is = 1e-12,
    this.n = 1.0,
    this.Vt = _defaultVt,
  });
  double _current(double v) =>
      Is * (_safeExp(v / (n * Vt)) - 1.0) +
      peakCurrent * (v / peakVoltage) * _safeExp(1.0 - v / peakVoltage) +
      valleyConductance * v;
  double _derivative(double v) {
    final exponent = v / (n * Vt);
    final eDerivative = _safeExpDerivative(exponent);
    final t = v / peakVoltage;
    final peakDerivative = _safeExpDerivative(1.0 - t) * (1.0 - t);
    return Is * eDerivative / (n * Vt) +
        (peakCurrent / peakVoltage) * peakDerivative +
        valleyConductance;
  }

  double calculateCurrent(Solution s) =>
      _current(s.voltage(anode) - s.voltage(cathode));
  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final v = guess == null
        ? 0.0
        : guess.voltage(anode) - guess.voltage(cathode);
    _stampTwoTerminalLaw(A, b, anode, cathode, v, _current(v), _derivative(v));
  }
}

/// Bidirectional DIAC breakover model. The conducting branch is exponential
/// beyond either positive or negative breakover voltage.
class DIAC implements Element, NonlinearElement {
  final int terminal1, terminal2;
  final double breakoverVoltage, Is, n, Vt, offConductance;
  DIAC(
    this.terminal1,
    this.terminal2, {
    this.breakoverVoltage = 30.0,
    this.Is = 1e-3,
    this.n = 1.0,
    this.Vt = _defaultVt,
    this.offConductance = 1e-9,
  });
  double _current(double v) {
    final a = v.abs();
    if (a <= breakoverVoltage) return offConductance * v;
    return offConductance * v +
        v.sign * Is * (_safeExp((a - breakoverVoltage) / (n * Vt)) - 1.0);
  }

  double _derivative(double v) {
    final a = v.abs();
    if (a <= breakoverVoltage) return offConductance;
    return offConductance +
        Is * _safeExpDerivative((a - breakoverVoltage) / (n * Vt)) / (n * Vt);
  }

  double calculateCurrent(Solution s) =>
      _current(s.voltage(terminal1) - s.voltage(terminal2));
  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final v = guess == null
        ? 0.0
        : guess.voltage(terminal1) - guess.voltage(terminal2);
    _stampTwoTerminalLaw(
      A,
      b,
      terminal1,
      terminal2,
      v,
      _current(v),
      _derivative(v),
    );
  }
}

/// Simplified three-terminal TRIAC. Gate drive smoothly lowers the effective
/// main-terminal resistance. This is a static educational model (no latching
/// or holding-current memory); it is not a switching-device SPICE macro-model.
class TRIAC implements Element, NonlinearElement {
  final int mt1, mt2, gate;
  final double onConductance,
      offConductance,
      gateTriggerVoltage,
      transitionVoltage;
  final double gateIs, gateN, Vt;
  TRIAC(
    this.mt1,
    this.mt2,
    this.gate, {
    this.onConductance = 10.0,
    this.offConductance = 1e-8,
    this.gateTriggerVoltage = 0.7,
    this.transitionVoltage = 0.05,
    this.gateIs = 1e-14,
    this.gateN = 1.0,
    this.Vt = _defaultVt,
  });
  double _gateFactor(double vg) {
    final x = ((vg.abs() - gateTriggerVoltage) / transitionVoltage).clamp(
      -40.0,
      40.0,
    );
    return 1.0 / (1.0 + math.exp(-x));
  }

  double _gateFactorDerivative(double vg) {
    final raw = (vg.abs() - gateTriggerVoltage) / transitionVoltage;
    if (raw <= -40.0 || raw >= 40.0 || vg == 0.0) return 0.0;
    final factor = 1.0 / (1.0 + math.exp(-raw));
    final sign = vg < 0.0 ? -1.0 : 1.0;
    return factor * (1.0 - factor) * sign / transitionVoltage;
  }

  double mainCurrent(Solution s) {
    final vm = s.voltage(mt2) - s.voltage(mt1);
    final g =
        offConductance +
        (onConductance - offConductance) *
            _gateFactor(s.voltage(gate) - s.voltage(mt1));
    return g * vm;
  }

  double gateCurrent(Solution s) {
    final vg = s.voltage(gate) - s.voltage(mt1);
    return gateIs * (_safeExp(vg / (gateN * Vt)) - 1.0);
  }

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;
  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final vMt2 = guess == null ? 0.0 : guess.voltage(mt2);
    final vMt1 = guess == null ? 0.0 : guess.voltage(mt1);
    final vGate = guess == null ? 0.0 : guess.voltage(gate);
    final vm = vMt2 - vMt1;
    final vg = vGate - vMt1;
    final factor = _gateFactor(vg);
    final g = offConductance + (onConductance - offConductance) * factor;
    final dgDvg = (onConductance - offConductance) * _gateFactorDerivative(vg);

    // Main-terminal current is g(vg) * (Vmt2 - Vmt1). Include the
    // gate-control derivative in the Newton Jacobian as well as the
    // ordinary main-terminal conductance.
    final current = g * vm;
    final dCurrentDMt2 = g;
    final dCurrentDGate = dgDvg * vm;
    final dCurrentDMt1 = -g - dCurrentDGate;
    final equivalentCurrent =
        current -
        dCurrentDMt2 * vMt2 -
        dCurrentDGate * vGate -
        dCurrentDMt1 * vMt1;

    void stampMainRow(int rowNode, double direction) {
      if (rowNode == 0) return;
      if (mt2 != 0) {
        A[rowNode - 1][mt2 - 1] += direction * dCurrentDMt2;
      }
      if (gate != 0) {
        A[rowNode - 1][gate - 1] += direction * dCurrentDGate;
      }
      if (mt1 != 0) {
        A[rowNode - 1][mt1 - 1] += direction * dCurrentDMt1;
      }
      b[rowNode - 1] -= direction * equivalentCurrent;
    }

    stampMainRow(mt2, 1.0);
    stampMainRow(mt1, -1.0);

    final gateExponent = vg / (gateN * Vt);
    final ex = _safeExp(gateExponent);
    _stampTwoTerminalLaw(
      A,
      b,
      gate,
      mt1,
      vg,
      gateIs * (ex - 1.0),
      gateIs * _safeExpDerivative(gateExponent) / (gateN * Vt),
    );
  }
}

enum LedColor { red, orange, yellow, green, blue, white }

/// LED, modeled as an ideal diode with (Is, n) chosen so the forward
/// voltage at a reference current roughly matches the typical value for
/// the given color. This is a standard simplification for an educational
/// simulator -- real LED I-V curves deviate from the ideal diode law,
/// especially at very low/high current -- not a precision optical model.
class LED extends Diode {
  final LedColor color;
  LED(
    super.anode,
    super.cathode, {
    this.color = LedColor.red,
    double referenceCurrent = 0.02,
  }) : super(
         Is:
             referenceCurrent /
             (math.exp(_typicalVf(color) / (2.0 * _defaultVt)) - 1),
         n: 2.0,
       );

  static double _typicalVf(LedColor c) {
    switch (c) {
      case LedColor.red:
        return 1.8;
      case LedColor.orange:
        return 2.0;
      case LedColor.yellow:
        return 2.1;
      case LedColor.green:
        return 2.2;
      case LedColor.blue:
        return 3.2;
      case LedColor.white:
        return 3.2;
    }
  }
}

/// Zener diode: ordinary forward diode behavior PLUS a steep reverse
/// breakdown branch once V drops below -breakdownVoltage. Modeled as the
/// sum of two diode-like exponentials (forward + breakdown), linearized
/// together each iteration.
class ZenerDiode with NewtonLimiting implements Element, NonlinearElement {
  final int anode, cathode;
  final double Is, n, Vt;
  final double breakdownVoltage; // positive number, e.g. 5.1 for a 5.1V zener
  final double breakdownIs;
  final double breakdownN;
  ZenerDiode(
    this.anode,
    this.cathode, {
    this.Is = 1e-14,
    this.n = 1.0,
    this.Vt = _defaultVt,
    required this.breakdownVoltage,
    // Current at the rated voltage, as datasheets specify it (Iz test).
    this.breakdownIs = 5e-3,
    this.breakdownN = 1.0,
  });

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  double calculateCurrent(Solution solution) {
    final voltage = solution.voltage(anode) - solution.voltage(cathode);

    final forwardExp = _safeExp(voltage / (n * Vt));
    final forwardCurrent = Is * (forwardExp - 1.0);

    final breakdownArg = -(voltage + breakdownVoltage) / (breakdownN * Vt);
    final breakdownCurrent = -breakdownIs * _safeExp(breakdownArg);

    return forwardCurrent + breakdownCurrent;
  }

  double? _vdOld;

  @override
  void resetLimitState() => _vdOld = null;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    var vd0 = guess == null
        ? 0.0
        : (guess.voltage(anode) - guess.voltage(cathode));

    // SPICE-style limiting. Deep in reverse breakdown the steep junction is
    // the mirrored one (centered at -breakdownVoltage), so limit that one.
    if (limitingActive) {
      final old = _vdOld;
      if (old != null) {
        final vtF = n * Vt;
        final vtB = breakdownN * Vt;
        if (vd0 < math.min(0.0, -breakdownVoltage + 10.0 * vtB)) {
          var vdt = -(vd0 + breakdownVoltage);
          vdt = pnjlim(
            vdt,
            -(old + breakdownVoltage),
            vtB,
            junctionVcrit(vtB, breakdownIs),
            _flagLimited,
          );
          vd0 = -(vdt + breakdownVoltage);
        } else {
          vd0 = pnjlim(vd0, old, vtF, junctionVcrit(vtF, Is), _flagLimited);
        }
      }
      _vdOld = vd0;
    }

    // Forward branch (ordinary diode law).
    final expF = _safeExp(vd0 / (n * Vt));
    final idF = Is * (expF - 1);
    final gF = Is / (n * Vt) * _safeExpDerivative(vd0 / (n * Vt));

    // Breakdown branch: mirrored exponential centered at -breakdownVoltage,
    // contributes negligibly for V > -breakdownVoltage, grows steeply below.
    final breakdownArg = -(vd0 + breakdownVoltage) / (breakdownN * Vt);

    final idB = -breakdownIs * _safeExp(breakdownArg);
    final gB =
        breakdownIs / (breakdownN * Vt) * _safeExpDerivative(breakdownArg);

    final id0 = idF + idB + gmin * vd0;
    final gd = gF + gB + gmin;
    final ieq = id0 - gd * vd0;

    if (anode != 0) A[anode - 1][anode - 1] += gd;
    if (cathode != 0) A[cathode - 1][cathode - 1] += gd;
    if (anode != 0 && cathode != 0) {
      A[anode - 1][cathode - 1] -= gd;
      A[cathode - 1][anode - 1] -= gd;
    }
    if (anode != 0) b[anode - 1] -= ieq;
    if (cathode != 0) b[cathode - 1] += ieq;
  }
}

/// Bipolar junction transistor: Ebers-Moll with optional Early effect,
/// terminal resistances, junction and diffusion charge, and temperature.
///   IC = It - Is/BR*(exp(Vbc/Vt)-1)
///   IB = Is/BF*(exp(Vbe/Vt)-1) + Is/BR*(exp(Vbc/Vt)-1)
///   It = Is*(exp(Vbe/Vt) - exp(Vbc/Vt)) * (1 - Vbc/vaf - Vbe/var_)
/// Currents are into the device. PNP flips the sign of every voltage and
/// current. A zero vaf or var_ means no Early effect.
///
/// With any resistance, the base and collector currents are extra unknowns
/// and the junction voltages are taken behind the resistors.
class BJT with NewtonLimiting implements Element, NonlinearElement, ChargeStorage, SmallSignal {
  final int nodeC, nodeB, nodeE;
  final double Is, BF, BR, Vt;
  final bool isPnp;

  /// Forward and reverse Early voltages.
  final double vaf, var_;

  /// Base, collector and emitter resistance, ohms.
  final double rb, rc, re;

  /// Zero-bias junction capacitances (F) and transit times (s).
  final double cje, cjc, tf, tr;

  BJT(
    this.nodeC,
    this.nodeB,
    this.nodeE, {
    double Is = 1e-14,
    double BF = 100.0,
    this.BR = 4.0,
    double Vt = _defaultVt,
    this.isPnp = false,
    this.vaf = 0,
    this.var_ = 0,
    this.rb = 0,
    this.rc = 0,
    this.re = 0,
    this.cje = 0,
    this.cjc = 0,
    this.tf = 0,
    this.tr = 0,
    double temperature = kNominalTemperature,
  }) : Is = saturationAt(Is, temperature),
       BF = temperature == kNominalTemperature ? BF : BF * math.pow(temperature / kNominalTemperature, 1.5),
       Vt = temperature == kNominalTemperature ? Vt : thermalVoltage(temperature);

  bool get _resistive => rb > 0 || rc > 0 || re > 0;
  bool get _stores => cje > 0 || cjc > 0 || tf > 0 || tr > 0;

  @override
  int get extraUnknowns => _resistive ? 2 : 0;
  @override
  int? branchIndex;

  double? _vbeOld;
  double? _vbcOld;
  final ChargeState _qbe = ChargeState(), _qbc = ChargeState();
  double _lastDt = 0;

  @override
  void resetLimitState() {
    _vbeOld = null;
    _vbcOld = null;
  }

  /// Junction voltages (NPN sense) in [s].
  (double, double) _junctions(Solution s) {
    var vb = s.voltage(nodeB), vc = s.voltage(nodeC), ve = s.voltage(nodeE);
    if (_resistive) {
      final i = s.branchCurrentsFor(this);
      vb -= rb * i[0];
      vc -= rc * i[1];
      ve += re * (i[0] + i[1]);
    }
    final sign = isPnp ? -1.0 : 1.0;
    return (sign * (vb - ve), sign * (vb - vc));
  }

  @override
  void stampAC(List<List<double>> g, List<List<double>> b, double omega, Solution op) {
    final (vbe, vbc) = _junctions(op);
    final (_, capE, _, capC) = _stored(vbe, vbc);
    // Capacitive parts of dIb/dvbe, dIb/dvbc and dIc/dvbc (dIc/dvbe has none).
    final be = omega * capE, bc = omega * capC;
    if (_resistive) {
      final kb = branchIndex!, kc = kb + 1;
      void row(int k, double gbe, double gbc) {
        if (nodeB != 0) b[k][nodeB - 1] -= gbe + gbc;
        if (nodeE != 0) b[k][nodeE - 1] += gbe;
        if (nodeC != 0) b[k][nodeC - 1] += gbc;
        b[k][kb] += gbe * (rb + re) + gbc * rb;
        b[k][kc] += gbe * re - gbc * rc;
      }

      row(kb, be, bc);
      row(kc, 0, -bc);
      return;
    }
    _addBetween(b, nodeB, nodeE, be);
    _addBetween(b, nodeB, nodeC, bc);
  }

  /// Charge and capacitance of the two junctions.
  (double, double, double, double) _stored(double vbe, double vbc) {
    var (qbe, cbe) = depletionCharge(vbe, cje, 0.75, 0.33);
    var (qbc, cbc) = depletionCharge(vbc, cjc, 0.75, 0.33);
    qbe += tf * Is * (_safeExp(vbe / Vt) - 1);
    cbe += tf * Is / Vt * _safeExpDerivative(vbe / Vt);
    qbc += tr * Is * (_safeExp(vbc / Vt) - 1);
    cbc += tr * Is / Vt * _safeExpDerivative(vbc / Vt);
    return (qbe, cbe, qbc, cbc);
  }

  /// Static collector and base current with their slopes:
  /// (ic, ib, dic/dvbe, dic/dvbc, dib/dvbe, dib/dvbc).
  (double, double, double, double, double, double) _static(double vbe, double vbc) {
    final ebe = _safeExp(vbe / Vt);
    final ebc = _safeExp(vbc / Vt);
    final gee = Is / Vt * _safeExpDerivative(vbe / Vt);
    final gec = Is / Vt * _safeExpDerivative(vbc / Vt);
    final invF = vaf > 0 ? 1 / vaf : 0.0, invR = var_ > 0 ? 1 / var_ : 0.0;
    var early = 1 - vbc * invF - vbe * invR;
    var earlyF = invF, earlyR = invR;
    // Far beyond the Early voltage the factor would turn negative.
    if (early < 0.1) {
      early = 0.1;
      earlyF = 0;
      earlyR = 0;
    }
    final transport = Is * (ebe - ebc);
    return (
      transport * early - Is / BR * (ebc - 1),
      Is / BF * (ebe - 1) + Is / BR * (ebc - 1),
      gee * early - transport * earlyR,
      -gec * early - transport * earlyF - gec / BR,
      gee / BF,
      gec / BR,
    );
  }

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    _lastDt = dt;
    final s = isPnp ? -1.0 : 1.0;
    var (vbe, vbc) = guess == null ? (0.0, 0.0) : _junctions(guess);

    // SPICE-style limiting of each junction independently.
    if (limitingActive) {
      final oldBe = _vbeOld;
      final oldBc = _vbcOld;
      if (oldBe != null && oldBc != null) {
        final vcrit = junctionVcrit(Vt, Is);
        vbe = pnjlim(vbe, oldBe, Vt, vcrit, _flagLimited);
        vbc = pnjlim(vbc, oldBc, Vt, vcrit, _flagLimited);
      }
      _vbeOld = vbe;
      _vbcOld = vbc;
    }

    var (ic, ib, cbe, cbc, bbe, bbc) = _static(vbe, vbc);
    // gmin across the base-emitter and base-collector junctions.
    ic -= gmin * vbc;
    cbc -= gmin;
    ib += gmin * (vbe + vbc);
    bbe += gmin;
    bbc += gmin;
    if (dt > 0 && _stores) {
      final (qbe, capE, qbc, capC) = _stored(vbe, vbc);
      final (aE, hE) = _qbe.companion(dt);
      final (aC, hC) = _qbc.companion(dt);
      final ie = aE * qbe + hE, icb = aC * qbc + hC;
      ib += ie + icb;
      bbe += aE * capE;
      bbc += aC * capC;
      ic -= icb;
      cbc -= aC * capC;
    }

    if (_resistive) {
      // Rows: Ib = s*ib(junctions), Ic = s*ic(junctions), linearized with the
      // resistor drops moved to the left-hand side.
      final kb = branchIndex!, kc = kb + 1;
      void row(int k, double i0, double gbe, double gbc) {
        if (nodeB != 0) A[k][nodeB - 1] -= gbe + gbc;
        if (nodeE != 0) A[k][nodeE - 1] += gbe;
        if (nodeC != 0) A[k][nodeC - 1] += gbc;
        A[k][kb] += gbe * (rb + re) + gbc * rb;
        A[k][kc] += gbe * re - gbc * rc;
        A[k][k] += 1;
        b[k] += s * i0 - gbe * s * vbe - gbc * s * vbc;
      }

      row(kb, ib, bbe, bbc);
      row(kc, ic, cbe, cbc);
      if (nodeB != 0) A[nodeB - 1][kb] += 1;
      if (nodeC != 0) A[nodeC - 1][kc] += 1;
      if (nodeE != 0) {
        A[nodeE - 1][kb] -= 1;
        A[nodeE - 1][kc] -= 1;
      }
      return;
    }

    // Node voltages consistent with the (possibly limited) junctions.
    final ve0 = guess == null ? 0.0 : guess.voltage(nodeE);
    final vb0 = ve0 + s * vbe;
    final vc0 = vb0 - s * vbc;

    final dICdVb = cbe + cbc, dICdVc = -cbc, dICdVe = -cbe;
    final dIBdVb = bbe + bbc, dIBdVc = -bbc, dIBdVe = -bbe;
    final iceq = s * ic - dICdVb * vb0 - dICdVc * vc0 - dICdVe * ve0;
    final ibeq = s * ib - dIBdVb * vb0 - dIBdVc * vc0 - dIBdVe * ve0;

    void kcl(int node, double dVb, double dVc, double dVe, double ieq) {
      if (node == 0) return;
      if (nodeB != 0) A[node - 1][nodeB - 1] += dVb;
      if (nodeC != 0) A[node - 1][nodeC - 1] += dVc;
      if (nodeE != 0) A[node - 1][nodeE - 1] += dVe;
      b[node - 1] -= ieq;
    }

    kcl(nodeC, dICdVb, dICdVc, dICdVe, iceq);
    kcl(nodeB, dIBdVb, dIBdVc, dIBdVe, ibeq);
    // IE = -(IC + IB).
    kcl(nodeE, -(dICdVb + dIBdVb), -(dICdVc + dIBdVc), -(dICdVe + dIBdVe), -(iceq + ibeq));
  }

  Map<String, double> calculateCurrents(Solution solution) {
    final s = isPnp ? -1.0 : 1.0;
    final double ic, ib;
    if (_resistive) {
      final i = solution.branchCurrentsFor(this);
      ib = i[0];
      ic = i[1];
    } else {
      final (vbe, vbc) = _junctions(solution);
      final (icMag, ibMag, _, _, _, _) = _static(vbe, vbc);
      ic = s * (icMag - _qbc.current);
      ib = s * (ibMag + _qbe.current + _qbc.current);
    }
    return {'collector': ic, 'base': ib, 'emitter': -(ic + ib)};
  }

  @override
  void updateState(Solution solution) {
    if (!_stores || _lastDt <= 0) return;
    final (vbe, vbc) = _junctions(solution);
    final (qbe, _, qbc, _) = _stored(vbe, vbc);
    _qbe.commit(qbe, _lastDt);
    _qbc.commit(qbc, _lastDt);
  }

  @override
  void initializeCharge(Solution operatingPoint) {
    if (!_stores) return;
    final (vbe, vbc) = _junctions(operatingPoint);
    final (qbe, _, qbc, _) = _stored(vbe, vbc);
    _qbe.reset(qbe);
    _qbc.reset(qbc);
  }
}

/// MOSFET. Level-1 Shichman-Hodges channel (cutoff, triode, saturation,
/// channel-length modulation), conducting in both directions. Optional:
/// fixed terminal capacitances, body diode, subthreshold conduction and
/// temperature. The bulk is tied to the source, so there is no body effect.
///
/// With [subthresholdSlope] n > 0 the channel uses the EKV interpolation,
/// which is exponential below threshold and square-law (divided by n) above.
class MOSFET with NewtonLimiting implements Element, NonlinearElement, ChargeStorage, SmallSignal {
  final int nodeD, nodeG, nodeS;
  final double k; // process transconductance, A/V^2 (k = kp * W/L)
  final double vth; // threshold voltage magnitude
  final double lambda; // channel-length modulation
  final bool isPmos;

  /// Gate-source, gate-drain and drain-source capacitance, farads.
  final double cgs, cgd, cds;

  /// Saturation current of the source-to-drain diode (0 = no body diode).
  final double bodyIs;

  final double subthresholdSlope;
  final double temperature;

  MOSFET(
    this.nodeD,
    this.nodeG,
    this.nodeS, {
    required double k,
    required double vth,
    this.lambda = 0.0,
    this.isPmos = false,
    this.cgs = 0,
    this.cgd = 0,
    this.cds = 0,
    this.bodyIs = 0,
    this.subthresholdSlope = 0,
    this.temperature = kNominalTemperature,
  }) : k = temperature == kNominalTemperature ? k : k * math.pow(temperature / kNominalTemperature, -1.5),
       // Threshold falls about 2 mV per kelvin.
       vth = temperature == kNominalTemperature ? vth : vth - 2e-3 * (temperature - kNominalTemperature);

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  double? _vgsOld, _vbdOld;
  final ChargeState _qgs = ChargeState(), _qgd = ChargeState(), _qds = ChargeState();
  double _lastDt = 0;

  bool get _stores => cgs > 0 || cgd > 0 || cds > 0;

  @override
  void resetLimitState() {
    _vgsOld = null;
    _vbdOld = null;
  }

  /// Channel current for vds >= 0 with its slopes (id, did/dvgs, did/dvds).
  (double, double, double) _channel(double vgs, double vds) {
    final vov = vgs - vth;
    if (subthresholdSlope > 0) {
      final ns = subthresholdSlope;
      final u = 2 * ns * thermalVoltage(temperature);
      (double, double) f(double x) {
        final l = x > 80 ? x : math.log(1 + math.exp(x));
        return (l * l, 2 * l / (1 + math.exp(-x)));
      }

      final (ff, fs) = f(vov / u);
      final (rf, rs) = f((vov - ns * vds) / u);
      final c = k * u * u / (2 * ns);
      final clm = 1 + lambda * vds;
      return (
        c * (ff - rf) * clm,
        c * (fs - rs) / u * clm,
        c * rs * ns / u * clm + c * (ff - rf) * lambda,
      );
    }
    if (vov <= 0) return (0, 0, 0);
    if (vds < vov) {
      return (k * (vov * vds - 0.5 * vds * vds), k * vds, k * (vov - vds));
    }
    return (
      0.5 * k * vov * vov * (1 + lambda * vds),
      k * vov * (1 + lambda * vds),
      0.5 * k * vov * vov * lambda,
    );
  }

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    _lastDt = dt;
    var vg0 = guess == null ? 0.0 : guess.voltage(nodeG);
    var vd0 = guess == null ? 0.0 : guess.voltage(nodeD);
    var vs0 = guess == null ? 0.0 : guess.voltage(nodeS);
    final s = isPmos ? -1.0 : 1.0;

    if (bodyIs > 0) _stampBodyDiode(A, b, s * (vs0 - vd0), s);
    if (dt > 0 && _stores) {
      void cap(int a, int c, double farads, ChargeState state) {
        if (farads <= 0) return;
        final (a0, history) = state.companion(dt);
        final g = a0 * farads;
        if (a != 0) {
          A[a - 1][a - 1] += g;
          b[a - 1] -= history;
        }
        if (c != 0) {
          A[c - 1][c - 1] += g;
          b[c - 1] += history;
        }
        if (a != 0 && c != 0) {
          A[a - 1][c - 1] -= g;
          A[c - 1][a - 1] -= g;
        }
      }

      cap(nodeG, nodeS, cgs, _qgs);
      cap(nodeG, nodeD, cgd, _qgd);
      cap(nodeD, nodeS, cds, _qds);
    }

    // The channel is symmetric: whichever end is lower (NMOS) acts as the
    // source. Everything below refers to that effective drain and source.
    var drain = nodeD, source = nodeS;
    if (s * (vd0 - vs0) < 0) {
      drain = nodeS;
      source = nodeD;
      final t = vd0;
      vd0 = vs0;
      vs0 = t;
    }
    var vgs = s * (vg0 - vs0);
    final vds = s * (vd0 - vs0);

    // SPICE-style gate-source limiting (fetlim). The channel current only
    // depends on vgs/vds, so rebuild a consistent gate voltage from the
    // limited vgs for the equivalent-current term.
    if (limitingActive) {
      final old = _vgsOld;
      if (old != null) {
        vgs = fetlim(vgs, old, vth, _flagLimited);
        vg0 = vs0 + s * vgs;
      }
      _vgsOld = vgs;
    }

    var (idMag, dMagDvgs, dMagDvds) = _channel(vgs, vds);
    // gmin across drain-source keeps a cut-off channel from isolating its
    // drain node (SPICE does the same).
    idMag += gmin * vds;
    dMagDvds += gmin;

    final id0 = s * idMag;
    // dId/dVg and dId/dVd are sign-independent (the s's cancel); dId/dVs
    // picks up the combined negative sum.
    final dIdVg = dMagDvgs;
    final dIdVd = dMagDvds;
    final dIdVs = -(dMagDvgs + dMagDvds);
    final ieq = id0 - dIdVg * vg0 - dIdVd * vd0 - dIdVs * vs0;

    // Drain row: current leaving drain into the device = Id.
    if (drain != 0) {
      if (nodeG != 0) A[drain - 1][nodeG - 1] += dIdVg;
      A[drain - 1][drain - 1] += dIdVd;
      if (source != 0) A[drain - 1][source - 1] += dIdVs;
      b[drain - 1] -= ieq;
    }
    // Source row: mirror image (current entering source from the device).
    if (source != 0) {
      if (nodeG != 0) A[source - 1][nodeG - 1] -= dIdVg;
      if (drain != 0) A[source - 1][drain - 1] -= dIdVd;
      A[source - 1][source - 1] -= dIdVs;
      b[source - 1] += ieq;
    }
  }

  @override
  void stampAC(List<List<double>> g, List<List<double>> b, double omega, Solution op) {
    _addBetween(b, nodeG, nodeS, omega * cgs);
    _addBetween(b, nodeG, nodeD, omega * cgd);
    _addBetween(b, nodeD, nodeS, omega * cds);
  }

  /// Diode from source to drain (NMOS) or drain to source (PMOS).
  void _stampBodyDiode(List<List<double>> A, List<double> b, double v, double s) {
    final anode = s > 0 ? nodeS : nodeD, cathode = s > 0 ? nodeD : nodeS;
    var vd = v;
    if (limitingActive) {
      final old = _vbdOld;
      if (old != null) {
        vd = pnjlim(vd, old, _defaultVt, junctionVcrit(_defaultVt, bodyIs), _flagLimited);
      }
      _vbdOld = vd;
    }
    final i = bodyIs * (_safeExp(vd / _defaultVt) - 1);
    final g = bodyIs / _defaultVt * _safeExpDerivative(vd / _defaultVt) + gmin;
    _stampTwoTerminalLaw(A, b, anode, cathode, vd, i + gmin * vd, g);
  }

  Map<String, double> calculateCurrents(Solution solution) {
    final vg = solution.voltage(nodeG);
    final vd = solution.voltage(nodeD);
    final vs = solution.voltage(nodeS);

    final s = isPmos ? -1.0 : 1.0;
    final reversed = s * (vd - vs) < 0;
    final vgs = s * (vg - (reversed ? vd : vs));
    final vds = (s * (vd - vs)).abs();

    var id = (reversed ? -s : s) * _channel(vgs, vds).$1;
    if (bodyIs > 0) id -= s * bodyIs * (_safeExp(s * (vs - vd) / _defaultVt) - 1);
    id += _qds.current - _qgd.current;
    final ig = _qgs.current + _qgd.current;
    return {'drain': id, 'gate': ig, 'source': -(id + ig)};
  }

  void _commitCharges(Solution s, void Function(ChargeState state, double charge) set) {
    final vg = s.voltage(nodeG), vd = s.voltage(nodeD), vs = s.voltage(nodeS);
    set(_qgs, cgs * (vg - vs));
    set(_qgd, cgd * (vg - vd));
    set(_qds, cds * (vd - vs));
  }

  @override
  void updateState(Solution s) {
    if (_stores && _lastDt > 0) _commitCharges(s, (state, q) => state.commit(q, _lastDt));
  }

  @override
  void initializeCharge(Solution operatingPoint) {
    if (_stores) _commitCharges(operatingPoint, (state, q) => state.reset(q));
  }
}

// ---------------------------------------------------------------------
// ADDITIONAL TRANSISTOR MODELS
// ---------------------------------------------------------------------

/// Junction FET using the square-law depletion-channel approximation.
/// idss is the drain saturation current at VGS=0; pinchOffVoltage is a
/// positive magnitude. Gate current is neglected (reverse-biased junction).
/// Terminal order: drain, gate, source.
class JFET extends MOSFET {
  final double idss;
  final double pinchOffVoltage;
  final bool isPchannel;

  JFET(
    int drain,
    int gate,
    int source, {
    required this.idss,
    required this.pinchOffVoltage,
    this.isPchannel = false,
    double lambda = 0.0,
  }) : super(
         drain,
         gate,
         source,
         k: 2.0 * idss / (pinchOffVoltage * pinchOffVoltage),
         vth: -pinchOffVoltage.abs(),
         lambda: lambda,
         isPmos: isPchannel,
       );
}

/// IGBT represented by a gate-controlled collector-emitter channel using
/// the level-1 MOS channel law. This educational model omits tail current,
/// conductivity modulation and the antiparallel diode.
/// Terminal order: collector, gate, emitter.
class IGBT extends MOSFET {
  IGBT(
    int collector,
    int gate,
    int emitter, {
    required double k,
    required double vth,
    double lambda = 0.0,
  }) : super(collector, gate, emitter, k: k, vth: vth, lambda: lambda);

  int get nodeC => nodeD;
  int get nodeE => nodeS;

  @override
  Map<String, double> calculateCurrents(Solution solution) {
    final currents = super.calculateCurrents(solution);
    return {
      'collector': currents['drain']!,
      'gate': currents['gate']!,
      'emitter': currents['source']!,
    };
  }
}

/// Phototransistor: Ebers-Moll BJT with a light-generated current source
/// from collector to base. The photocurrent is an equivalent base drive.
/// Terminal order: collector, base, emitter.
class Phototransistor extends BJT {
  final double photocurrent;

  Phototransistor(
    int collector,
    int base,
    int emitter, {
    double Is = 1e-14,
    double BF = 100.0,
    double BR = 4.0,
    bool isPnp = false,
    this.photocurrent = 1e-6,
  }) : super(collector, base, emitter, Is: Is, BF: BF, BR: BR, isPnp: isPnp);

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    super.stamp(A, b, dt, guess);
    // Internal photocurrent flows collector-to-base for NPN and in the
    // opposite direction for PNP.
    final direction = isPnp ? -1.0 : 1.0;
    if (nodeC != 0) b[nodeC - 1] -= direction * photocurrent;
    if (nodeB != 0) b[nodeB - 1] += direction * photocurrent;
  }

  @override
  Map<String, double> calculateCurrents(Solution solution) {
    final baseCurrents = super.calculateCurrents(solution);
    final direction = isPnp ? -1.0 : 1.0;
    final ic = baseCurrents['collector']! + direction * photocurrent;
    final ib = baseCurrents['base']! - direction * photocurrent;
    return {'collector': ic, 'base': ib, 'emitter': -(ic + ib)};
  }
}

/// Depletion-mode MOSFET. A positive thresholdMagnitude is converted to a
/// negative signed threshold, so the channel conducts at VGS=0.
class DepletionModeMOSFET extends MOSFET {
  final double thresholdMagnitude;

  DepletionModeMOSFET(
    int drain,
    int gate,
    int source, {
    required double k,
    required this.thresholdMagnitude,
    double lambda = 0.0,
    bool isPmos = false,
  }) : super(
         drain,
         gate,
         source,
         k: k,
         vth: -thresholdMagnitude.abs(),
         lambda: lambda,
         isPmos: isPmos,
       );
}

/// Explicit enhancement-mode MOSFET entry. It uses a positive threshold
/// magnitude and the same level-1 channel equations as MOSFET.
class EnhancementModeMOSFET extends MOSFET {
  final double thresholdMagnitude;

  EnhancementModeMOSFET(
    int drain,
    int gate,
    int source, {
    required double k,
    required this.thresholdMagnitude,
    double lambda = 0.0,
    bool isPmos = false,
  }) : super(
         drain,
         gate,
         source,
         k: k,
         vth: thresholdMagnitude.abs(),
         lambda: lambda,
         isPmos: isPmos,
       );
}

/// Three-terminal operational amplifier model.
/// Terminal order: non-inverting input, inverting input, output.
/// Input resistance is differential (between the two input pins). The
/// output stage is represented by a controlled Thevenin source with a
/// finite output resistance and explicit output rails.
///
/// This is a DC/quasi-static educational model. It does not model internal
/// compensation, frequency response, slew rate, noise, or supply pins.

/// A resistive branch used by simplified multi-terminal device models.
/// Branches at or above this resistance are treated as open circuits when
/// currents are reported: the (tiny) leakage is still in the matrix for
/// numerical stability, but no current is shown or counted through them.
const double kOpenCircuitResistance = 1e9;

class NetworkBranch {
  final int terminalA;
  final int terminalB;
  final double resistance;

  const NetworkBranch(this.terminalA, this.terminalB, this.resistance);
}

/// A Norton current injection. Positive current flows from terminalA to
/// terminalB, matching the CurrentSource convention.
class NetworkInjection {
  final int terminalA;
  final int terminalB;
  final double current;

  const NetworkInjection(this.terminalA, this.terminalB, this.current);
}

/// Linear resistive/Norton equivalent for educational electromechanical,
/// switching, battery and photovoltaic models. Terminal indices refer to
/// [nodes]. It deliberately does not claim mechanical or magnetic dynamics.
class NetworkElement implements Element {
  final List<int> nodes;
  final List<NetworkBranch> branches;
  final List<NetworkInjection> injections;
  final String model;

  NetworkElement({
    required this.nodes,
    required this.branches,
    this.injections = const [],
    required this.model,
  }) {
    if (nodes.length < 2)
      throw ArgumentError('A network model needs at least two terminals.');
    for (final branch in branches) {
      if (branch.terminalA < 0 ||
          branch.terminalA >= nodes.length ||
          branch.terminalB < 0 ||
          branch.terminalB >= nodes.length ||
          branch.terminalA == branch.terminalB) {
        throw ArgumentError('Invalid network branch terminal index.');
      }
      if (!branch.resistance.isFinite || branch.resistance <= 0) {
        throw ArgumentError(
          'Network branch resistance must be finite and positive.',
        );
      }
    }
    for (final source in injections) {
      if (source.terminalA < 0 ||
          source.terminalA >= nodes.length ||
          source.terminalB < 0 ||
          source.terminalB >= nodes.length ||
          source.terminalA == source.terminalB ||
          !source.current.isFinite) {
        throw ArgumentError('Invalid network current injection.');
      }
    }
    if (branches.isEmpty && injections.isEmpty) {
      throw ArgumentError('A network model must contain a branch or source.');
    }
  }

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    for (final branch in branches) {
      final a = nodes[branch.terminalA];
      final z = nodes[branch.terminalB];
      final g = 1.0 / branch.resistance;
      if (a != 0) A[a - 1][a - 1] += g;
      if (z != 0) A[z - 1][z - 1] += g;
      if (a != 0 && z != 0) {
        A[a - 1][z - 1] -= g;
        A[z - 1][a - 1] -= g;
      }
    }
    for (final source in injections) {
      final a = nodes[source.terminalA];
      final z = nodes[source.terminalB];
      if (a != 0) b[a - 1] -= source.current;
      if (z != 0) b[z - 1] += source.current;
    }
  }

  /// Currents entering each external terminal, in the order of [nodes].
  List<double> terminalCurrents(Solution solution) {
    final result = List<double>.filled(nodes.length, 0.0);
    for (final branch in branches) {
      final a = nodes[branch.terminalA];
      final z = nodes[branch.terminalB];
      if (branch.resistance >= kOpenCircuitResistance) continue;
      final current =
          (solution.voltage(a) - solution.voltage(z)) / branch.resistance;
      result[branch.terminalA] += current;
      result[branch.terminalB] -= current;
    }
    for (final source in injections) {
      // Port current is positive into the modeled component. The Norton
      // source's internal current flows from A to B, so its terminal
      // contribution is +I at A and -I at B.
      result[source.terminalA] += source.current;
      result[source.terminalB] -= source.current;
    }
    return result;
  }
}

class OperationalAmplifier implements Element, NonlinearElement, EventSource {
  final int nonInvertingInput;
  final int invertingInput;
  final int output;

  final double openLoopGain;
  final double inputResistance;
  final double outputResistance;
  final double outputLow;
  final double outputHigh;
  final double offsetVoltage;

  final bool hysteretic;
  final double upperThreshold;
  final double lowerThreshold;
  bool? _latchedHigh;
  double _solverGainScale = 1.0;

  /// Internal continuation hook used by Circuit.solveDC/step.
  void setSolverGainScale(double scale) {
    _solverGainScale = scale;
  }

  OperationalAmplifier(
    this.nonInvertingInput,
    this.invertingInput,
    this.output, {
    this.openLoopGain = 100000.0,
    this.inputResistance = 2e6,
    this.outputResistance = 50.0,
    this.outputLow = -12.0,
    this.outputHigh = 12.0,
    this.offsetVoltage = 0.0,
    this.hysteretic = false,
    this.upperThreshold = 0.1,
    this.lowerThreshold = -0.1,
  });

  @override
  int get extraUnknowns => 1;

  @override
  int? branchIndex;

  double inputDifferentialVoltage(Solution solution) =>
      solution.voltage(nonInvertingInput) -
      solution.voltage(invertingInput) +
      offsetVoltage;

  bool _hysteresisStateFor(Solution? guess) {
    final differential = guess == null
        ? offsetVoltage
        : inputDifferentialVoltage(guess);

    if (differential >= upperThreshold) return true;
    if (differential <= lowerThreshold) return false;

    final committed = _latchedHigh;
    if (committed != null) return committed;

    final previousOutput = guess?.voltage(output) ?? outputLow;
    return previousOutput >= (outputLow + outputHigh) / 2.0;
  }

  /// Evaluate the output without changing persistent hysteresis state.
  /// Newton may call this repeatedly with temporary guesses, including
  /// guesses from iterations that ultimately fail to converge.
  double outputTarget(Solution? guess) {
    if (hysteretic) {
      return _hysteresisStateFor(guess) ? outputHigh : outputLow;
    }

    final differential = guess == null
        ? offsetVoltage
        : inputDifferentialVoltage(guess);
    return (openLoopGain * _solverGainScale * differential)
        .clamp(outputLow, outputHigh)
        .toDouble();
  }

  @override
  void eventValues(Solution s, List<double> out) {
    final high = _latchedHigh;
    if (!hysteretic || high == null) return;
    final d = inputDifferentialVoltage(s);
    out.add(high ? d - lowerThreshold : upperThreshold - d);
  }

  /// Commit hysteresis state only after the solver has accepted a solution.
  void commitState(Solution solution) {
    if (hysteretic) _latchedHigh = _hysteresisStateFor(solution);
  }

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    // Differential input resistance between the two input terminals.
    final inputConductance = 1.0 / inputResistance;
    if (nonInvertingInput != 0) {
      A[nonInvertingInput - 1][nonInvertingInput - 1] += inputConductance;
    }
    if (invertingInput != 0) {
      A[invertingInput - 1][invertingInput - 1] += inputConductance;
    }
    if (nonInvertingInput != 0 && invertingInput != 0) {
      A[nonInvertingInput - 1][invertingInput - 1] -= inputConductance;
      A[invertingInput - 1][nonInvertingInput - 1] -= inputConductance;
    }

    final k = branchIndex!;
    final target = outputTarget(guess);
    var localGain = 0.0;
    var linearizationVoltage = 0.0;

    if (!hysteretic) {
      final differential = guess == null
          ? offsetVoltage
          : inputDifferentialVoltage(guess);
      final effectiveGain = openLoopGain * _solverGainScale;
      final unsaturated = effectiveGain * differential;
      if (unsaturated > outputLow && unsaturated < outputHigh) {
        localGain = effectiveGain;
        // The matrix row only contains the (+) - (-) part of the input, so
        // linearise around that part alone. Including the offset here would
        // cancel it out of the right-hand side, and an op-amp with an input
        // offset would behave as if it had none (an oscillator that relies on
        // the offset to start would never start).
        linearizationVoltage = differential - offsetVoltage;
      }
    }

    // Vout - Rout*Iout = target, linearized around the current input guess.
    if (output != 0) A[k][output - 1] += 1.0;
    if (nonInvertingInput != 0) A[k][nonInvertingInput - 1] -= localGain;
    if (invertingInput != 0) A[k][invertingInput - 1] += localGain;
    A[k][k] -= outputResistance;
    b[k] = target - localGain * linearizationVoltage;

    // Branch current is positive INTO the amplifier's output terminal.
    if (output != 0) A[output - 1][k] += 1.0;
  }

  List<double> terminalCurrents(Solution solution) {
    final inputCurrent =
        (solution.voltage(nonInvertingInput) -
            solution.voltage(invertingInput)) /
        inputResistance;
    final outputCurrent = solution.branchCurrent(this);
    return [inputCurrent, -inputCurrent, outputCurrent];
  }
}

class IdealOpAmp extends OperationalAmplifier {
  IdealOpAmp(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 1e6,
    double inputResistance = 1e12,
    double outputResistance = 1e-3,
    double outputLow = -15.0,
    double outputHigh = 15.0,
    double offsetVoltage = 0.0,
  }) : super(
         nonInverting,
         inverting,
         output,
         openLoopGain: openLoopGain,
         inputResistance: inputResistance,
         outputResistance: outputResistance,
         outputLow: outputLow,
         outputHigh: outputHigh,
         offsetVoltage: offsetVoltage,
       );
}

class NonIdealOpAmp extends OperationalAmplifier {
  NonIdealOpAmp(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 100000.0,
    double inputResistance = 2e6,
    double outputResistance = 75.0,
    double outputLow = -12.0,
    double outputHigh = 12.0,
    double offsetVoltage = 0.0,
  }) : super(
         nonInverting,
         inverting,
         output,
         openLoopGain: openLoopGain,
         inputResistance: inputResistance,
         outputResistance: outputResistance,
         outputLow: outputLow,
         outputHigh: outputHigh,
         offsetVoltage: offsetVoltage,
       );
}

class LM741 extends OperationalAmplifier {
  LM741(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 200000.0,
    double inputResistance = 2e6,
    double outputResistance = 75.0,
    double outputLow = -13.0,
    double outputHigh = 13.0,
    double offsetVoltage = 0.0,
  }) : super(
         nonInverting,
         inverting,
         output,
         openLoopGain: openLoopGain,
         inputResistance: inputResistance,
         outputResistance: outputResistance,
         outputLow: outputLow,
         outputHigh: outputHigh,
         offsetVoltage: offsetVoltage,
       );
}

class LM358 extends OperationalAmplifier {
  LM358(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 100000.0,
    double inputResistance = 2e6,
    double outputResistance = 50.0,
    double outputLow = 0.0,
    double outputHigh = 28.0,
    double offsetVoltage = 0.0,
  }) : super(
         nonInverting,
         inverting,
         output,
         openLoopGain: openLoopGain,
         inputResistance: inputResistance,
         outputResistance: outputResistance,
         outputLow: outputLow,
         outputHigh: outputHigh,
         offsetVoltage: offsetVoltage,
       );
}

class TL081 extends OperationalAmplifier {
  TL081(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 200000.0,
    double inputResistance = 1e12,
    double outputResistance = 100.0,
    double outputLow = -13.5,
    double outputHigh = 13.5,
    double offsetVoltage = 0.0,
  }) : super(
         nonInverting,
         inverting,
         output,
         openLoopGain: openLoopGain,
         inputResistance: inputResistance,
         outputResistance: outputResistance,
         outputLow: outputLow,
         outputHigh: outputHigh,
         offsetVoltage: offsetVoltage,
       );
}

class RailToRailOpAmp extends OperationalAmplifier {
  RailToRailOpAmp(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 100000.0,
    double inputResistance = 10e6,
    double outputResistance = 20.0,
    double outputLow = 0.0,
    double outputHigh = 5.0,
    double offsetVoltage = 0.0,
  }) : super(
         nonInverting,
         inverting,
         output,
         openLoopGain: openLoopGain,
         inputResistance: inputResistance,
         outputResistance: outputResistance,
         outputLow: outputLow,
         outputHigh: outputHigh,
         offsetVoltage: offsetVoltage,
       );
}

class GeneralPurposeComparator extends OperationalAmplifier {
  GeneralPurposeComparator(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 1e6,
    double inputResistance = 1e9,
    double outputResistance = 50.0,
    double outputLow = 0.0,
    double outputHigh = 5.0,
    double offsetVoltage = 0.0,
  }) : super(
         nonInverting,
         inverting,
         output,
         openLoopGain: openLoopGain,
         inputResistance: inputResistance,
         outputResistance: outputResistance,
         outputLow: outputLow,
         outputHigh: outputHigh,
         offsetVoltage: offsetVoltage,
       );

  bool? _wasHigh;

  @override
  void eventValues(Solution s, List<double> out) {
    final high = _wasHigh;
    if (high == null) return;
    // The inputs at which the output has finished switching.
    final d = inputDifferentialVoltage(s);
    out.add(high ? d - outputLow / openLoopGain : outputHigh / openLoopGain - d);
  }

  @override
  void commitState(Solution solution) {
    final middle = (outputLow + outputHigh) / 2 / openLoopGain;
    _wasHigh = inputDifferentialVoltage(solution) > middle;
  }
}

class SchmittTrigger extends OperationalAmplifier {
  SchmittTrigger(
    int nonInverting,
    int inverting,
    int output, {
    double upperThreshold = 0.1,
    double lowerThreshold = -0.1,
    double inputResistance = 1e9,
    double outputResistance = 50.0,
    double outputLow = 0.0,
    double outputHigh = 5.0,
  }) : super(
         nonInverting,
         inverting,
         output,
         openLoopGain: 1e6,
         inputResistance: inputResistance,
         outputResistance: outputResistance,
         outputLow: outputLow,
         outputHigh: outputHigh,
         hysteretic: true,
         upperThreshold: upperThreshold,
         lowerThreshold: lowerThreshold,
       );
}
