// live_base.dart
//
// Foundation for the "live" (stateful, SPICE-style) component models.
//
// The original engine modelled many parts (555, relays, motors, regulators,
// filters ...) as frozen resistor/Norton networks. Parts built on this base
// are real circuit elements: they own internal state (flux, charge, speed,
// latch, temperature ...), are stamped into the MNA matrix every Newton
// iteration, and advance their state once per accepted transient step.
//
// CONVENTIONS (identical to the rest of the engine)
//   * Node 0 is ground. Node n lives in matrix row/column n - 1.
//   * A branch unknown ("extraUnknown") is the current flowing INTO the
//     element's `plus` terminal and out of its `minus` terminal, exactly like
//     [VoltageSource]. Its KVL row is
//         v(plus) - v(minus) - rSeries * i = e
//   * `stamp(A, b, dt, guess)`:
//       dt <= 0  -> DC operating point (capacitors open, inductors short,
//                   every internal time constant has settled);
//       dt  > 0  -> one transient step of that size (trapezoidal / backward
//                   Euler companion models).
//     `guess` is the current Newton iterate (null on the very first call).
//     stamp() may be called many times per step and must NOT change state.
//   * `commit(solution, dt)` is called exactly once per accepted step (and
//     once after the load-time DC solve with dt == 0). That is the only
//     place state may change.
//   * Terminal currents reported to the UI are positive INTO the component.

import 'dart:math' as math;

import 'component.dart';
import 'mna_solver.dart';

/// Resistance used for an "open" contact: high, but finite so the matrix
/// stays well conditioned.
const double kLiveOpenResistance = 1e9;

/// A very small conductance added in parallel with things that must never
/// leave a node completely floating.
const double kLiveGmin = 1e-12;

/// Base class of every live model.
abstract class LiveElement implements Element, TransientElement {
  LiveElement(List<int> nodes) : liveNodes = List<int>.unmodifiable(nodes);

  /// External terminals in palette pin order (ground = 0).
  final List<int> liveNodes;

  @override
  int get extraUnknowns => 0;

  @override
  int? branchIndex;

  /// Size of the step most recently stamped (0 for a DC solve).
  double lastDt = 0.0;

  bool get isDcStamp => lastDt <= 0.0;

  /// Short human readable model name (shown in diagnostics only).
  String get modelName;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    lastDt = dt;
    stampLive(A, b, dt, guess);
  }

  /// Subclass hook: add this element's contribution to A and b.
  void stampLive(
    List<List<double>> A,
    List<double> b,
    double dt,
    Solution? guess,
  );

  @override
  void updateState(Solution s) => commit(s, lastDt);

  /// Advance internal state to the accepted solution [s]. [dt] is 0 after
  /// a DC solve.
  void commit(Solution s, double dt) {}

  /// Current entering each external terminal (same order as [liveNodes]).
  List<double> terminalCurrents(Solution s);

  /// Flat copy of every internal state variable, used to carry state across
  /// topology rebuilds (the editor rebuilds the netlist on every edit).
  List<double> saveState() => const <double>[];

  /// Restore what [saveState] returned. Must tolerate a list of the wrong
  /// length (ignore it).
  void restoreState(List<double> state) {}

  /// Return to power-on conditions (explicit simulator Reset).
  void resetState() {}
}

// ---------------------------------------------------------------------
// Stamping helpers (all take node numbers; ground = 0 is skipped)
// ---------------------------------------------------------------------

double liveV(Solution? s, int node) => s == null ? 0.0 : s.voltage(node);

/// Linear conductance [g] between nodes [a] and [c].
void stampConductance(List<List<double>> A, int a, int c, double g) {
  if (a != 0) A[a - 1][a - 1] += g;
  if (c != 0) A[c - 1][c - 1] += g;
  if (a != 0 && c != 0) {
    A[a - 1][c - 1] -= g;
    A[c - 1][a - 1] -= g;
  }
}

/// Independent current [i] that flows from node [from] THROUGH the element
/// to node [to] (it leaves [from] and enters [to]).
void stampInjection(List<double> b, int from, int to, double i) {
  if (from != 0) b[from - 1] -= i;
  if (to != 0) b[to - 1] += i;
}

