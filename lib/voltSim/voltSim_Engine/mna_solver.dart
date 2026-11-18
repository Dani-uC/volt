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
  final List<double> nodeVoltages;

  /// First branch current for each element (kept for compatibility).
  final Map<Element, double> branchCurrents;

  /// All branch currents belonging to each element.
  final Map<Element, List<double>> _allBranchCurrents;

  Solution(
    this.nodeVoltages,
    this.branchCurrents, {
    Map<Element, List<double>>? allBranchCurrents,
  }) : _allBranchCurrents = allBranchCurrents ??
            {
              for (final entry in branchCurrents.entries)
                entry.key: [entry.value],
            };

  double voltage(int node) {
    if (node < 0 || node > nodeVoltages.length) {
      throw ArgumentError.value(
        node,
        'node',
        'Node must be between 0 and ${nodeVoltages.length}.',
      );
    }

    return node == 0 ? 0.0 : nodeVoltages[node - 1];
  }

  /// Returns the first branch current belonging to an element.
  double branchCurrent(Element element) {
    final current = branchCurrents[element];

    if (current == null) {
      throw ArgumentError(
        'This element has no branch current in this solution.',
      );
    }

    return current;
  }

  /// Returns all branch currents belonging to an element.
  List<double> branchCurrentsFor(Element element) {
    final currents = _allBranchCurrents[element];

    if (currents == null) {
      throw ArgumentError(
        'This element has no branch current in this solution.',
      );
    }

    return List.unmodifiable(currents);
  }
}


class Circuit {
  final int nodeCount; // unknown nodes (ground = node 0, excluded)
  final List<Element> elements = [];

  Circuit(this.nodeCount) {
    if (nodeCount < 0) {
      throw ArgumentError.value(
        nodeCount,
        'nodeCount',
        'Node count cannot be negative.',
      );
    }
  }
  void _validatePositiveFinite(double value, String parameter) {
    if (!value.isFinite || value <= 0) {
      throw ArgumentError.value(
        value,
        parameter,
        'Must be finite and greater than zero.',
      );
    }
  }

  void _validateControlReference(Element e) {
    Element? control;

    if (e is CCCS) {
      control = e.control;
    } else if (e is CCVS) {
      control = e.control;
    }

    if (control == null) return;

    if (!elements.contains(control)) {
      throw ArgumentError(
        'Controlled source control element must belong to this circuit.',
      );
    }

    if (control.extraUnknowns < 1) {
      throw ArgumentError(
        'Controlled source requires a control element with a branch current.',
      );
    }
  }

  void _validateFinite(double value, String parameter) {
    if (!value.isFinite) {
      throw ArgumentError.value(value, parameter, 'Must be finite.');
    }
  }

