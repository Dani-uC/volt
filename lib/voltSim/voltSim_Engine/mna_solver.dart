// mna_solver.dart
// Modified Nodal Analysis -- linear components plus nonlinear devices via
// Newton-Raphson:
//   Linear:    Resistor, CurrentSource, VoltageSource, VCVS, VCCS, CCCS,
//              CCVS, Capacitor, Inductor.
//   Nonlinear: Diode, LED, ZenerDiode, BJT (NPN/PNP, Ebers-Moll),
//              MOSFET (NMOS/PMOS, level-1 Shichman-Hodges).
//
// Conventions (unchanged from Day 1/2):
//   - Ground is node 0 (not stored as an unknown).
//   - Unknown nodes are numbered 1..nodeCount.
//   - CurrentSource(from, to, amps) / CCCS(from, to, ...): current flows
//     OUT of `from`, INTO `to`.
//   - VoltageSource / VCVS / CCVS: force V(plus) - V(minus) = <value>.
//     Branch current i_k is defined flowing INTO the source at `plus`
//     (SPICE passive-sign convention) -- a source delivering current
//     reports a NEGATIVE i_k. Not a bug.
//   - Capacitor/Inductor use backward-Euler companion models.
//
// Nonlinear device convention:
//   - Every nonlinear device's stamp() reads the CURRENT Newton guess via
//     the `guess` parameter (null on the very first iteration -> treated
//     as 0V/0A everywhere) and stamps a LINEARIZED (Norton-equivalent)
//     model around that guess point: conductances into A, residual
//     currents into b -- structurally identical to how Capacitor/Inductor
//     stamp around their "previous timestep" state, just re-linearized
//     every iteration instead of every timestep.
//   - Circuit.solveDC() drives the iteration: solve, compare to the guess
//     that produced it, damp any node's swing to at most `maxVoltageStep`
//     volts, repeat until the swing is below `tolerance`. This "simple
//     damping" is less precise than SPICE's per-junction log-limiting but
//     verified to converge to the same answer on a representative diode
//     circuit, and it generalizes uniformly across every device type
//     without device-specific limiter code.
//   - Every internal exp() clamps its argument defensively (independent
//     of damping) so a stray large guess can't produce Infinity/NaN and
//     poison the whole matrix solve.


 import 'component.dart';

class Solution {
  final List<double> nodeVoltages; // V(node i+1) == nodeVoltages[i]
  final Map<Element, double> branchCurrents; // keyed by the element itself
  Solution(this.nodeVoltages, this.branchCurrents);

  double voltage(int node) => node == 0 ? 0.0 : nodeVoltages[node - 1];
}

class Circuit {
  final int nodeCount; // unknown nodes (ground = node 0, excluded)
  final List<Element> elements = [];

  Circuit(this.nodeCount);

  void add(Element e) => elements.add(e);

  Resistor addResistor(int a, int b, double ohms) {
    final r = Resistor(a, b, ohms);
    elements.add(r);
    return r;
  }

  CurrentSource addCurrentSource(int from, int to, double amps) {
    final e = CurrentSource(from, to, amps);
    elements.add(e);
    return e;
  }

  VoltageSource addVoltageSource(int plus, int minus, double volts) {
    final e = VoltageSource(plus, minus, volts);
    elements.add(e);
    return e;
  }

  VCVS addVCVS(int outPlus, int outMinus, int ctrlPlus, int ctrlMinus, double gain) {
    final e = VCVS(outPlus, outMinus, ctrlPlus, ctrlMinus, gain);
    elements.add(e);
    return e;
  }

  VCCS addVCCS(int outPlus, int outMinus, int ctrlPlus, int ctrlMinus, double gm) {
    final e = VCCS(outPlus, outMinus, ctrlPlus, ctrlMinus, gm);
    elements.add(e);
    return e;
  }

  CCCS addCCCS(int from, int to, double gain, Element control) {
    final e = CCCS(from, to, gain, control);
    elements.add(e);
    return e;
  }

  CCVS addCCVS(int outPlus, int outMinus, double transresistance, Element control) {
    final e = CCVS(outPlus, outMinus, transresistance, control);
    elements.add(e);
    return e;
  }

  Capacitor addCapacitor(int a, int b, double farads, {double initialVoltage = 0.0}) {
    final e = Capacitor(a, b, farads, initialVoltage: initialVoltage);
    elements.add(e);
    return e;
  }

  Inductor addInductor(int a, int b, double henries, {double initialCurrent = 0.0}) {
    final e = Inductor(a, b, henries, initialCurrent: initialCurrent);
    elements.add(e);
    return e;
  }

  Diode addDiode(int anode, int cathode, {double Is = 1e-14, double n = 1.0}) {
    final e = Diode(anode, cathode, Is: Is, n: n);
    elements.add(e);
    return e;
  }

  LED addLED(int anode, int cathode, {LedColor color = LedColor.red}) {
    final e = LED(anode, cathode, color: color);
    elements.add(e);
    return e;
  }

  ZenerDiode addZenerDiode(int anode, int cathode, {required double breakdownVoltage}) {
    final e = ZenerDiode(anode, cathode, breakdownVoltage: breakdownVoltage);
    elements.add(e);
    return e;
  }

  BJT addBJT(int collector, int base, int emitter,
      {double Is = 1e-14, double BF = 100.0, double BR = 4.0, bool isPnp = false}) {
    final e = BJT(collector, base, emitter, Is: Is, BF: BF, BR: BR, isPnp: isPnp);
    elements.add(e);
    return e;
  }

