import 'mna_solver.dart';
import 'dart:math' as math;

const double _defaultVt = 0.025852; // kT/q at ~300K

double _safeExp(double x, {double maxArg = 80.0}) {
  final clamped = x.clamp(-maxArg, maxArg);
  return math.exp(clamped);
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

/// Marker for elements that need Newton-Raphson iteration to solve
/// (anything with an exponential or piecewise current-voltage law).
/// Circuit uses this only to give a clearer error if solve() (the plain
/// linear path) is called on a circuit that actually needs solveDC().
abstract class NonlinearElement {}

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

class CurrentSource implements Element {
  final int nodeFrom, nodeTo;
  double current; // amps
  CurrentSource(this.nodeFrom, this.nodeTo, this.current);

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    if (nodeFrom != 0) b[nodeFrom - 1] -= current;
    if (nodeTo != 0) b[nodeTo - 1] += current;
  }
}

class VoltageSource implements Element {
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
    b[k] = voltage;
    if (nodePlus != 0) A[nodePlus - 1][k] += 1;
    if (nodeMinus != 0) A[nodeMinus - 1][k] -= 1;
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

/// Backward-Euler companion model: conductance C/dt in parallel with a
/// current source depending on last step's voltage. At dt==0, open
/// circuit (correct DC steady-state for a fully-charged capacitor).
class Capacitor implements Element, TransientElement {
  double _current = 0.0;
  double _lastDt = 0.0;

  double get current => _current;
  double get initialVoltage => _prevVoltage;
  final int nodeA, nodeB;
  final double capacitance; // farads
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
    final g = capacitance / dt;
    if (nodeA != 0) A[nodeA - 1][nodeA - 1] += g;
    if (nodeB != 0) A[nodeB - 1][nodeB - 1] += g;
    if (nodeA != 0 && nodeB != 0) {
      A[nodeA - 1][nodeB - 1] -= g;
      A[nodeB - 1][nodeA - 1] -= g;
    }
    final ieq = g * _prevVoltage;
    if (nodeA != 0) b[nodeA - 1] += ieq;
    if (nodeB != 0) b[nodeB - 1] -= ieq;
  }

  @override
void updateState(Solution s) {
  final voltage =
      s.voltage(nodeA) - s.voltage(nodeB);

  _current = _lastDt > 0
      ? capacitance / _lastDt * (voltage - _prevVoltage)
      : 0.0;

  _prevVoltage = voltage;
}
}

/// Backward-Euler companion model: resistance L/dt in series with a
/// voltage source depending on last step's current. At dt==0, short
/// circuit (correct DC steady-state for an inductor).
class Inductor implements Element, TransientElement {
  final int nodeA, nodeB;
  final double inductance; // henries
  double _prevCurrent;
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
    if (nodeA != 0) A[k][nodeA - 1] += 1;
    if (nodeB != 0) A[k][nodeB - 1] -= 1;
    if (dt <= 0) {
      b[k] = 0;
    } else {
      final req = inductance / dt;
      A[k][k] = -req;
      b[k] = -req * _prevCurrent;
    }
    if (nodeA != 0) A[nodeA - 1][k] += 1;
    if (nodeB != 0) A[nodeB - 1][k] -= 1;
  }

  @override
  void updateState(Solution s) {
    _prevCurrent = s.branchCurrents[this]!;
  }
}

// ---------------------------------------------------------------------
// NONLINEAR DEVICES
// ---------------------------------------------------------------------