  void _validateComponentValues(Element e) {
    if (e is Resistor) {
      _validatePositiveFinite(e.resistance, 'resistance');
    } else if (e is Capacitor) {
      _validatePositiveFinite(e.capacitance, 'capacitance');
      _validateFinite(e.initialVoltage, 'initialVoltage');
    } else if (e is Inductor) {
      _validatePositiveFinite(e.inductance, 'inductance');
      _validateFinite(e.initialCurrent, 'initialCurrent');
    } else if (e is ZenerDiode) {
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.n, 'n');
      _validatePositiveFinite(e.Vt, 'Vt');
      _validatePositiveFinite(e.breakdownVoltage, 'breakdownVoltage');
      _validatePositiveFinite(e.breakdownIs, 'breakdownIs');
      _validatePositiveFinite(e.breakdownN, 'breakdownN');
    } else if (e is Diode) {
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.n, 'n');
      _validatePositiveFinite(e.Vt, 'Vt');
    } else if (e is BJT) {
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.BF, 'BF');
      _validatePositiveFinite(e.BR, 'BR');
      _validatePositiveFinite(e.Vt, 'Vt');
    } else if (e is MOSFET) {
      _validatePositiveFinite(e.k, 'k');
      _validatePositiveFinite(e.vth, 'vth');
      if (!e.lambda.isFinite || e.lambda < 0) {
        throw ArgumentError.value(
          e.lambda,
          'lambda',
          'Must be finite and non-negative.',
        );
      }
    } else if (e is VCVS) {
      _validateFinite(e.gain, 'gain');
    } else if (e is VCCS) {
      _validateFinite(e.gm, 'gm');
    } else if (e is CCCS) {
      _validateFinite(e.gain, 'gain');
    } else if (e is CCVS) {
      _validateFinite(e.transresistance, 'transresistance');
    }
  }

  void _validateNode(int node) {
    if (node < 0 || node > nodeCount) {
      throw ArgumentError.value(
        node,
        'node',
        'Node must be between 0 and $nodeCount.',
      );
    }
  }

  void add(Element e) {
    if (e is CCCS || e is CCVS) {
      final control = e is CCCS ? e.control : (e as CCVS).control;

      if (control.extraUnknowns < 1) {
        throw ArgumentError(
          'Controlled source requires a control element with a branch current.',
        );
      }
    }

    if (e is Resistor) {
      _validateNode(e.nodeA);
      _validateNode(e.nodeB);
    } else if (e is CurrentSource) {
      _validateNode(e.nodeFrom);
      _validateNode(e.nodeTo);
    } else if (e is VoltageSource) {
      _validateNode(e.nodePlus);
      _validateNode(e.nodeMinus);
    } else if (e is VCVS || e is VCCS) {
      if (e is VCVS) {
        _validateNode(e.outPlus);
        _validateNode(e.outMinus);
        _validateNode(e.ctrlPlus);
        _validateNode(e.ctrlMinus);
      } else if (e is VCCS) {
        _validateNode(e.outPlus);
        _validateNode(e.outMinus);
        _validateNode(e.ctrlPlus);
        _validateNode(e.ctrlMinus);
      }
    } else if (e is CCCS) {
      _validateNode(e.nodeFrom);
      _validateNode(e.nodeTo);
    } else if (e is CCVS) {
      _validateNode(e.outPlus);
      _validateNode(e.outMinus);
    } else if (e is Capacitor || e is Inductor) {
      if (e is Capacitor) {
        _validateNode(e.nodeA);
        _validateNode(e.nodeB);
      } else if (e is Inductor) {
        _validateNode(e.nodeA);
        _validateNode(e.nodeB);
      }
    } else if (e is Diode) {
      _validateNode(e.anode);
      _validateNode(e.cathode);
    } else if (e is ZenerDiode) {
      _validateNode(e.anode);
      _validateNode(e.cathode);
    } else if (e is BJT) {
      _validateNode(e.nodeC);
      _validateNode(e.nodeB);
      _validateNode(e.nodeE);
    } else if (e is MOSFET) {
      _validateNode(e.nodeD);
      _validateNode(e.nodeG);
      _validateNode(e.nodeS);
    }

    _validateComponentValues(e);

    elements.add(e);
  }

  Resistor addResistor(int a, int b, double ohms) {
    final r = Resistor(a, b, ohms);
    add(r);
    return r;
  }

  CurrentSource addCurrentSource(int from, int to, double amps) {
    final e = CurrentSource(from, to, amps);
    add(e);
    return e;
  }

  VoltageSource addVoltageSource(int plus, int minus, double volts) {
    final e = VoltageSource(plus, minus, volts);
    add(e);
    return e;
  }

  VCVS addVCVS(
    int outPlus,
    int outMinus,
    int ctrlPlus,
    int ctrlMinus,
    double gain,
  ) {
    final e = VCVS(outPlus, outMinus, ctrlPlus, ctrlMinus, gain);
    add(e);
    return e;
  }

  VCCS addVCCS(
    int outPlus,
    int outMinus,
    int ctrlPlus,
    int ctrlMinus,
    double gm,
  ) {
    final e = VCCS(outPlus, outMinus, ctrlPlus, ctrlMinus, gm);
    add(e);
    return e;
  }

  CCCS addCCCS(int from, int to, double gain, Element control) {
    final e = CCCS(from, to, gain, control);
    add(e);
    return e;
  }

  CCVS addCCVS(
    int outPlus,
    int outMinus,
    double transresistance,
    Element control,
  ) {
    final e = CCVS(outPlus, outMinus, transresistance, control);
    add(e);
    return e;
  }

  Capacitor addCapacitor(
    int a,
    int b,
    double farads, {
    double initialVoltage = 0.0,
  }) {
    final e = Capacitor(a, b, farads, initialVoltage: initialVoltage);
    add(e);
    return e;
  }

  Inductor addInductor(
    int a,
    int b,
    double henries, {
    double initialCurrent = 0.0,
  }) {
    final e = Inductor(a, b, henries, initialCurrent: initialCurrent);
    add(e);
    return e;
  }

  Diode addDiode(int anode, int cathode, {double Is = 1e-14, double n = 1.0}) {
    final e = Diode(anode, cathode, Is: Is, n: n);
    add(e);
    return e;
  }

  LED addLED(int anode, int cathode, {LedColor color = LedColor.red}) {
    final e = LED(anode, cathode, color: color);
    add(e);
    return e;
  }

  ZenerDiode addZenerDiode(
    int anode,
    int cathode, {
    required double breakdownVoltage,
  }) {
    final e = ZenerDiode(anode, cathode, breakdownVoltage: breakdownVoltage);
    add(e);
    return e;
  }

  BJT addBJT(
    int collector,
    int base,
    int emitter, {
    double Is = 1e-14,
    double BF = 100.0,
    double BR = 4.0,
    bool isPnp = false,
  }) {
    final e = BJT(
      collector,
      base,
      emitter,
      Is: Is,
      BF: BF,
      BR: BR,
      isPnp: isPnp,
    );
    add(e);
    return e;
  }

  MOSFET addMOSFET(
    int drain,
    int gate,
    int source, {
    required double k,
    required double vth,
    double lambda = 0.0,
    bool isPmos = false,
  }) {
    final e = MOSFET(
      drain,
      gate,
      source,
      k: k,
      vth: vth,
      lambda: lambda,
      isPmos: isPmos,
    );
    add(e);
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
      _validateComponentValues(e);
      _validateControlReference(e);

      final extraUnknowns = e.extraUnknowns;

      if (extraUnknowns < 0) {
        throw ArgumentError.value(
          extraUnknowns,
          'extraUnknowns',
          'Cannot be negative.',
        );
      }

      if (extraUnknowns > 0) {
        e.branchIndex = next;
        next += extraUnknowns;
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

  Solution solveDC({
    int maxIterations = 200,
    double tolerance = 1e-9,
    double maxVoltageStep = 0.3,
  }) {
    if (maxIterations <= 0) {
      throw ArgumentError.value(
        maxIterations,
        'maxIterations',
        'Must be greater than zero.',
      );
    }

    if (!tolerance.isFinite || tolerance <= 0) {
      throw ArgumentError.value(
        tolerance,
        'tolerance',
        'Must be finite and greater than zero.',
      );
    }

    if (!maxVoltageStep.isFinite || maxVoltageStep <= 0) {
      throw ArgumentError.value(
        maxVoltageStep,
        'maxVoltageStep',
        'Must be finite and greater than zero.',
      );
    }
    Solution guess = Solution(
      List<double>.filled(nodeCount, 0.0),
      <Element, double>{},
    );

    for (int iter = 0; iter < maxIterations; iter++) {
      final proposed = solve(dt: 0.0, guess: guess);

      var maxDelta = 0.0;

      final damped = List<double>.generate(nodeCount, (i) {
        final delta = proposed.nodeVoltages[i] - guess.nodeVoltages[i];

        final clamped = delta.abs() > maxVoltageStep
            ? maxVoltageStep * (delta.isNegative ? -1.0 : 1.0)
            : delta;

        if (clamped.abs() > maxDelta) {
          maxDelta = clamped.abs();
        }

        return guess.nodeVoltages[i] + clamped;
      });

      bool currentsConverged = true;

      for (final entry in proposed.branchCurrents.entries) {
        final previousCurrent = guess.branchCurrents[entry.key];

        if (previousCurrent == null) {
          currentsConverged = false;
          break;
        }

        final currentDelta = (entry.value - previousCurrent).abs();

        final currentScale = entry.value.abs() > previousCurrent.abs()
            ? entry.value.abs()
            : previousCurrent.abs();

        final currentTolerance = 1e-9 + 1e-6 * currentScale;

        if (!currentDelta.isFinite || currentDelta > currentTolerance) {
          currentsConverged = false;
          break;
        }
      }

      guess = Solution(damped, proposed.branchCurrents);

      if (maxDelta < tolerance && currentsConverged) {
        return guess;
      }
    }

    throw StateError(
      'DC Newton-Raphson solver failed to converge '
      'within $maxIterations iterations. '
      'Check circuit connectivity and nonlinear device models, '
      'or try a smaller maxVoltageStep.',
    );
  }

  /// Solve one transient step of size `dt`, committing new state into
  /// every Capacitor/Inductor. Uses solveDC() internally so nonlinear
  /// devices are handled correctly at each timestep too.

  Solution step(double dt) {
    if (dt <= 0 || !dt.isFinite) {
      throw ArgumentError.value(
        dt,
        'dt',
        'Transient time step must be finite and greater than zero.',
      );
    }

    Solution? guess;

    if (hasNonlinearElements) {
      bool converged = false;

      for (int iter = 0; iter < 200; iter++) {
        final proposed = solve(dt: dt, guess: guess);

        final previous = guess;

        if (previous == null) {
          guess = proposed;
          continue;
        }

        var maxDelta = 0.0;

        final damped = List<double>.generate(nodeCount, (i) {
          final delta = proposed.nodeVoltages[i] - previous.nodeVoltages[i];

          final clamped = delta.abs() > 0.3
              ? 0.3 * (delta.isNegative ? -1.0 : 1.0)
              : delta;

          if (clamped.abs() > maxDelta) {
            maxDelta = clamped.abs();
          }

          return previous.nodeVoltages[i] + clamped;
        });

        // Check branch-current convergence.
        bool currentsConverged = true;

        for (final entry in proposed.branchCurrents.entries) {
          final previousCurrent = previous.branchCurrents[entry.key];

          if (previousCurrent == null) {
            currentsConverged = false;
            break;
          }

          final currentDelta = (entry.value - previousCurrent).abs();

          final currentScale = entry.value.abs() > previousCurrent.abs()
              ? entry.value.abs()
              : previousCurrent.abs();

          final currentTolerance = 1e-9 + 1e-6 * currentScale;

          if (!currentDelta.isFinite || currentDelta > currentTolerance) {
            currentsConverged = false;
            break;
          }
        }

        guess = Solution(damped, proposed.branchCurrents);

        if (maxDelta < 1e-9 && currentsConverged) {
          converged = true;
          break;
        }
      }

      if (!converged) {
        throw StateError(
          'Transient Newton-Raphson solver failed to converge '
          'within 200 iterations.',
        );
      }
    }

    final s = hasNonlinearElements ? guess! : solve(dt: dt);

    for (final element in elements) {
      if (element is TransientElement) {
        (element as TransientElement).updateState(s);
      }
    }

    return s;
  }

  List<double> _gaussianSolve(List<List<double>> A, List<double> b) {
    final n = b.length;

    if (A.length != n || A.any((row) => row.length != n)) {
      throw ArgumentError('Matrix must be square and match vector size.');
    }

    if (n == 0) {
      return [];
    }

    for (int i = 0; i < n; i++) {
      if (!b[i].isFinite || A[i].any((value) => !value.isFinite)) {
        throw StateError('Matrix contains NaN or infinite values.');
      }
    }

    final M = List.generate(n, (i) => [...A[i], b[i]]);

    for (int col = 0; col < n; col++) {
      int pivot = col;

      for (int row = col + 1; row < n; row++) {
        if (M[row][col].abs() > M[pivot][col].abs()) {
          pivot = row;
        }
      }

      if (M[pivot][col] == 0.0) {
        throw StateError(
          'Singular matrix. '
          'Check for floating nodes, missing ground references, '
          'or voltage-source loops.',
        );
      }

      final tmp = M[col];
      M[col] = M[pivot];
      M[pivot] = tmp;

      final pivotValue = M[col][col];

      for (int row = 0; row < n; row++) {
        if (row == col) continue;

        final factor = M[row][col] / pivotValue;

        for (int k = col; k <= n; k++) {
          M[row][k] -= factor * M[col][k];
        }

        if (M[row].any((value) => !value.isFinite)) {
          throw StateError(
            'Numerical instability detected during Gaussian elimination.',
          );
        }
      }
    }

    final result = List<double>.generate(n, (i) => M[i][n] / M[i][i]);

    if (result.any((value) => !value.isFinite)) {
      throw StateError('Solver produced NaN or infinite results.');
    }

    return result;
  }
}
