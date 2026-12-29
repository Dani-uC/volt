// mna_solver.dart
import 'dart:math' as math;
import 'dart:typed_data';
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
//   - Circuit.solveDC() drives the iteration the way SPICE does:
//       1. Newton-Raphson with per-junction voltage limiting (pnjlim for
//          diode/BJT junctions, fetlim for MOSFET gates) and a small
//          shunt conductance (gmin) across every junction. Each device
//          linearizes at its own limited junction voltage, so a single
//          step can never fling an exponential far past its trust region.
//          Convergence also requires that no device had to limit.
//       2. If that fails: gmin stepping (heavy shunts to ground on every
//          node, relaxed decade by decade, each solution seeding the next).
//       3. If that fails: source stepping (independent sources ramped from
//          0 to 100%, each solution seeding the next).
//       4. Last resort: the original per-node damped Newton
//          (`maxVoltageStep`), so nothing that converged before regresses.
//   - Circuit.step() uses the same limited Newton at every timepoint and,
//     like SPICE, cuts the timestep in half (recursively) when a step
//     cannot converge, instead of aborting the whole simulation.
//   - Every internal exp() clamps its argument defensively (independent
//     of limiting) so a stray large guess can't produce Infinity/NaN and
//     poison the whole matrix solve.

import 'ac_analysis.dart';
import 'component.dart';
import 'sparse_matrix.dart';

export 'ac_analysis.dart';
import 'live_base.dart';

/// Thrown when Newton-Raphson cannot converge (including when it runs into
/// a singular or non-finite matrix part-way through the iteration).
/// Extends [StateError] so existing `on StateError` / `throwsStateError`
/// handling keeps working.
class ConvergenceError extends StateError {
  ConvergenceError(super.message);
}

