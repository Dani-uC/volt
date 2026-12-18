import '../../digitalSim/engine/digital_build.dart';
import '../../digitalSim/engine/digital_circuit.dart';
import '../../digitalSim/engine/logic.dart';
import 'component.dart';
import 'mna_solver.dart' show Solution;

/// One electrical net that carries both analog and digital pins.
class BridgeSpec {
  const BridgeSpec({
    required this.node,
    required this.digitalNet,
    required this.drives,
  });

  /// Analog solver node (0 = ground).
  final int node;

  /// Digital net id of the same electrical net.
  final int digitalNet;

  /// True when a digital output sits on the net, so the net needs a
  /// logic-driven voltage source on the analog side.
  final bool drives;
}

/// The digital half of a mixed circuit, sent to the engine with the analog
/// netlist.
class MixedSetup {
  const MixedSetup({
    required this.digitalNetCount,
    required this.digital,
    required this.bridges,
    this.vHigh = 5.0,
  });

  final int digitalNetCount;
  final List<DigitalSpec> digital;
  final List<BridgeSpec> bridges;

  /// Logic supply: a logic 1 is this voltage (5 V or 3.3 V).
  final double vHigh;
}

/// One logic-analyzer event produced while running.
class DigitalEvent {
  const DigitalEvent(this.net, this.value, this.timeNs);
  final int net;
  final Logic value;
  final int timeNs;
}

/// Owns the digital circuit that runs next to the analog solver and keeps
/// the two in step. The analog step is the clock: before each analog step
/// the digital side is advanced to that time; after it, analog voltages are
/// fed back as logic levels.
class MixedSignalHost {
  MixedSignalHost(this.setup, {int maxEventsKept = 20000})
    : digital = buildDigitalCircuit(setup.digitalNetCount, setup.digital),
      _maxEventsKept = maxEventsKept {
    digital.onNetChange = _record;
  }

  final MixedSetup setup;
  final DigitalCircuit digital;
  final int _maxEventsKept;
  final List<DigitalEvent> _events = [];

  /// Work cap per analog step so a very fast clock cannot freeze the loop.
  int maxInstantsPerStep = 100000;

  void _record(int net, Logic value, int timeNs) {
    if (_events.length >= _maxEventsKept) _events.removeAt(0);
    _events.add(DigitalEvent(net, value, timeNs));
  }

  /// Events since the last call (oldest first).
  List<DigitalEvent> drainEvents() {
    final out = List<DigitalEvent>.of(_events);
    _events.clear();
    return out;
  }

  /// Move the digital side up to [seconds] of simulated time. Idempotent:
  /// asking for a time the digital side already reached does nothing.
  void advanceTo(double seconds) {
    final ns = (seconds * 1e9).round();
    if (ns <= digital.timeNs) return;
    digital.advanceTo(ns, maxInstants: maxInstantsPerStep);
  }

  /// Builds one bridge element per mixed net.
  List<MixedNetBridge> buildBridges() => [
    for (final b in setup.bridges)
      MixedNetBridge(host: this, node: b.node, digitalNet: b.digitalNet, drives: b.drives),
  ];
}

/// Connects one analog node to one digital net.
///
///  * digital -> analog: a Norton source (strong 50 ohm, weak pull 10 kohm,
///    nothing for high impedance). Updated in [setTime], so the new level is
///    in place for the whole analog step.
///  * analog -> digital: the node voltage, with hysteresis (30% / 70% of the
///    logic supply), drives a weak "analog sense" driver on the digital net.
///    Updated in [updateState], after each accepted step.
class MixedNetBridge implements Element, TimeDependentElement, TransientElement {
  MixedNetBridge({
    required this.host,
    required this.node,
    required this.digitalNet,
    required this.drives,
  }) {
    _sense = host.digital.addAnalogSenseDriver(digitalNet);
  }

  static const double strongOhms = 50.0;
  static const double weakOhms = 10000.0;
  static const double lowFraction = 0.3;
  static const double highFraction = 0.7;

  final MixedSignalHost host;
  final int node;
  final int digitalNet;
  final bool drives;

  late final Driver _sense;
  Logic _level = Logic.x;

  double _conductance = 0.0;
  double _targetVolts = 0.0;

  /// Voltage the digital side currently asks for on this net (for tests
  /// and the probe); null when the digital side leaves it floating.
  double? get drivenVolts => _conductance == 0.0 ? null : _targetVolts;

  /// Last logic level read from the analog side.
  Logic get senseLevel => _level;

  @override
  int get extraUnknowns => 0;

  @override
  int? branchIndex;

  @override
  void setTime(double time) {
    host.advanceTo(time);
    if (!drives) return;
    final drive = host.digital.driveOf(digitalNet);
    final vHigh = host.setup.vHigh;
    final ohms = drive.strong ? strongOhms : weakOhms;
    switch (drive.value) {
      case Logic.zero:
        _targetVolts = 0.0;
        _conductance = 1.0 / ohms;
      case Logic.one:
        _targetVolts = vHigh;
        _conductance = 1.0 / ohms;
      case Logic.x:
        _targetVolts = vHigh / 2.0;
        _conductance = 1.0 / ohms;
      case Logic.z:
        _targetVolts = 0.0;
        _conductance = 0.0;
    }
  }

  @override
  void stamp(List<List<double>> A, List<double> b, double dt, Solution? guess) {
    if (_conductance == 0.0 || node <= 0) return;
    final i = node - 1;
    A[i][i] += _conductance;
    b[i] += _conductance * _targetVolts;
  }

  @override
  void updateState(Solution s) {
    final v = node == 0 ? 0.0 : s.voltage(node);
    final vHigh = host.setup.vHigh;
    var next = _level;
    if (v >= vHigh * highFraction) {
      next = Logic.one;
    } else if (v <= vHigh * lowFraction) {
      next = Logic.zero;
    }
    if (next != _level) {
      _level = next;
      host.digital.setAnalogSense(_sense, next);
    }
  }
}