/// Linearised nonlinear current law. The element current flowing from node
/// [from] to node [to] is  i ~= i0 + sum_j k[j] * (v[nodes[j]] - v0[j]).
/// Pass the already linearised constant as [ieq] = i0 - sum_j k[j] * v0[j].
void stampLaw(
  List<List<double>> A,
  List<double> b,
  int from,
  int to,
  List<int> nodes,
  List<double> k,
  double ieq,
) {
  for (var j = 0; j < nodes.length; j++) {
    final col = nodes[j];
    if (col == 0) continue;
    if (from != 0) A[from - 1][col - 1] += k[j];
    if (to != 0) A[to - 1][col - 1] -= k[j];
  }
  stampInjection(b, from, to, ieq);
}

/// KCL coupling of a branch unknown at row/col [k] to its terminals.
/// The unknown is the current entering [plus] and leaving [minus].
void stampBranchCurrent(List<List<double>> A, int k, int plus, int minus) {
  if (plus != 0) A[plus - 1][k] += 1.0;
  if (minus != 0) A[minus - 1][k] -= 1.0;
}

/// KVL row  v(plus) - v(minus) - rSeries * i = e  for the branch at [k].
/// Also stamps the KCL coupling.
void stampVoltageBranch(
  List<List<double>> A,
  List<double> b,
  int k,
  int plus,
  int minus,
  double rSeries,
  double e,
) {
  if (plus != 0) A[k][plus - 1] += 1.0;
  if (minus != 0) A[k][minus - 1] -= 1.0;
  A[k][k] -= rSeries;
  b[k] += e;
  stampBranchCurrent(A, k, plus, minus);
}

// ---------------------------------------------------------------------
// Small numeric helpers
// ---------------------------------------------------------------------

/// Numerically safe logistic function 1 / (1 + e^-x).
double liveSigmoid(double x) {
  if (x >= 0.0) {
    final e = math.exp(-x.clamp(0.0, 700.0));
    return 1.0 / (1.0 + e);
  }
  final e = math.exp(x.clamp(-700.0, 0.0));
  return e / (1.0 + e);
}

/// tanh without overflow.
double liveTanh(double x) {
  if (x > 20.0) return 1.0;
  if (x < -20.0) return -1.0;
  final e2 = math.exp(2.0 * x);
  return (e2 - 1.0) / (e2 + 1.0);
}

/// Smooth max(x, 0): 0.5 * (x + sqrt(x^2 + w^2)). Derivative via
/// [liveSoftPlusSlope].
double liveSoftPositive(double x, double w) =>
    0.5 * (x + math.sqrt(x * x + w * w));

double liveSoftPositiveSlope(double x, double w) =>
    0.5 * (1.0 + x / math.sqrt(x * x + w * w));

/// Interpolates between [lo] and [hi] on a logarithmic scale for [t] in 0..1
/// (used for contact conductance so on/off ratios of 1e9 stay smooth).
double liveLogMix(double lo, double hi, double t) {
  final x = t.clamp(0.0, 1.0);
  return math.exp(math.log(lo) + (math.log(hi) - math.log(lo)) * x);
}

/// True when [value] is a usable finite number.
bool liveFinite(double value) => value.isFinite;

/// Reads a numeric parameter with a fallback. Throws ArgumentError when the
/// stored value is not a finite number.
double liveParam(Map<String, dynamic> p, String key, double fallback) {
  final raw = p[key];
  if (raw == null) return fallback;
  if (raw is! num) {
    throw ArgumentError('Parameter "$key" must be a number.');
  }
  final value = raw.toDouble();
  if (!value.isFinite) {
    throw ArgumentError('Parameter "$key" must be finite.');
  }
  return value;
}

/// Like [liveParam] but the value must be strictly positive.
double livePositive(Map<String, dynamic> p, String key, double fallback) {
  final value = liveParam(p, key, fallback);
  if (value <= 0.0) {
    throw ArgumentError('Parameter "$key" must be positive.');
  }
  return value;
}

/// Boolean parameter (accepts bool or 0/1).
bool liveFlag(Map<String, dynamic> p, String key, {bool fallback = false}) {
  final raw = p[key];
  if (raw == null) return fallback;
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  return fallback;
}