/// Singular (or numerically singular) matrix; recoverable with GMIN.
class _SingularMatrixError extends StateError {
  _SingularMatrixError(super.message);
}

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
  }) : _allBranchCurrents =
           allBranchCurrents ??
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
  double _simulationTime = 0.0;
  double get simulationTime => _simulationTime;
  Solution? _lastSolution;

  /// Extra conductance from every node to ground. Non-zero only while gmin
  /// stepping is running (see [_gminStepping]).
  double _gshunt = 0.0;

  /// Relative tolerance on node voltages for limited-Newton convergence,
  /// added to the absolute `tolerance`. Newton converges quadratically, so
  /// a relative step this small means the true error is far below it.
  /// Newton stops when an update is below this fraction of the value.
  double relativeTolerance = 1e-6;

  /// Maximum number of times a transient step may be halved before the
  /// simulation gives up (dt / 2^N).
  static const int _maxStepCuts = 10;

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

  void _validateWaveformSource(
    SourceWaveform waveform,
    double amplitude,
    double frequency,
    double offset,
    double phaseRadians,
    double dutyCycle,
    double low,
    double high,
    double delay,
    double riseTime,
    double fallTime,
    double pulseWidth,
    double period,
  ) {
    _validateFinite(amplitude, 'amplitude');
    _validatePositiveFinite(frequency, 'frequency');
    _validateFinite(offset, 'offset');
    _validateFinite(phaseRadians, 'phaseRadians');
    if (waveform == SourceWaveform.square &&
        (!dutyCycle.isFinite || dutyCycle <= 0.0 || dutyCycle >= 1.0)) {
      throw ArgumentError.value(
        dutyCycle,
        'dutyCycle',
        'Must be finite and between 0 and 1 inclusive.',
      );
    }
    if (waveform == SourceWaveform.pulse) {
      _validateFinite(low, 'low');
      _validateFinite(high, 'high');
      _validateFinite(delay, 'delay');
      _validateFinite(riseTime, 'riseTime');
      _validateFinite(fallTime, 'fallTime');
      _validatePositiveFinite(pulseWidth, 'pulseWidth');
      _validatePositiveFinite(period, 'period');
      if (delay < 0 ||
          riseTime < 0 ||
          fallTime < 0 ||
          riseTime + pulseWidth + fallTime >= period) {
        throw ArgumentError(
          'Pulse timing must be non-negative and fit within the period.',
        );
      }
    }
  }

  void _validateComponentValues(Element e) {
    if (e is Resistor) {
      _validatePositiveFinite(e.resistance, 'resistance');
    } else if (e is Potentiometer) {
      _validatePositiveFinite(e.resistance, 'resistance');

      if (!e.position.isFinite || e.position < 0.0 || e.position > 1.0) {
        throw ArgumentError.value(
          e.position,
          'position',
          'Must be finite and strictly between 0 and 1.',
        );
      }
    } else if (e is VariableResistor) {
      _validatePositiveFinite(e.maxResistance, 'maxResistance');
      if (!e.position.isFinite || e.position < 0 || e.position > 1)
        throw ArgumentError.value(
          e.position,
          'position',
          'Must be finite and in [0,1].',
        );
    } else if (e is NTCThermistor) {
      _validatePositiveFinite(e.nominalResistance, 'nominalResistance');
      _validatePositiveFinite(e.beta, 'beta');
      _validatePositiveFinite(e.temperature, 'temperature');
      _validatePositiveFinite(e.referenceTemperature, 'referenceTemperature');
      _validatePositiveFinite(e.resistance, 'calculated resistance');
    } else if (e is PTCThermistor) {
      _validatePositiveFinite(e.nominalResistance, 'nominalResistance');
      _validatePositiveFinite(e.alpha, 'alpha');
      _validatePositiveFinite(e.temperature, 'temperature');
      _validatePositiveFinite(e.referenceTemperature, 'referenceTemperature');
      _validatePositiveFinite(e.resistance, 'calculated resistance');
    } else if (e is Photoresistor) {
      _validatePositiveFinite(e.referenceResistance, 'referenceResistance');
      _validatePositiveFinite(e.illuminationLux, 'illuminationLux');
      _validatePositiveFinite(e.referenceLux, 'referenceLux');
      _validatePositiveFinite(e.gamma, 'gamma');
      _validatePositiveFinite(e.resistance, 'calculated resistance');
    } else if (e is Varistor) {
      _validatePositiveFinite(e.referenceVoltage, 'referenceVoltage');
      _validatePositiveFinite(e.referenceCurrent, 'referenceCurrent');
      _validatePositiveFinite(e.alpha, 'alpha');
    } else if (e is CrystalResonator) {
      _validatePositiveFinite(e.motionalResistance, 'motionalResistance');
      _validatePositiveFinite(e.motionalInductance, 'motionalInductance');
      _validatePositiveFinite(e.motionalCapacitance, 'motionalCapacitance');
      _validatePositiveFinite(e.shuntCapacitance, 'shuntCapacitance');
    } else if (e is CoupledInductors) {
      _validatePositiveFinite(e.inductance1, 'inductance1');
      _validatePositiveFinite(e.inductance2, 'inductance2');
      if (!e.coupling.isFinite || e.coupling < 0 || e.coupling >= 1)
        throw ArgumentError.value(
          e.coupling,
          'coupling',
          'Must be finite and in [0,1).',
        );
    } else if (e is Transformer) {
      _validatePositiveFinite(e.turnsRatio, 'turnsRatio');
    } else if (e is WaveformVoltageSource) {
      _validateWaveformSource(
        e.waveform,
        e.amplitude,
        e.frequency,
        e.offset,
        e.phaseRadians,
        e.dutyCycle,
        e.low,
        e.high,
        e.delay,
        e.riseTime,
        e.fallTime,
        e.pulseWidth,
        e.period,
      );
    } else if (e is WaveformCurrentSource) {
      _validateWaveformSource(
        e.waveform,
        e.amplitude,
        e.frequency,
        e.offset,
        e.phaseRadians,
        e.dutyCycle,
        e.low,
        e.high,
        e.delay,
        e.riseTime,
        e.fallTime,
        e.pulseWidth,
        e.period,
      );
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
    } else if (e is Photodiode) {
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.n, 'n');
      _validatePositiveFinite(e.Vt, 'Vt');
      _validateFinite(e.photocurrent, 'photocurrent');
      if (e.photocurrent < 0)
        throw ArgumentError.value(
          e.photocurrent,
          'photocurrent',
          'Must be non-negative.',
        );
    } else if (e is SchottkyDiode) {
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.n, 'n');
      _validatePositiveFinite(e.Vt, 'Vt');
    } else if (e is TVSDiode) {
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.n, 'n');
      _validatePositiveFinite(e.Vt, 'Vt');
      _validatePositiveFinite(e.breakdownVoltage, 'breakdownVoltage');
      _validatePositiveFinite(e.breakdownIs, 'breakdownIs');
      _validatePositiveFinite(e.breakdownN, 'breakdownN');
    } else if (e is TunnelDiode) {
      _validatePositiveFinite(e.peakCurrent, 'peakCurrent');
      _validatePositiveFinite(e.peakVoltage, 'peakVoltage');
      _validatePositiveFinite(e.valleyConductance, 'valleyConductance');
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.n, 'n');
      _validatePositiveFinite(e.Vt, 'Vt');
    } else if (e is DIAC) {
      _validatePositiveFinite(e.breakoverVoltage, 'breakoverVoltage');
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.n, 'n');
      _validatePositiveFinite(e.Vt, 'Vt');
      _validatePositiveFinite(e.offConductance, 'offConductance');
    } else if (e is TRIAC) {
      _validatePositiveFinite(e.onConductance, 'onConductance');
      _validatePositiveFinite(e.offConductance, 'offConductance');
      _validatePositiveFinite(e.gateTriggerVoltage, 'gateTriggerVoltage');
      _validatePositiveFinite(e.transitionVoltage, 'transitionVoltage');
      _validatePositiveFinite(e.gateIs, 'gateIs');
      _validatePositiveFinite(e.gateN, 'gateN');
      _validatePositiveFinite(e.Vt, 'Vt');
    } else if (e is Phototransistor) {
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.BF, 'BF');
      _validatePositiveFinite(e.BR, 'BR');
      _validatePositiveFinite(e.Vt, 'Vt');
      _validateFinite(e.photocurrent, 'photocurrent');
      if (e.photocurrent < 0)
        throw ArgumentError.value(
          e.photocurrent,
          'photocurrent',
          'Must be non-negative.',
        );
    } else if (e is BJT) {
      _validatePositiveFinite(e.Is, 'Is');
      _validatePositiveFinite(e.BF, 'BF');
      _validatePositiveFinite(e.BR, 'BR');
      _validatePositiveFinite(e.Vt, 'Vt');
    } else if (e is JFET) {
      _validatePositiveFinite(e.idss, 'idss');
      _validatePositiveFinite(e.pinchOffVoltage, 'pinchOffVoltage');
      _validatePositiveFinite(e.k, 'k');
      _validateFinite(e.vth, 'vth');
      if (!e.lambda.isFinite || e.lambda < 0)
        throw ArgumentError.value(
          e.lambda,
          'lambda',
          'Must be finite and non-negative.',
        );
    } else if (e is DepletionModeMOSFET) {
      _validatePositiveFinite(e.thresholdMagnitude, 'thresholdMagnitude');
      _validatePositiveFinite(e.k, 'k');
      _validateFinite(e.vth, 'vth');
      if (!e.lambda.isFinite || e.lambda < 0)
        throw ArgumentError.value(
          e.lambda,
          'lambda',
          'Must be finite and non-negative.',
        );
    } else if (e is EnhancementModeMOSFET) {
      _validatePositiveFinite(e.thresholdMagnitude, 'thresholdMagnitude');
      _validatePositiveFinite(e.k, 'k');
      _validateFinite(e.vth, 'vth');
      if (!e.lambda.isFinite || e.lambda < 0)
        throw ArgumentError.value(
          e.lambda,
          'lambda',
          'Must be finite and non-negative.',
        );
    } else if (e is IGBT) {
      _validatePositiveFinite(e.k, 'k');
      _validatePositiveFinite(e.vth, 'vth');
      if (!e.lambda.isFinite || e.lambda < 0)
        throw ArgumentError.value(
          e.lambda,
          'lambda',
          'Must be finite and non-negative.',
        );
    } else if (e is MOSFET) {
      _validatePositiveFinite(e.k, 'k');
      _validateFinite(e.vth, 'vth');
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
    } else if (e is OperationalAmplifier) {
      _validatePositiveFinite(e.openLoopGain, 'openLoopGain');
      _validatePositiveFinite(e.inputResistance, 'inputResistance');
      _validatePositiveFinite(e.outputResistance, 'outputResistance');
      _validateFinite(e.outputLow, 'outputLow');
      _validateFinite(e.outputHigh, 'outputHigh');
      _validateFinite(e.offsetVoltage, 'offsetVoltage');
      if (e.outputLow >= e.outputHigh) {
        throw ArgumentError(
          'Operational amplifier outputLow must be below outputHigh.',
        );
      }
      if (e.hysteretic) {
        _validateFinite(e.upperThreshold, 'upperThreshold');
        _validateFinite(e.lowerThreshold, 'lowerThreshold');
        if (e.lowerThreshold >= e.upperThreshold) {
          throw ArgumentError(
            'Schmitt trigger lowerThreshold must be below upperThreshold.',
          );
        }
      }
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

    if (e is LiveElement) {
      for (final node in e.liveNodes) {
        _validateNode(node);
      }
    } else if (e is NetworkElement) {
      for (final node in e.nodes) {
        _validateNode(node);
      }
    } else if (e is Resistor) {
      _validateNode(e.nodeA);
      _validateNode(e.nodeB);
    } else if (e is Potentiometer) {
      _validateNode(e.nodeA);
      _validateNode(e.nodeW);
      _validateNode(e.nodeB);
    } else if (e is VariableResistor ||
        e is NTCThermistor ||
        e is PTCThermistor ||
        e is Photoresistor ||
        e is Varistor ||
        e is CrystalResonator) {
      if (e is VariableResistor) {
        _validateNode(e.nodeA);
        _validateNode(e.nodeB);
      } else if (e is NTCThermistor) {
        _validateNode(e.nodeA);
        _validateNode(e.nodeB);
      } else if (e is PTCThermistor) {
        _validateNode(e.nodeA);
        _validateNode(e.nodeB);
      } else if (e is Photoresistor) {
        _validateNode(e.nodeA);
        _validateNode(e.nodeB);
      } else if (e is Varistor) {
        _validateNode(e.nodeA);
        _validateNode(e.nodeB);
      } else if (e is CrystalResonator) {
        _validateNode(e.nodeA);
        _validateNode(e.nodeB);
      }
    } else if (e is CoupledInductors) {
      _validateNode(e.nodeA);
      _validateNode(e.nodeB);
      _validateNode(e.nodeC);
      _validateNode(e.nodeD);
    } else if (e is Transformer) {
      _validateNode(e.primaryPlus);
      _validateNode(e.primaryMinus);
      _validateNode(e.secondaryPlus);
      _validateNode(e.secondaryMinus);
    } else if (e is CurrentSource) {
      _validateNode(e.nodeFrom);
      _validateNode(e.nodeTo);
    } else if (e is VoltageSource) {
      _validateNode(e.nodePlus);
      _validateNode(e.nodeMinus);
    } else if (e is WaveformVoltageSource) {
      _validateNode(e.nodePlus);
      _validateNode(e.nodeMinus);
    } else if (e is WaveformCurrentSource) {
      _validateNode(e.nodeFrom);
      _validateNode(e.nodeTo);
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
    } else if (e is Photodiode ||
        e is SchottkyDiode ||
        e is TVSDiode ||
        e is TunnelDiode ||
        e is DIAC) {
      if (e is Photodiode) {
        _validateNode(e.anode);
        _validateNode(e.cathode);
      } else if (e is Diode) {
        _validateNode(e.anode);
        _validateNode(e.cathode);
      } else if (e is ZenerDiode) {
        _validateNode(e.anode);
        _validateNode(e.cathode);
      } else if (e is TunnelDiode) {
        _validateNode(e.anode);
        _validateNode(e.cathode);
      } else if (e is DIAC) {
        _validateNode(e.terminal1);
        _validateNode(e.terminal2);
      }
    } else if (e is TRIAC) {
      _validateNode(e.mt1);
      _validateNode(e.mt2);
      _validateNode(e.gate);
    } else if (e is BJT) {
      _validateNode(e.nodeC);
      _validateNode(e.nodeB);
      _validateNode(e.nodeE);
    } else if (e is MOSFET) {
      _validateNode(e.nodeD);
      _validateNode(e.nodeG);
      _validateNode(e.nodeS);
    } else if (e is OperationalAmplifier) {
      _validateNode(e.nonInvertingInput);
      _validateNode(e.invertingInput);
      _validateNode(e.output);
    }

    _validateComponentValues(e);

    elements.add(e);
    _lastSolution = null;
  }

  Resistor addResistor(int a, int b, double ohms) {
    final r = Resistor(a, b, ohms);
    add(r);
    return r;
  }

  Potentiometer addPotentiometer(
    int a,
    int w,
    int b,
    double ohms,
    double position,
  ) {
    final e = Potentiometer(a, w, b, ohms, position);
    add(e);
    return e;
  }

  VariableResistor addVariableResistor(
    int a,
    int b,
    double maxResistance,
    double position,
  ) {
    final e = VariableResistor(a, b, maxResistance, position);
    add(e);
    return e;
  }

  NTCThermistor addNTCThermistor(
    int a,
    int b,
    double r0,
    double beta,
    double temperature, {
    double referenceTemperature = 298.15,
  }) {
    final e = NTCThermistor(
      a,
      b,
      r0,
      beta,
      temperature,
      referenceTemperature: referenceTemperature,
    );
    add(e);
    return e;
  }

  PTCThermistor addPTCThermistor(
    int a,
    int b,
    double r0,
    double alpha,
    double temperature, {
    double referenceTemperature = 298.15,
  }) {
    final e = PTCThermistor(
      a,
      b,
      r0,
      alpha,
      temperature,
      referenceTemperature: referenceTemperature,
    );
    add(e);
    return e;
  }

  Photoresistor addPhotoresistor(
    int a,
    int b,
    double referenceResistance,
    double illuminationLux, {
    double referenceLux = 10.0,
    double gamma = 0.7,
  }) {
    final e = Photoresistor(
      a,
      b,
      referenceResistance,
      illuminationLux,
      referenceLux: referenceLux,
      gamma: gamma,
    );
    add(e);
    return e;
  }

  Varistor addVaristor(
    int a,
    int b, {
    double referenceVoltage = 100.0,
    double referenceCurrent = 1e-3,
    double alpha = 5.0,
  }) {
    final e = Varistor(
      a,
      b,
      referenceVoltage: referenceVoltage,
      referenceCurrent: referenceCurrent,
      alpha: alpha,
    );
    add(e);
    return e;
  }

  CrystalResonator addCrystalResonator(
    int a,
    int b, {
    required double motionalResistance,
    required double motionalInductance,
    required double motionalCapacitance,
    double shuntCapacitance = 1e-12,
  }) {
    final e = CrystalResonator(
      a,
      b,
      motionalResistance: motionalResistance,
      motionalInductance: motionalInductance,
      motionalCapacitance: motionalCapacitance,
      shuntCapacitance: shuntCapacitance,
    );
    add(e);
    return e;
  }

  CoupledInductors addCoupledInductors(
    int a,
    int b,
    int c,
    int d,
    double l1,
    double l2,
    double coupling,
  ) {
    final e = CoupledInductors(a, b, c, d, l1, l2, coupling);
    add(e);
    return e;
  }

  Transformer addTransformer(
    int pPlus,
    int pMinus,
    int sPlus,
    int sMinus,
    double turnsRatio,
  ) {
    final e = Transformer(pPlus, pMinus, sPlus, sMinus, turnsRatio);
    add(e);
    return e;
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

  WaveformVoltageSource addACVoltageSource(
    int plus,
    int minus,
    double rmsVolts,
    double frequencyHz, {
    double phaseRadians = 0.0,
    double offset = 0.0,
  }) => _addVoltageWaveform(
    plus,
    minus,
    SourceWaveform.sine,
    amplitude: rmsVolts * math.sqrt(2.0),
    frequency: frequencyHz,
    phaseRadians: phaseRadians,
    offset: offset,
  );

  WaveformCurrentSource addACCurrentSource(
    int from,
    int to,
    double rmsAmps,
    double frequencyHz, {
    double phaseRadians = 0.0,
    double offset = 0.0,
  }) => _addCurrentWaveform(
    from,
    to,
    SourceWaveform.sine,
    amplitude: rmsAmps * math.sqrt(2.0),
    frequency: frequencyHz,
    phaseRadians: phaseRadians,
    offset: offset,
  );

  WaveformVoltageSource addSinusoidalVoltageSource(
    int plus,
    int minus,
    double peakVolts,
    double frequencyHz, {
    double phaseRadians = 0.0,
    double offset = 0.0,
  }) => _addVoltageWaveform(
    plus,
    minus,
    SourceWaveform.sine,
    amplitude: peakVolts,
    frequency: frequencyHz,
    phaseRadians: phaseRadians,
    offset: offset,
  );

  WaveformCurrentSource addSinusoidalCurrentSource(
    int from,
    int to,
    double peakAmps,
    double frequencyHz, {
    double phaseRadians = 0.0,
    double offset = 0.0,
  }) => _addCurrentWaveform(
    from,
    to,
    SourceWaveform.sine,
    amplitude: peakAmps,
    frequency: frequencyHz,
    phaseRadians: phaseRadians,
    offset: offset,
  );

  WaveformVoltageSource addPulseVoltageSource(
    int plus,
    int minus, {
    required double low,
    required double high,
    required double period,
    double delay = 0.0,
    double riseTime = 0.0,
    double fallTime = 0.0,
    required double pulseWidth,
  }) => _addVoltageWaveform(
    plus,
    minus,
    SourceWaveform.pulse,
    low: low,
    high: high,
    period: period,
    delay: delay,
    riseTime: riseTime,
    fallTime: fallTime,
    pulseWidth: pulseWidth,
  );

  WaveformCurrentSource addPulseCurrentSource(
    int from,
    int to, {
    required double low,
    required double high,
    required double period,
    double delay = 0.0,
    double riseTime = 0.0,
    double fallTime = 0.0,
    required double pulseWidth,
  }) => _addCurrentWaveform(
    from,
    to,
    SourceWaveform.pulse,
    low: low,
    high: high,
    period: period,
    delay: delay,
    riseTime: riseTime,
    fallTime: fallTime,
    pulseWidth: pulseWidth,
  );

  WaveformVoltageSource addSquareWaveVoltageSource(
    int plus,
    int minus,
    double amplitude,
    double frequencyHz, {
    double offset = 0.0,
    double dutyCycle = 0.5,
    double phaseRadians = 0.0,
  }) => _addVoltageWaveform(
    plus,
    minus,
    SourceWaveform.square,
    amplitude: amplitude,
    frequency: frequencyHz,
    offset: offset,
    dutyCycle: dutyCycle,
    phaseRadians: phaseRadians,
  );

  WaveformCurrentSource addSquareWaveCurrentSource(
    int from,
    int to,
    double amplitude,
    double frequencyHz, {
    double offset = 0.0,
    double dutyCycle = 0.5,
    double phaseRadians = 0.0,
  }) => _addCurrentWaveform(
    from,
    to,
    SourceWaveform.square,
    amplitude: amplitude,
    frequency: frequencyHz,
    offset: offset,
    dutyCycle: dutyCycle,
    phaseRadians: phaseRadians,
  );

  WaveformVoltageSource addTriangleWaveSource(
    int plus,
    int minus,
    double amplitude,
    double frequencyHz, {
    double offset = 0.0,
    double phaseRadians = 0.0,
  }) => _addVoltageWaveform(
    plus,
    minus,
    SourceWaveform.triangle,
    amplitude: amplitude,
    frequency: frequencyHz,
    offset: offset,
    phaseRadians: phaseRadians,
  );

  WaveformVoltageSource addSawtoothWaveSource(
    int plus,
    int minus,
    double amplitude,
    double frequencyHz, {
    double offset = 0.0,
    double phaseRadians = 0.0,
  }) => _addVoltageWaveform(
    plus,
    minus,
    SourceWaveform.sawtooth,
    amplitude: amplitude,
    frequency: frequencyHz,
    offset: offset,
    phaseRadians: phaseRadians,
  );

  WaveformVoltageSource _addVoltageWaveform(
    int plus,
    int minus,
    SourceWaveform waveform, {
    double amplitude = 1.0,
    double frequency = 1.0,
    double offset = 0.0,
    double phaseRadians = 0.0,
    double dutyCycle = 0.5,
    double low = 0.0,
    double high = 1.0,
    double delay = 0.0,
    double riseTime = 0.0,
    double fallTime = 0.0,
    double pulseWidth = 0.5,
    double period = 1.0,
  }) {
    final e = WaveformVoltageSource(
      nodePlus: plus,
      nodeMinus: minus,
      waveform: waveform,
      amplitude: amplitude,
      frequency: frequency,
      offset: offset,
      phaseRadians: phaseRadians,
      dutyCycle: dutyCycle,
      low: low,
      high: high,
      delay: delay,
      riseTime: riseTime,
      fallTime: fallTime,
      pulseWidth: pulseWidth,
      period: period,
    );
    add(e);
    return e;
  }

  WaveformCurrentSource _addCurrentWaveform(
    int from,
    int to,
    SourceWaveform waveform, {
    double amplitude = 1.0,
    double frequency = 1.0,
    double offset = 0.0,
    double phaseRadians = 0.0,
    double dutyCycle = 0.5,
    double low = 0.0,
    double high = 1.0,
    double delay = 0.0,
    double riseTime = 0.0,
    double fallTime = 0.0,
    double pulseWidth = 0.5,
    double period = 1.0,
  }) {
    final e = WaveformCurrentSource(
      nodeFrom: from,
      nodeTo: to,
      waveform: waveform,
      amplitude: amplitude,
      frequency: frequency,
      offset: offset,
      phaseRadians: phaseRadians,
      dutyCycle: dutyCycle,
      low: low,
      high: high,
      delay: delay,
      riseTime: riseTime,
      fallTime: fallTime,
      pulseWidth: pulseWidth,
      period: period,
    );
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

  IdealOpAmp addIdealOpAmp(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 1e6,
    double inputResistance = 1e12,
    double outputResistance = 1e-3,
    double outputLow = -15.0,
    double outputHigh = 15.0,
    double offsetVoltage = 0.0,
  }) {
    final e = IdealOpAmp(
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
    add(e);
    return e;
  }

  NonIdealOpAmp addNonIdealOpAmp(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 100000.0,
    double inputResistance = 2e6,
    double outputResistance = 75.0,
    double outputLow = -12.0,
    double outputHigh = 12.0,
    double offsetVoltage = 0.0,
  }) {
    final e = NonIdealOpAmp(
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
    add(e);
    return e;
  }

  LM741 addLM741(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 200000.0,
    double inputResistance = 2e6,
    double outputResistance = 75.0,
    double outputLow = -13.0,
    double outputHigh = 13.0,
    double offsetVoltage = 0.0,
  }) {
    final e = LM741(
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
    add(e);
    return e;
  }

  LM358 addLM358(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 100000.0,
    double inputResistance = 2e6,
    double outputResistance = 50.0,
    double outputLow = 0.0,
    double outputHigh = 28.0,
    double offsetVoltage = 0.0,
  }) {
    final e = LM358(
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
    add(e);
    return e;
  }

  TL081 addTL081(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 200000.0,
    double inputResistance = 1e12,
    double outputResistance = 100.0,
    double outputLow = -13.5,
    double outputHigh = 13.5,
    double offsetVoltage = 0.0,
  }) {
    final e = TL081(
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
    add(e);
    return e;
  }

  RailToRailOpAmp addRailToRailOpAmp(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 100000.0,
    double inputResistance = 10e6,
    double outputResistance = 20.0,
    double outputLow = 0.0,
    double outputHigh = 5.0,
    double offsetVoltage = 0.0,
  }) {
    final e = RailToRailOpAmp(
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
    add(e);
    return e;
  }

  GeneralPurposeComparator addComparator(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 1e6,
    double inputResistance = 1e9,
    double outputResistance = 50.0,
    double outputLow = 0.0,
    double outputHigh = 5.0,
    double offsetVoltage = 0.0,
  }) {
    final e = GeneralPurposeComparator(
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
    add(e);
    return e;
  }

  GeneralPurposeComparator addGeneralPurposeComparator(
    int nonInverting,
    int inverting,
    int output, {
    double openLoopGain = 1e6,
    double inputResistance = 1e9,
    double outputResistance = 50.0,
    double outputLow = 0.0,
    double outputHigh = 5.0,
    double offsetVoltage = 0.0,
  }) => addComparator(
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

  SchmittTrigger addSchmittTrigger(
    int nonInverting,
    int inverting,
    int output, {
    double upperThreshold = 0.1,
    double lowerThreshold = -0.1,
    double inputResistance = 1e9,
    double outputResistance = 50.0,
    double outputLow = 0.0,
    double outputHigh = 5.0,
  }) {
    final e = SchmittTrigger(
      nonInverting,
      inverting,
      output,
      upperThreshold: upperThreshold,
      lowerThreshold: lowerThreshold,
      inputResistance: inputResistance,
      outputResistance: outputResistance,
      outputLow: outputLow,
      outputHigh: outputHigh,
    );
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

  SchottkyDiode addSchottkyDiode(
    int a,
    int c, {
    double Is = 2e-8,
    double n = 1.05,
  }) {
    final e = SchottkyDiode(a, c, Is: Is, n: n);
    add(e);
    return e;
  }

  Photodiode addPhotodiode(
    int a,
    int c, {
    double Is = 1e-14,
    double n = 1.0,
    double photocurrent = 1e-6,
  }) {
    final e = Photodiode(a, c, Is: Is, n: n, photocurrent: photocurrent);
    add(e);
    return e;
  }

  TVSDiode addTVSDiode(int a, int c, {required double breakdownVoltage}) {
    final e = TVSDiode(a, c, breakdownVoltage: breakdownVoltage);
    add(e);
    return e;
  }

  TunnelDiode addTunnelDiode(
    int a,
    int c, {
    double peakCurrent = 5e-3,
    double peakVoltage = 0.1,
    double valleyConductance = 1e-3,
  }) {
    final e = TunnelDiode(
      a,
      c,
      peakCurrent: peakCurrent,
      peakVoltage: peakVoltage,
      valleyConductance: valleyConductance,
    );
    add(e);
    return e;
  }

  DIAC addDIAC(int a, int c, {double breakoverVoltage = 30.0}) {
    final e = DIAC(a, c, breakoverVoltage: breakoverVoltage);
    add(e);
    return e;
  }

  TRIAC addTRIAC(
    int mt1,
    int mt2,
    int gate, {
    double onConductance = 10.0,
    double offConductance = 1e-8,
    double gateTriggerVoltage = 0.7,
  }) {
    final e = TRIAC(
      mt1,
      mt2,
      gate,
      onConductance: onConductance,
      offConductance: offConductance,
      gateTriggerVoltage: gateTriggerVoltage,
    );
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
    double vaf = 0,
    double rb = 0,
    double rc = 0,
    double re = 0,
    double cje = 0,
    double cjc = 0,
    double tf = 0,
    double tr = 0,
    double temperature = kNominalTemperature,
  }) {
    final e = BJT(
      collector,
      base,
      emitter,
      Is: Is,
      BF: BF,
      BR: BR,
      isPnp: isPnp,
      vaf: vaf,
      rb: rb,
      rc: rc,
      re: re,
      cje: cje,
      cjc: cjc,
      tf: tf,
      tr: tr,
      temperature: temperature,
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
    double cgs = 0,
    double cgd = 0,
    double cds = 0,
    double bodyIs = 0,
    double subthresholdSlope = 0,
    double temperature = kNominalTemperature,
  }) {
    final e = MOSFET(
      drain,
      gate,
      source,
      k: k,
      vth: vth,
      lambda: lambda,
      isPmos: isPmos,
      cgs: cgs,
      cgd: cgd,
      cds: cds,
      bodyIs: bodyIs,
      subthresholdSlope: subthresholdSlope,
      temperature: temperature,
    );
    add(e);
    return e;
  }

  JFET addJFET(
    int drain,
    int gate,
    int source, {
    required double idss,
    required double pinchOffVoltage,
    bool isPchannel = false,
    double lambda = 0.0,
  }) {
    final e = JFET(
      drain,
      gate,
      source,
      idss: idss,
      pinchOffVoltage: pinchOffVoltage,
      isPchannel: isPchannel,
      lambda: lambda,
    );
    add(e);
    return e;
  }

  IGBT addIGBT(
    int collector,
    int gate,
    int emitter, {
    required double k,
    required double vth,
    double lambda = 0.0,
  }) {
    final e = IGBT(collector, gate, emitter, k: k, vth: vth, lambda: lambda);
    add(e);
    return e;
  }

  Phototransistor addPhototransistor(
    int collector,
    int base,
    int emitter, {
    double Is = 1e-14,
    double BF = 100.0,
    double BR = 4.0,
    bool isPnp = false,
    double photocurrent = 1e-6,
  }) {
    final e = Phototransistor(
      collector,
      base,
      emitter,
      Is: Is,
      BF: BF,
      BR: BR,
      isPnp: isPnp,
      photocurrent: photocurrent,
    );
    add(e);
    return e;
  }

  DepletionModeMOSFET addDepletionModeMOSFET(
    int drain,
    int gate,
    int source, {
    required double k,
    required double thresholdMagnitude,
    double lambda = 0.0,
    bool isPmos = false,
  }) {
    final e = DepletionModeMOSFET(
      drain,
      gate,
      source,
      k: k,
      thresholdMagnitude: thresholdMagnitude,
      lambda: lambda,
      isPmos: isPmos,
    );
    add(e);
    return e;
  }

  EnhancementModeMOSFET addEnhancementModeMOSFET(
    int drain,
    int gate,
    int source, {
    required double k,
    required double thresholdMagnitude,
    double lambda = 0.0,
    bool isPmos = false,
  }) {
    final e = EnhancementModeMOSFET(
      drain,
      gate,
      source,
      k: k,
      thresholdMagnitude: thresholdMagnitude,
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
    final (A, b) = _assemble(dt, guess);
    return _solveAssembled(A, b);
  }

  /// Builds the system A·x = b, linearized around [guess].
  (List<List<double>>, List<double>) _assemble(double dt, Solution? guess, {bool dense = false}) {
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
    final List<List<double>> A = !dense && size >= sparseThreshold
        ? <SparseRow>[for (var i = 0; i < size; i++) SparseRow(size)]
        : List.generate(size, (_) => List.filled(size, 0.0));
    final b = List.filled(size, 0.0);

    for (final e in elements) {
      e.stamp(A, b, dt, guess);
    }

    // Temporary node-to-ground conductance used only by gmin stepping.
    if (_gshunt > 0.0) {
      for (var i = 0; i < nodeCount; i++) {
        A[i][i] += _gshunt;
      }
    }
    return (A, b);
  }

  Solution _solveAssembled(List<List<double>> A, List<double> b) {
    List<double> x;
    try {
      x = _linearSolve(A, b);
    } on _SingularMatrixError {
      // Nodes whose only DC connections are capacitors and inductors (an LC
      // tank, a series-C coupled stage) form a floating island at the DC
      // operating point. SPICE cures this with GMIN, a tiny conductance from
      // every node to ground (.OPTIONS GMIN = 1e-12 S). Do the same, but
      // only when the plain matrix is singular, so every circuit that
      // solves normally is untouched.
      for (var i = 0; i < nodeCount; i++) {
        A[i][i] += kDefaultGmin;
      }
      // After GMIN the matrix is solvable but can be badly scaled (a 1 mOhm
      // switch next to a 1e-12 S GMIN), so judge pivots on an absolute floor
      // instead of relative to the row. Exact singularities (voltage-source
      // loops give an exact 0 pivot) are still rejected.
      x = _linearSolve(A, b, afterGmin: true);
    }
    final nodeVoltages = x.sublist(0, nodeCount);

    final branchCurrents = <Element, double>{};
    final allBranchCurrents = <Element, List<double>>{};

    for (final e in elements) {
      final start = e.branchIndex;

      if (start != null) {
        final currents = List<double>.generate(
          e.extraUnknowns,
          (i) => x[start + i],
        );

        branchCurrents[e] = currents.first;
        allBranchCurrents[e] = currents;
      }
    }

    return Solution(
      nodeVoltages,
      branchCurrents,
      allBranchCurrents: allBranchCurrents,
    );
  }

  /// Small-signal frequency response. The circuit is linearized at its DC
  /// operating point; [input] (a voltage or current source in this circuit)
  /// gets amplitude 1 and every other source is silent.
  AcSweep acAnalysis({required Element input, required List<double> frequencies, Solution? operatingPoint}) {
    if (!elements.contains(input)) {
      throw ArgumentError('The AC input must be a source in this circuit.');
    }
    for (final e in elements) {
      if (e is TransientElement && e is! SmallSignal) {
        throw UnsupportedError(
          'AC analysis does not model ${e.runtimeType} yet, so it would give a wrong curve.',
        );
      }
    }
    final op = operatingPoint ?? solveDC();
    // Stamping at the operating point gives the Jacobian there.
    final (jacobian, _) = _assemble(0, op, dense: true);
    final size = jacobian.length;

    final rhs = List<double>.filled(2 * size, 0.0);
    if (input is CurrentSource) {
      if (input.nodeFrom != 0) rhs[input.nodeFrom - 1] -= 1;
      if (input.nodeTo != 0) rhs[input.nodeTo - 1] += 1;
    } else if (input is VoltageSource || input is WaveformVoltageSource) {
      rhs[input.branchIndex!] = 1;
    } else {
      throw ArgumentError('${input.runtimeType} cannot drive an AC sweep.');
    }

    final results = <List<Phasor>>[];
    for (final f in frequencies) {
      if (!(f > 0) || !f.isFinite) throw ArgumentError.value(f, 'frequency', 'Must be positive.');
      final g = [for (final row in jacobian) List<double>.of(row)];
      final b = List.generate(size, (_) => List<double>.filled(size, 0.0));
      for (final e in elements) {
        if (e is SmallSignal) (e as SmallSignal).stampAC(g, b, 2 * math.pi * f, op);
      }
      // Complex system (G + jB) x = r written as a real one of twice the size.
      final m = List.generate(2 * size, (_) => List<double>.filled(2 * size, 0.0));
      for (var i = 0; i < size; i++) {
        for (var j = 0; j < size; j++) {
          m[i][j] = m[i + size][j + size] = g[i][j];
          m[i][j + size] = -b[i][j];
          m[i + size][j] = b[i][j];
        }
      }
      List<double> x;
      try {
        x = _gaussianSolve(m, rhs);
      } on _SingularMatrixError {
        for (var i = 0; i < nodeCount; i++) {
          m[i][i] += kDefaultGmin;
          m[i + size][i + size] += kDefaultGmin;
        }
        x = _gaussianSolve(m, rhs, afterGmin: true);
      }
      results.add([for (var n = 0; n < nodeCount; n++) Phasor(x[n], x[n + size])]);
    }
    return AcSweep(frequencies, results);
  }

  /// Systems with at least this many unknowns are stored and solved as
  /// sparse; smaller ones are faster dense.
  int sparseThreshold = 40;

  final SparseSolver sparseSolver = SparseSolver();

  /// Solves the sparse path handed to the dense one.
  int denseFallbacks = 0;

  List<double> _linearSolve(List<List<double>> A, List<double> b, {bool afterGmin = false}) {
    if (A is! List<SparseRow>) return _gaussianSolve(A, b, afterGmin: afterGmin);
    final Float64List x;
    try {
      x = sparseSolver.solve(A, b, afterGmin: afterGmin, floor: 1e-3 * kDefaultGmin);
      // Volts or amps this large usually mean a singular system that rounding
      // hid from the pivot tests.
      if (x.any((v) => !(v.abs() < 1e9))) throw SingularSparseMatrix();
    } on SingularSparseMatrix {
      // One place decides what counts as singular: the dense solver.
      denseFallbacks++;
      return _gaussianSolve(A, b, afterGmin: afterGmin);
    }
    if (x.any((value) => !value.isFinite)) {
      throw StateError('Solver produced NaN or infinite results.');
    }
    return x;
  }

  /// Kirchhoff residual allowed at a node (amps), and for a source or
  /// inductor equation (volts).
  static const double _residualAbsTol = 1e-9;

  /// Extra allowance for rounding, as a fraction of the size of the terms
  /// that cancel in that equation.
  static const double _residualRoundoff = 1e-12;

  /// True when [s] satisfies the circuit equations themselves.
  ///
  /// Stamping at [s] with limiting off linearizes every device exactly there,
  /// so A·s − b is the true nonlinear residual. This judges a floating part
  /// of a circuit (the AC side of a bridge rectifier with all diodes off)
  /// correctly: its voltage to ground is set by picoamps, so node voltages
  /// jitter from rounding although every current has settled.
  bool _satisfiesEquations(double dt, Solution s, List<NewtonLimiting> devices) {
    for (final d in devices) {
      d.pauseLimiting(true);
    }
    try {
      final (A, b) = _assemble(dt, s);
      final size = b.length;
      final x = List<double>.filled(size, 0.0);
      x.setRange(0, nodeCount, s.nodeVoltages);
      for (final e in elements) {
        final start = e.branchIndex;
        if (start == null) continue;
        final currents = s.branchCurrentsFor(e);
        x.setRange(start, start + currents.length, currents);
      }
      for (var i = 0; i < size; i++) {
        final row = A[i];
        var residual = -b[i];
        var magnitude = b[i].abs();
        void add(int j, double a) {
          final term = a * x[j];
          residual += term;
          magnitude += term.abs();
        }

        if (row is SparseRow) {
          row.entries.forEach(add);
        } else {
          for (var j = 0; j < size; j++) {
            if (row[j] != 0.0) add(j, row[j]);
          }
        }
        if (!(residual.abs() <= _residualAbsTol + _residualRoundoff * magnitude)) {
          return false;
        }
      }
      return true;
    } finally {
      for (final d in devices) {
        d.pauseLimiting(false);
      }
    }
  }

  List<double> _opAmpGainContinuationScales() {
    final opAmps = elements.whereType<OperationalAmplifier>().toList();
    if (opAmps.isEmpty || opAmps.every((opAmp) => opAmp.hysteretic)) {
      return [1.0];
    }

    // Ramp open-loop gain geometrically. This avoids starting a high-gain
    // feedback amplifier in a saturated Newton region and then bouncing
    // between its positive and negative rails.
    final scales = <double>[];
    var scale = 1e-6;
    while (scale < 1.0) {
      scales.add(scale);
      scale *= 2.0;
    }
    scales.add(1.0);
    return scales;
  }

  void _setOpAmpGainScale(double scale) {
    for (final opAmp in elements.whereType<OperationalAmplifier>()) {
      opAmp.setSolverGainScale(scale);
    }
  }

  /// Newton-Raphson DC solve for circuits containing nonlinear devices
  /// (diodes, LEDs, zeners, BJTs, MOSFETs). Safe to call even with no
  /// nonlinear devices present -- it will just converge on the first
  /// iteration, same as solve(dt: 0).
  ///
  /// Uses SPICE's convergence strategy: junction-limited Newton first, then
  /// gmin stepping, then source stepping, then (last resort) the original
  /// per-node damped Newton. `maxVoltageStep` is the damping cap used by
  /// that last-resort stage. `maxIterations` applies to every stage.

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

    Solution guess = _zeroSolution();

    try {
      for (final gainScale in _opAmpGainContinuationScales()) {
        _setOpAmpGainScale(gainScale);
        guess = _solveDcWithFallbacks(
          guess,
          maxIterations: maxIterations,
          tolerance: tolerance,
          maxVoltageStep: maxVoltageStep,
        );
      }
    } finally {
      _setOpAmpGainScale(1.0);
      _gshunt = 0.0;
      _setSourceScale(1.0);
    }

    for (final opAmp in elements.whereType<OperationalAmplifier>()) {
      opAmp.commitState(guess);
    }
    for (final device in elements.whereType<ChargeStorage>()) {
      device.initializeCharge(guess);
    }
    _lastSolution = guess;
    return guess;
  }

  Solution _zeroSolution() {
    final currents = <Element, double>{};
    final all = <Element, List<double>>{};
    for (final e in elements) {
      if (e.extraUnknowns > 0) {
        currents[e] = 0.0;
        all[e] = List.filled(e.extraUnknowns, 0.0);
      }
    }
    return Solution(
      List<double>.filled(nodeCount, 0.0),
      currents,
      allBranchCurrents: all,
    );
  }

  void _setSourceScale(double scale) {
    for (final source in elements.whereType<ScalableSource>()) {
      source.sourceScale = scale;
    }
  }

  /// The SPICE DC convergence ladder. Returns the first stage's answer that
  /// converges; throws [ConvergenceError] listing every stage that failed.
  Solution _solveDcWithFallbacks(
    Solution start, {
    required int maxIterations,
    required double tolerance,
    required double maxVoltageStep,
  }) {
    final failures = <String>[];

    // Stage 1: junction-limited Newton with gmin.
    try {
      return _newton(
        dt: 0.0,
        start: start,
        maxIterations: maxIterations,
        tolerance: tolerance,
        gmin: kDefaultGmin,
      );
    } on StateError catch (e) {
      failures.add('direct Newton: ${e.message}');
    }

    // Stages 2 and 3 only help when something is nonlinear.
    if (hasNonlinearElements) {
      try {
        return _gminStepping(
          maxIterations: maxIterations,
          tolerance: tolerance,
        );
      } on StateError catch (e) {
        failures.add('gmin stepping: ${e.message}');
      } finally {
        _gshunt = 0.0;
      }

      try {
        return _sourceStepping(
          maxIterations: maxIterations,
          tolerance: tolerance,
        );
      } on StateError catch (e) {
        failures.add('source stepping: ${e.message}');
      } finally {
        _setSourceScale(1.0);
      }
    }

    // Stage 4: the original per-node damped Newton.
    try {
      return _newton(
        dt: 0.0,
        start: _zeroSolution(),
        maxIterations: maxIterations,
        tolerance: tolerance,
        gmin: kDefaultGmin,
        legacyMaxStep: maxVoltageStep,
      );
    } on StateError catch (e) {
      failures.add('damped Newton: ${e.message}');
    }

    throw ConvergenceError(
      'DC Newton-Raphson solver failed to converge within '
      '$maxIterations iterations per stage. '
      'Check circuit connectivity and nonlinear device models. '
      'Tried: ${failures.join('; ')}',
    );
  }

  /// gmin stepping: start with a heavy shunt from every node to ground
  /// (which makes the circuit nearly linear and trivially solvable), then
  /// relax it by decades, each converged solution seeding the next.
  Solution _gminStepping({
    required int maxIterations,
    required double tolerance,
    double dt = 0.0,
    Solution? start,
  }) {
    var guess = start ?? _zeroSolution();
    var g = 1e-2;
    _gshunt = g;
    guess = _newton(
      dt: dt,
      start: guess,
      maxIterations: maxIterations,
      tolerance: tolerance,
      gmin: math.max(g, kDefaultGmin),
    );

    var factor = 10.0;
    while (g > kDefaultGmin) {
      final next = math.max(g / factor, kDefaultGmin);
      _gshunt = next;
      try {
        guess = _newton(
          dt: dt,
          start: guess,
          maxIterations: maxIterations,
          tolerance: tolerance,
          gmin: math.max(next, kDefaultGmin),
        );
        g = next;
        factor = 10.0;
      } on StateError {
        // Back off to a gentler reduction, as SPICE does.
        if (factor <= 1.5) rethrow;
        factor = math.sqrt(factor);
      }
    }

    _gshunt = 0.0;
    return _newton(
      dt: dt,
      start: guess,
      maxIterations: maxIterations,
      tolerance: tolerance,
      gmin: kDefaultGmin,
    );
  }

  /// Source stepping: ramp every independent source from 0 to 100%,
  /// each converged solution seeding the next. The step size adapts.
  Solution _sourceStepping({
    required int maxIterations,
    required double tolerance,
  }) {
    var scale = 0.0;
    _setSourceScale(scale);
    var guess = _newton(
      dt: 0.0,
      start: _zeroSolution(),
      maxIterations: maxIterations,
      tolerance: tolerance,
      gmin: kDefaultGmin,
    );

    var increment = 0.1;
    while (scale < 1.0) {
      final next = math.min(1.0, scale + increment);
      _setSourceScale(next);
      try {
        guess = _newton(
          dt: 0.0,
          start: guess,
          maxIterations: maxIterations,
          tolerance: tolerance,
          gmin: kDefaultGmin,
        );
        scale = next;
        increment = math.min(0.25, increment * 1.5);
      } on StateError {
        increment /= 2.0;
        if (increment < 1e-4) rethrow;
      }
    }

    _setSourceScale(1.0);
    return guess;
  }

  /// One complete Newton-Raphson run (the inner loop of every stage).
  ///
  /// Limited mode (default): devices limit their own junction voltages and
  /// the raw solution is fed back as the next guess. Converged when node
  /// voltages and branch currents stop moving AND no device had to limit.
  ///
  /// Legacy mode ([legacyMaxStep] != null): the original behaviour, with
  /// every node's per-iteration swing clamped to that many volts.
  ///
  /// Throws [ConvergenceError] on failure, including singular or
  /// non-finite matrices hit mid-iteration (a later stage can often cure
  /// those, e.g. gmin stepping).
  Solution _newton({
    required double dt,
    required Solution start,
    required int maxIterations,
    required double tolerance,
    required double gmin,
    double? legacyMaxStep,
  }) {
    final devices = elements.whereType<NewtonLimiting>().toList();
    final limitedMode = legacyMaxStep == null;
    for (final d in devices) {
      d.beginNewton(limiting: limitedMode, gminValue: gmin);
    }

    try {
      var guess = start;
      var worstNode = -1;
      var worstDelta = 0.0;

      for (int iter = 0; iter < maxIterations; iter++) {
        for (final d in devices) {
          d.clearLimitFlag();
        }

        final Solution proposed;
        try {
          proposed = solve(dt: dt, guess: guess);
        } on StateError catch (e) {
          throw ConvergenceError(
            'matrix failure at iteration ${iter + 1}: ${e.message}',
          );
        }

        var maxDelta = 0.0;
        var nodesConverged = true;
        worstNode = -1;
        worstDelta = 0.0;
        final nextVoltages = List<double>.filled(nodeCount, 0.0);

        // Roundoff floor: nearly-floating nodes jitter by ~1e-9 of the
        // largest voltage in the circuit, so never ask for less than that.
        var vScale = 0.0;
        for (final v in proposed.nodeVoltages) {
          if (v.isFinite && v.abs() > vScale) vScale = v.abs();
        }
        final noiseFloor = 1e-8 * vScale;
        for (var i = 0; i < nodeCount; i++) {
          final p = proposed.nodeVoltages[i];
          final g = guess.nodeVoltages[i];
          final delta = p - g;

          if (limitedMode) {
            nextVoltages[i] = p;
            final tol = tolerance +
                noiseFloor +
                relativeTolerance * math.max(p.abs(), g.abs());
            if (!delta.isFinite || delta.abs() > tol) nodesConverged = false;
            if (!delta.isFinite || delta.abs() > worstDelta) {
              worstDelta = delta.isFinite ? delta.abs() : double.infinity;
              worstNode = i + 1;
            }
          } else {
            final clamped = delta.abs() > legacyMaxStep
                ? legacyMaxStep * (delta.isNegative ? -1.0 : 1.0)
                : delta;
            nextVoltages[i] = g + clamped;
            if (clamped.abs() > maxDelta) maxDelta = clamped.abs();
            if (clamped.abs() > worstDelta) {
              worstDelta = clamped.abs();
              worstNode = i + 1;
            }
          }
        }

        bool currentsConverged = true;
        for (final e in elements) {
          if (e.extraUnknowns <= 0) continue;
          final proposedCurrents = proposed.branchCurrentsFor(e);
          final previousCurrents = guess.branchCurrentsFor(e);
          if (proposedCurrents.length != previousCurrents.length) {
            currentsConverged = false;
            break;
          }
          for (var i = 0; i < proposedCurrents.length; i++) {
            final current = proposedCurrents[i];
            final previousCurrent = previousCurrents[i];
            final currentDelta = (current - previousCurrent).abs();
            final currentScale = current.abs() > previousCurrent.abs()
                ? current.abs()
                : previousCurrent.abs();
            final currentTolerance = 1e-9 + 1e-6 * currentScale;
            if (!currentDelta.isFinite || currentDelta > currentTolerance) {
              currentsConverged = false;
              break;
            }
          }
          if (!currentsConverged) break;
        }

        if (limitedMode) {
          final anyLimited = devices.any((d) => d.limitedThisIteration);
          if (nodesConverged && currentsConverged && !anyLimited) {
            return proposed;
          }
          // Node voltages still moving a little, yet the circuit equations
          // may already hold. See [_satisfiesEquations].
          if (iter >= 4 &&
              !anyLimited &&
              worstDelta < 0.1 &&
              _satisfiesEquations(dt, proposed, devices)) {
            return proposed;
          }
          // Iterations that haven't settled by now are usually bouncing
          // between two points (typical of regenerative feedback pairs).
          // Under-relax the voltage update to break the cycle. Healthy
          // circuits converge long before this kicks in.
          final relax = iter < 25 ? 1.0 : (iter < 80 ? 0.5 : 0.2);
          if (relax < 1.0) {
            for (var i = 0; i < nodeCount; i++) {
              final g = guess.nodeVoltages[i];
              nextVoltages[i] = g + relax * (proposed.nodeVoltages[i] - g);
            }
            guess = Solution(
              nextVoltages,
              proposed.branchCurrents,
              allBranchCurrents: {
                for (final e in elements)
                  if (e.extraUnknowns > 0) e: proposed.branchCurrentsFor(e),
              },
            );
          } else {
            guess = proposed;
          }
        } else {
          final damped = Solution(
            nextVoltages,
            proposed.branchCurrents,
            allBranchCurrents: {
              for (final e in elements)
                if (e.extraUnknowns > 0) e: proposed.branchCurrentsFor(e),
            },
          );
          guess = damped;
          if (maxDelta < tolerance && currentsConverged) return damped;
        }
      }

      throw ConvergenceError(
        'no convergence in $maxIterations iterations'
        '${worstNode > 0 ? ' (node $worstNode still moving by '
                  '${worstDelta.toStringAsExponential(2)} V)' : ''}',
      );
    } finally {
      for (final d in devices) {
        d.endNewton();
      }
    }
  }

  /// Solve one transient step of size `dt`, committing new state into
  /// every Capacitor/Inductor. Uses Newton-Raphson at the new timepoint so
  /// nonlinear devices are handled correctly at each timestep too.
  ///
  /// Like SPICE, if the step cannot converge the timestep is cut in half
  /// (recursively, up to dt / 2^10) and the interval is covered with two
  /// shorter steps, rather than aborting the whole simulation. The
  /// returned solution is the state at the end of the full `dt`.

  Solution step(double dt) {
    if (dt <= 0 || !dt.isFinite) {
      throw ArgumentError.value(
        dt,
        'dt',
        'Transient time step must be finite and greater than zero.',
      );
    }

    return adaptiveTimestep ? _advanceControlled(dt) : _advance(dt, 0);
  }

  /// When true, [step] splits its interval wherever the estimated integration
  /// error of a capacitor or inductor is too large. The result is still the
  /// state exactly [dt] later.
  bool adaptiveTimestep = false;

  /// Allowed error per step, relative to each state's peak (SPICE RELTOL).
  double truncationTolerance = 1e-3;

  /// The smallest piece [step] will cut an interval into is dt / this.
  static const int maxSubsteps = 64;

  double? _nextH;

  /// Threshold crossings located so far.
  int eventCount = 0;
  static const int maxEventsPerStep = 64;

  /// Called with every accepted point, including those inside a [step].
  void Function(double time, Solution s)? onSubstep;

  /// Substeps taken and thrown away since the circuit was made.
  int acceptedSteps = 0, rejectedSteps = 0;

  Solution _advanceControlled(double dt) {
    final end = _simulationTime + dt;
    final smallest = dt / maxSubsteps;
    // How closely a source edge is straddled, and an event pinned down.
    final margin = dt * 1e-7;
    final states = elements.whereType<TruncationError>().toList();
    final watched = elements.whereType<EventSource>().toList();
    final sources = elements.whereType<Breakpoints>().toList();
    var longest = dt;
    for (final s in sources) {
      longest = math.min(longest, math.max(s.maxStep, smallest));
    }
    // Without history the error cannot be estimated, so start small.
    var h = math.min(_nextH ?? (states.isEmpty ? dt : smallest), longest);
    var events = 0;
    // Set after a switch or a source edge: take a near-zero step so that the
    // new state shows at once.
    var settle = false;
    Solution? result;

    void restart() {
      for (final e in states) {
        e.restartIntegration();
      }
    }

    while (end - _simulationTime > 3 * margin) {
      var edge = double.infinity;
      for (final s in sources) {
        edge = math.min(edge, s.nextBreakpoint(_simulationTime, margin / 2));
      }
      final toEdge = edge - _simulationTime;
      // Right before an edge: jump across it in one very short step.
      final jump = !settle && toEdge <= 1.5 * margin;
      final double piece;
      if (settle) {
        piece = math.min(2 * margin, end - _simulationTime);
      } else if (jump) {
        piece = toEdge + margin;
      } else {
        final left = math.min(end - _simulationTime, toEdge - margin);
        piece = left / math.max(1, (left / h - 1e-9).ceil());
      }
      final Solution s;
      try {
        s = _trial(piece);
      } on ConvergenceError {
        // Leave hard points to the halving ladder.
        result = _advance(piece, 0);
        restart();
        h = smallest;
        continue;
      }
      if (jump || settle) {
        _commit(s, piece);
        result = s;
        restart();
        h = smallest;
        settle = jump;
        continue;
      }
      var ratio = 0.0;
      for (final e in states) {
        ratio = math.max(ratio, e.truncationRatio(s, piece, truncationTolerance));
      }
      final scale = ratio <= 0 ? 2.0 : (0.9 * math.pow(ratio, -1 / 3)).clamp(0.25, 2.0);
      if (ratio > 1 && piece > smallest * 1.001) {
        rejectedSteps++;
        h = math.max(piece * scale, smallest);
        continue;
      }
      final found = events < maxEventsPerStep
          ? _locateEvent(watched, s, piece, margin)
          : null;
      if (found != null) {
        events++;
        eventCount++;
        _commit(found.$1, found.$2);
        result = found.$1;
        restart();
        h = smallest;
        settle = true;
        continue;
      }
      _commit(s, piece);
      result = s;
      // Too large even at the smallest piece: this is a jump, not a curve.
      if (ratio > 1) restart();
      h = math.min(piece * scale, longest);
    }
    _simulationTime = end;
    _nextH = h;
    return result ?? _lastSolution!;
  }

  /// If a watched level is crossed between now and [s] ([h] ahead), returns
  /// the solution just past the first crossing and its distance from now.
  (Solution, double)? _locateEvent(List<EventSource> watched, Solution s, double h, double margin) {
    final from = _lastSolution;
    if (watched.isEmpty || from == null) return null;
    List<double> values(Solution x) {
      final out = <double>[];
      for (final w in watched) {
        w.eventValues(x, out);
      }
      return out;
    }

    final before = values(from), after = values(s);
    final crossed = [
      for (var i = 0; i < before.length; i++)
        if (before[i] > 0 && after[i] < 0) i,
    ];
    if (crossed.isEmpty) return null;
    // The earliest of the crossings, each scaled by its distance at the start.
    double worst(List<double> v) =>
        crossed.map((i) => v[i] / before[i]).reduce(math.min);

    // Regula falsi on the step length (Illinois variant).
    var lo = 0.0, fLo = 1.0, hi = h, fHi = worst(after), side = 0;
    var best = s;
    for (var i = 0; i < 50 && hi - lo > margin && fHi < -1e-9; i++) {
      final width = hi - lo;
      final m = (hi - fHi * width / (fHi - fLo)).clamp(lo + 0.001 * width, hi - 0.001 * width);
      final Solution x;
      try {
        x = _trial(m);
      } on ConvergenceError {
        break;
      }
      final f = worst(values(x));
      if (f < 0) {
        hi = m;
        fHi = f;
        best = x;
        if (side < 0) fLo /= 2;
        side = -1;
      } else {
        lo = m;
        fLo = f;
        if (side > 0) fHi /= 2;
        side = 1;
      }
    }
    // Leave the elements' clocks at the time actually accepted.
    _setTime(_simulationTime + hi);
    return (best, hi);
  }

  void _setTime(double t) {
    for (final element in elements) {
      if (element is TimeDependentElement) {
        (element as TimeDependentElement).setTime(t);
      }
    }
  }

  Solution _advance(double dt, int depth) {
    try {
      return _stepOnce(dt);
    } on ConvergenceError catch (e) {
      if (depth >= _maxStepCuts) {
        throw ConvergenceError(
          'Transient Newton-Raphson solver failed to converge at '
          't=${_simulationTime.toStringAsExponential(4)} s even after '
          'cutting the timestep $depth times '
          '(dt=${dt.toStringAsExponential(2)} s): ${e.message}',
        );
      }
      final half = dt / 2.0;
      _advance(half, depth + 1);
      return _advance(half, depth + 1);
    }
  }

  Solution _stepOnce(double dt) {
    final s = _trial(dt);
    _commit(s, dt);
    return s;
  }

  /// Solves the point [dt] ahead without changing any stored state.
  Solution _trial(double dt) {
    final nextTime = _simulationTime + dt;
    for (final element in elements) {
      if (element is TimeDependentElement) {
        (element as TimeDependentElement).setTime(nextTime);
      }
    }

    Solution? guess = _lastSolution;
    Solution? nonlinearResult;

    if (hasNonlinearElements) {
      final freshStart = guess == null;
      final gainScales = freshStart ? _opAmpGainContinuationScales() : [1.0];
      var current = guess ?? _zeroSolution();

      try {
        for (final gainScale in gainScales) {
          _setOpAmpGainScale(gainScale);
          try {
            current = _newton(
              dt: dt,
              start: current,
              maxIterations: 200,
              tolerance: 1e-9,
              gmin: kDefaultGmin,
            );
          } on ConvergenceError {
            // Fall back to the original damped Newton, then to gmin
            // stepping at this timepoint (which can reach a distant stable
            // state when a regenerative circuit flips), before giving up
            // on this timestep (the caller will then try a shorter one).
            try {
              current = _newton(
                dt: dt,
                start: current,
                maxIterations: 200,
                tolerance: 1e-9,
                gmin: kDefaultGmin,
                legacyMaxStep: 0.3,
              );
            } on ConvergenceError {
              try {
                current = _gminStepping(
                  maxIterations: 200,
                  tolerance: 1e-9,
                  dt: dt,
                  start: current,
                );
              } finally {
                _gshunt = 0.0;
              }
            }
          }
        }
      } finally {
        _setOpAmpGainScale(1.0);
      }
      nonlinearResult = current;
    }

    return nonlinearResult ?? solve(dt: dt);
  }

  /// Accepts [s] as the state [dt] later.
  void _commit(Solution s, double dt) {
    acceptedSteps++;
    for (final element in elements) {
      if (element is TruncationError) {
        (element as TruncationError).rememberState(dt);
      }
      if (element is TransientElement) {
        (element as TransientElement).updateState(s);
      }
    }

    for (final opAmp in elements.whereType<OperationalAmplifier>()) {
      opAmp.commitState(s);
    }
    _simulationTime += dt;
    _lastSolution = s;
    onSubstep?.call(_simulationTime, s);
  }

  List<double> _gaussianSolve(
    List<List<double>> A,
    List<double> b, {
    bool afterGmin = false,
  }) {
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

    final M = List.generate(
      n,
      (i) => Float64List(n + 1)
        ..setRange(0, n, A[i])
        ..[n] = b[i],
    );
    // Original magnitude of each row, so a pivot is judged against its own
    // row (a legitimate 1e-15 S conductance is fine; rounding noise left
    // over from a cancelled floating island is not).
    final rowScale = List<double>.generate(n, (i) {
      var m = 0.0;
      for (var j = 0; j < n; j++) {
        final v = A[i][j].abs();
        if (v > m) m = v;
      }
      return m;
    });

    // Circuit matrices are almost all zeros, so eliminate only below the
    // pivot and only in the columns the pivot row actually uses.
    final used = Int32List(n + 1);
    for (int col = 0; col < n; col++) {
      int pivot = col;

      for (int row = col + 1; row < n; row++) {
        if (M[row][col].abs() > M[pivot][col].abs()) {
          pivot = row;
        }
      }

      final pivotMagnitude = M[pivot][col].abs();
      final singular = afterGmin
          ? pivotMagnitude <= 1e-3 * kDefaultGmin
          : pivotMagnitude == 0.0 || pivotMagnitude <= 1e-14 * rowScale[pivot];
      if (singular) {
        throw _SingularMatrixError(
          'Singular matrix. '
          'Check for floating nodes, missing ground references, '
          'or voltage-source loops.',
        );
      }

      final tmpScale = rowScale[col];
      rowScale[col] = rowScale[pivot];
      rowScale[pivot] = tmpScale;

      final tmp = M[col];
      M[col] = M[pivot];
      M[pivot] = tmp;

      final pivotRow = M[col];
      final pivotValue = pivotRow[col];
      var count = 0;
      for (var k = col + 1; k <= n; k++) {
        if (pivotRow[k] != 0.0) used[count++] = k;
      }

      for (int row = col + 1; row < n; row++) {
        final target = M[row];
        if (target[col] == 0.0) continue;
        final factor = target[col] / pivotValue;
        target[col] = 0.0;
        for (var j = 0; j < count; j++) {
          final k = used[j];
          target[k] -= factor * pivotRow[k];
        }
      }
    }

    // Back substitution.
    final result = List<double>.filled(n, 0.0);
    for (var i = n - 1; i >= 0; i--) {
      final row = M[i];
      var sum = row[n];
      for (var j = i + 1; j < n; j++) {
        if (row[j] != 0.0) sum -= row[j] * result[j];
      }
      result[i] = sum / row[i];
    }

    if (result.any((value) => !value.isFinite)) {
      throw StateError('Solver produced NaN or infinite results.');
    }

    return result;
  }
}