/// Ideal-diode (Shockley) equation: Id = Is*(exp(Vd/(n*Vt)) - 1).
/// Stamped as a Norton equivalent: conductance gd = dId/dVd in parallel
/// with a current source Ieq = Id0 - gd*Vd0, linearized around the
/// current Newton guess Vd0 = V(anode)-V(cathode).
class Diode implements Element, NonlinearElement {
  final int anode, cathode;
  final double Is; // saturation current, amps
  final double n; // ideality factor
  final double Vt;
  Diode(
    this.anode,
    this.cathode, {
    this.Is = 1e-14,
    this.n = 1.0,
    this.Vt = _defaultVt,
  });

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final vd0 = guess == null
        ? 0.0
        : (guess.voltage(anode) - guess.voltage(cathode));
    final expTerm = _safeExp(vd0 / (n * Vt));
    final id0 = Is * (expTerm - 1);
    final gd = Is / (n * Vt) * expTerm;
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
class ZenerDiode implements Element, NonlinearElement {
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
    this.breakdownIs = 1e-10,
    this.breakdownN = 1.0,
  });

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final vd0 = guess == null
        ? 0.0
        : (guess.voltage(anode) - guess.voltage(cathode));

    // Forward branch (ordinary diode law).
    final expF = _safeExp(vd0 / (n * Vt));
    final idF = Is * (expF - 1);
    final gF = Is / (n * Vt) * expF;

    // Breakdown branch: mirrored exponential centered at -breakdownVoltage,
    // contributes negligibly for V > -breakdownVoltage, grows steeply below.
    final breakdownArg = -(vd0 + breakdownVoltage) / (breakdownN * Vt);
    final expB = _safeExp(breakdownArg);
    final idB = -breakdownIs * (expB - 1);
    final gB = breakdownIs / (breakdownN * Vt) * expB;

    final id0 = idF + idB;
    final gd = gF + gB;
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

/// Bipolar junction transistor, simplified Ebers-Moll DC model (ignores
/// early effect, high-injection, parasitic resistances -- the same level
/// of detail as a first SPICE .MODEL with just IS/BF/BR).
/// Terminal currents (INTO the device, from the external circuit):
///   IC = Is*(exp(Vbe/Vt) - exp(Vbc/Vt)) - Is/BR*(exp(Vbc/Vt)-1)
///   IB = Is/BF*(exp(Vbe/Vt)-1) + Is/BR*(exp(Vbc/Vt)-1)
///   IE = -(IC + IB)
/// For PNP, Vbe/Vbc are replaced by Veb/Vcb (sign-flipped) and the
/// resulting currents flip sign to match -- same pattern as MOSFET below.
class BJT implements Element, NonlinearElement {
  final int nodeC, nodeB, nodeE;
  final double Is, BF, BR, Vt;
  final bool isPnp;
  BJT(
    this.nodeC,
    this.nodeB,
    this.nodeE, {
    this.Is = 1e-14,
    this.BF = 100.0,
    this.BR = 4.0,
    this.Vt = _defaultVt,
    this.isPnp = false,
  });

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final vb0 = guess == null ? 0.0 : guess.voltage(nodeB);
    final vc0 = guess == null ? 0.0 : guess.voltage(nodeC);
    final ve0 = guess == null ? 0.0 : guess.voltage(nodeE);

    final s = isPnp ? -1.0 : 1.0;
    final vbe = s * (vb0 - ve0);
    final vbc = s * (vb0 - vc0);

    final ebe = _safeExp(vbe / Vt);
    final ebc = _safeExp(vbc / Vt);
    final gee = Is / Vt * ebe; // d(IC_mag)/d(vbe) and BF-scaled for IB_mag
    final gec =
        Is / Vt * ebc; // d(IC_mag)/d(vbc) (unscaled) and BR-scaled for IB_mag

    final icMag = Is * (ebe - ebc) - Is / BR * (ebc - 1);
    final ibMag = Is / BF * (ebe - 1) + Is / BR * (ebc - 1);

    final dICmagDvbe = gee;
    final dICmagDvbc = -gec * (1 + 1 / BR);
    final dIBmagDvbe = gee / BF;
    final dIBmagDvbc = gec / BR;

    // Chain rule back to actual node voltages (see derivation notes):
    // for both NPN (s=1) and PNP (s=-1) these come out identical because
    // the sign flips introduced by s cancel in pairs.
    final dICdVb = dICmagDvbe + dICmagDvbc;
    final dICdVc = -dICmagDvbc;
    final dICdVe = -dICmagDvbe;

    final dIBdVb = dIBmagDvbe + dIBmagDvbc;
    final dIBdVc = -dIBmagDvbc;
    final dIBdVe = -dIBmagDvbe;

    final ic0 = s * icMag;
    final ib0 = s * ibMag;

    final ICeq = ic0 - dICdVb * vb0 - dICdVc * vc0 - dICdVe * ve0;
    final IBeq = ib0 - dIBdVb * vb0 - dIBdVc * vc0 - dIBdVe * ve0;

    // IE = -(IC+IB) identically, so its partials/eq are just the negated sums.
    final dIEdVb = -(dICdVb + dIBdVb);
    final dIEdVc = -(dICdVc + dIBdVc);
    final dIEdVe = -(dICdVe + dIBdVe);
    final IEeq = -(ICeq + IBeq);