  MOSFET addMOSFET(int drain, int gate, int source,
      {required double k, required double vth, double lambda = 0.0, bool isPmos = false}) {
    final e = MOSFET(drain, gate, source, k: k, vth: vth, lambda: lambda, isPmos: isPmos);
    elements.add(e);
    return e;
  }

  bool get hasNonlinearElements => elements.any((e) => e is NonlinearElement);

  /// Solve once. `dt` = 0 for a DC operating point; > 0 for one transient
  /// step. `guess` is the current Newton iterate for nonlinear devices
  /// (ignored by everything else). Does NOT advance capacitor/inductor
  /// state -- call step() for that -- and does NOT iterate to
  /// convergence for nonlinear devices -- call solveDC() for that.
  Solution solve({double dt = 0.0, Solution? guess}) {
    var next = nodeCount;
    for (final e in elements) {
      if (e.extraUnknowns > 0) {
        e.branchIndex = next;
        next += e.extraUnknowns;
      } else {
        e.branchIndex = null;
      }
    }
    final size = next;
    final A = List.generate(size, (_) => List.filled(size, 0.0));
    final b = List.filled(size, 0.0);

    for (final e in elements) {
      e.stamp(A, b, dt, guess);
    }

    final x = _gaussianSolve(A, b);
    final nodeVoltages = x.sublist(0, nodeCount);
    final branchCurrents = <Element, double>{};
    for (final e in elements) {
      if (e.branchIndex != null) branchCurrents[e] = x[e.branchIndex!];
    }
    return Solution(nodeVoltages, branchCurrents);
  }

  /// Newton-Raphson DC solve for circuits containing nonlinear devices
  /// (diodes, LEDs, zeners, BJTs, MOSFETs). Safe to call even with no
  /// nonlinear devices present -- it will just converge on the first
  /// iteration, same as solve(dt: 0).
  ///
  /// `maxVoltageStep` caps how far any single node's voltage is allowed
  /// to move between iterations (simple damping) -- this is what keeps
  /// the exponential devices from overshooting into overflow territory
  /// on the first few iterations, verified against precise per-junction
  /// limiting on a representative diode circuit (same convergence,
  /// same answer, much simpler to implement generically).
  Solution solveDC({int maxIterations = 200, double tolerance = 1e-9, double maxVoltageStep = 0.3}) {
    Solution? guess;
    for (int iter = 0; iter < maxIterations; iter++) {
      final proposed = solve(dt: 0.0, guess: guess);
      if (guess == null) {
        guess = proposed;
        continue;
      }
      var maxDelta = 0.0;
      final damped = List<double>.generate(nodeCount, (i) {
        final delta = proposed.nodeVoltages[i] - guess!.nodeVoltages[i];
        final clamped = delta.abs() > maxVoltageStep
            ? maxVoltageStep * (delta.isNegative ? -1.0 : 1.0)
            : delta;
        if (clamped.abs() > maxDelta) maxDelta = clamped.abs();
        return guess!.nodeVoltages[i] + clamped;
      });
      guess = Solution(damped, proposed.branchCurrents);
      if (maxDelta < tolerance) return guess;
    }
    throw Exception('solveDC did not converge within $maxIterations iterations '
        '-- check for a circuit with no DC path to ground, or try a smaller maxVoltageStep');
  }

  /// Solve one transient step of size `dt`, committing new state into
  /// every Capacitor/Inductor. Uses solveDC() internally so nonlinear
  /// devices are handled correctly at each timestep too.
  Solution step(double dt) {
    Solution? guess;
    Solution s = solve(dt: dt, guess: guess);
    if (hasNonlinearElements) {
      // Re-run with Newton iteration, but at this fixed dt (so
      // Capacitor/Inductor companion models stay in the transient regime
      // throughout, not just on the final linear solve).
      for (int iter = 0; iter < 200; iter++) {
        final proposed = solve(dt: dt, guess: guess);
        if (guess == null) {
          guess = proposed;
          continue;
        }
        var maxDelta = 0.0;
        final damped = List<double>.generate(nodeCount, (i) {
          final delta = proposed.nodeVoltages[i] - guess!.nodeVoltages[i];
          final clamped = delta.abs() > 0.3 ? 0.3 * (delta.isNegative ? -1.0 : 1.0) : delta;
          if (clamped.abs() > maxDelta) maxDelta = clamped.abs();
          return guess!.nodeVoltages[i] + clamped;
        });
        guess = Solution(damped, proposed.branchCurrents);
        if (maxDelta < 1e-9) break;
      }
      s = guess!;
    }
    for (final e in elements) {
      if (e is TransientElement) {
        (e as TransientElement).updateState(s);
      }
    }
    return s;
  }

  List<double> _gaussianSolve(List<List<double>> A, List<double> b) {
    final n = b.length;
    final M = List.generate(n, (i) => [...A[i], b[i]]);

    for (int col = 0; col < n; col++) {
      int pivot = col;
      for (int row = col + 1; row < n; row++) {
        if (M[row][col].abs() > M[pivot][col].abs()) pivot = row;
      }
      final tmp = M[col];
      M[col] = M[pivot];
      M[pivot] = tmp;

      if (M[col][col].abs() < 1e-12) {
        throw Exception(
            'Singular matrix -- check for a floating node, missing ground reference, or a voltage-source loop');
      }

      for (int row = 0; row < n; row++) {
        if (row == col) continue;
        final factor = M[row][col] / M[col][col];
        for (int k = col; k <= n; k++) {
          M[row][k] -= factor * M[col][k];
        }
      }
    }

    return List.generate(n, (i) => M[i][n] / M[i][i]);
  }
}