    // Collector row.
    if (nodeC != 0) {
      if (nodeB != 0) A[nodeC - 1][nodeB - 1] += dICdVb;
      if (nodeC != 0) A[nodeC - 1][nodeC - 1] += dICdVc;
      if (nodeE != 0) A[nodeC - 1][nodeE - 1] += dICdVe;
      b[nodeC - 1] -= ICeq;
    }
    // Base row.
    if (nodeB != 0) {
      if (nodeB != 0) A[nodeB - 1][nodeB - 1] += dIBdVb;
      if (nodeC != 0) A[nodeB - 1][nodeC - 1] += dIBdVc;
      if (nodeE != 0) A[nodeB - 1][nodeE - 1] += dIBdVe;
      b[nodeB - 1] -= IBeq;
    }
    // Emitter row.
    if (nodeE != 0) {
      if (nodeB != 0) A[nodeE - 1][nodeB - 1] += dIEdVb;
      if (nodeC != 0) A[nodeE - 1][nodeC - 1] += dIEdVc;
      if (nodeE != 0) A[nodeE - 1][nodeE - 1] += dIEdVe;
      b[nodeE - 1] -= IEeq;
    }
  }
}

/// MOSFET, level-1 Shichman-Hodges model (cutoff/triode/saturation,
/// optional channel-length modulation via lambda). No gate current in
/// this ideal model, so only drain and source carry the nonlinear
/// current -- stamped as mirror images of each other, gate untouched.
class MOSFET implements Element, NonlinearElement {
  final int nodeD, nodeG, nodeS;
  final double k; // process transconductance, A/V^2 (k = kp * W/L)
  final double vth; // threshold voltage magnitude
  final double lambda; // channel-length modulation
  final bool isPmos;
  MOSFET(
    this.nodeD,
    this.nodeG,
    this.nodeS, {
    required this.k,
    required this.vth,
    this.lambda = 0.0,
    this.isPmos = false,
  });

  @override
  int get extraUnknowns => 0;
  @override
  int? branchIndex;

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    final vg0 = guess == null ? 0.0 : guess.voltage(nodeG);
    final vd0 = guess == null ? 0.0 : guess.voltage(nodeD);
    final vs0 = guess == null ? 0.0 : guess.voltage(nodeS);

    final s = isPmos ? -1.0 : 1.0;
    final vgs = s * (vg0 - vs0);
    final vds = s * (vd0 - vs0);
    final vov = vgs - vth;

    double idMag, dMagDvgs, dMagDvds;
    if (vov <= 0) {
      idMag = 0.0;
      dMagDvgs = 0.0;
      dMagDvds = 0.0;
    } else if (vds < vov) {
      // triode
      idMag = k * (vov * vds - 0.5 * vds * vds);
      dMagDvgs = k * vds;
      dMagDvds = k * (vov - vds);
    } else {
      // saturation
      idMag = 0.5 * k * vov * vov * (1 + lambda * vds);
      dMagDvgs = k * vov * (1 + lambda * vds);
      dMagDvds = 0.5 * k * vov * vov * lambda;
    }

    final id0 = s * idMag;
    // dId/dVg and dId/dVd are sign-independent (the s's cancel); dId/dVs
    // picks up the combined negative sum. See derivation notes.
    final dIdVg = dMagDvgs;
    final dIdVd = dMagDvds;
    final dIdVs = -(dMagDvgs + dMagDvds);

    final ieq = id0 - dIdVg * vg0 - dIdVd * vd0 - dIdVs * vs0;

    // Drain row: current leaving drain into the device = Id.
    if (nodeD != 0) {
      if (nodeG != 0) A[nodeD - 1][nodeG - 1] += dIdVg;
      A[nodeD - 1][nodeD - 1] += dIdVd;
      if (nodeS != 0) A[nodeD - 1][nodeS - 1] += dIdVs;
      b[nodeD - 1] -= ieq;
    }
    // Source row: mirror image (current entering source from the device).
    if (nodeS != 0) {
      if (nodeG != 0) A[nodeS - 1][nodeG - 1] -= dIdVg;
      if (nodeD != 0) A[nodeS - 1][nodeD - 1] -= dIdVd;
      A[nodeS - 1][nodeS - 1] -= dIdVs;
      b[nodeS - 1] += ieq;
    }
    // Gate: no current in this ideal model, no stamp needed.
  }
}
