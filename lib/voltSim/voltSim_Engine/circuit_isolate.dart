//circuit_isolate.dart
// Runs the MNA circuit engine (mna_solver.dart) in its own isolate and
// streams live simulation data to/from the UI isolate over ports.
//
// WHY AN ISOLATE AT ALL: Dart isolates don't share memory -- everything
// crossing the boundary gets deep-copied. That means the actual `Circuit`
// and `Element` objects can NEVER leave the isolate they were built in
// (they're not meaningfully copyable -- Element identity is how
// Solution.branchCurrents works). So the architecture is necessarily:
//   - Circuit/Element/Solution: live ENTIRELY inside the worker isolate.
//   - Everything crossing the port boundary: plain data only (the
//     command/event classes below -- primitives, String, List, Map).
//
// WHY THROTTLE OUTPUT SEPARATELY FROM THE INTEGRATION TIMESTEP: an RC/RL
// circuit or anything with a fast time constant needs a small internal
// dt (microseconds) for numerical accuracy, but Flutter can't usefully
// redraw faster than its frame rate (~60Hz = ~16ms). Streaming every
// internal step would flood the port with thousands of messages/sec the
// UI just drops. So the worker runs `stepsPerFrame` internal steps per
// output tick and only posts the latest snapshot.

import 'dart:async';
import 'dart:isolate';
import 'mna_solver.dart';
import 'component.dart';
import 'dart:math' as math;

// =====================================================================
// Wire protocol -- plain data only, safe to send across the isolate
// boundary. Keep it this way even as you add fields: no closures, no
// Element/Circuit/Solution references.
// =====================================================================

abstract class EngineCommand {}

/// Describes one component for the worker to build. `nodes` order is
/// component-specific: [a,b] for 2-terminal parts, [collector,base,emitter]
/// for BJT, [drain,gate,source] for MOSFET -- matches mna_solver.dart's
/// addX() parameter order.
class ComponentSpec {
  final String type; // 'resistor','voltageSource','capacitor','diode',...
  final String label; // your handle for later SetValueCmd / current lookup
  final List<int> nodes;
  final Map<String, dynamic> params;
  ComponentSpec(this.type, this.label, this.nodes, this.params);
}

class LoadCircuitCmd implements EngineCommand {
  final int nodeCount;
  final List<ComponentSpec> components;
  final double dt; // internal integration timestep, seconds
  LoadCircuitCmd(this.nodeCount, this.components, {this.dt = 1e-5});
}

/// Live-adjust one component's value (e.g. a potentiometer drag).
/// Field name matches the ComponentSpec params key you'd use when
/// building that component ('ohms', 'volts', 'amps', 'gain', 'gm').
class SetValueCmd implements EngineCommand {
  final String label;
  final double value;
  SetValueCmd(this.label, this.value);
}

class StartCmd implements EngineCommand {
  /// How many internal steps to run per output tick. Raise this for
  /// fast circuits (tight RC constants, oscillators); lower it if the
  /// worker isolate can't keep up in real time.
  final int stepsPerFrame;
  StartCmd({this.stepsPerFrame = 50});
}

class StopCmd implements EngineCommand {}

class ShutdownCmd implements EngineCommand {}

abstract class EngineEvent {}

class ComponentCurrent {
  final double current;
  final List<double> terminalCurrents;

  const ComponentCurrent({
    required this.current,
    required this.terminalCurrents,
  });
}

class SimulationSnapshot implements EngineEvent {
  final double simTime;
  final List<double> nodeVoltages;
  final Map<String, double> componentCurrents;
  final Map<String, ComponentCurrent> terminalCurrents;

  SimulationSnapshot(
    this.simTime,
    this.nodeVoltages,
    this.componentCurrents, {
    this.terminalCurrents = const {},
  });
}

class EngineErrorEvent implements EngineEvent {
  final String message;
  EngineErrorEvent(this.message);
}

class EngineStoppedEvent implements EngineEvent {}

// =====================================================================
// Worker side -- everything below this line runs INSIDE the isolate.
// =====================================================================

class _EngineState {
  Circuit? circuit;
  final Map<String, Element> byLabel = {};
  double dt = 1e-5;
  double simTime = 0.0;
  Timer? loopTimer;
  bool running = false;
}

Element _buildElement(Circuit c, ComponentSpec spec) {
  final n = spec.nodes;
  final p = spec.params;
  switch (spec.type) {
    case 'resistor':
      return c.addResistor(n[0], n[1], p['ohms']!);
    case 'currentSource':
      return c.addCurrentSource(n[0], n[1], p['amps']!);
    case 'voltageSource':
      return c.addVoltageSource(n[0], n[1], p['volts']!);
    case 'capacitor':
      return c.addCapacitor(
        n[0],
        n[1],
        p['farads']!,
        initialVoltage: p['initialVoltage'] ?? 0.0,
      );
    case 'inductor':
      return c.addInductor(
        n[0],
        n[1],
        p['henries']!,
        initialCurrent: p['initialCurrent'] ?? 0.0,
      );
    case 'diode':
      return c.addDiode(n[0], n[1], Is: p['Is'] ?? 1e-14, n: p['n'] ?? 1.0);
    case 'led':
      final colorIndex = (p['colorIndex'] ?? 0.0).toInt();
      return c.addLED(n[0], n[1], color: LedColor.values[colorIndex]);
    case 'zener':
      return c.addZenerDiode(
        n[0],
        n[1],
        breakdownVoltage: p['breakdownVoltage']!,
      );
    case 'bjt':
      return c.addBJT(
        n[0],
        n[2],
        n[1],
        Is: p['Is'] ?? 1e-14,
        BF: p['BF'] ?? 100.0,
        BR: p['BR'] ?? 4.0,
        isPnp: (p['isPnp'] ?? 0.0) != 0.0,
      );
    case 'mosfet':
      return c.addMOSFET(
        n[0],
        n[1],
        n[2],
        k: p['k']!,
        vth: p['vth']!,
        lambda: p['lambda'] ?? 0.0,
        isPmos: (p['isPmos'] ?? 0.0) != 0.0,
      );
    default:
      throw Exception('Unknown component type: ${spec.type}');
  }
}

/// Applies a live value change. Only the fields we made mutable in
/// mna_solver.dart can be adjusted this way -- see the comment there if
/// you want device parameters (Is, BF, vth, ...) adjustable too.
void _applySetValue(Element e, double value) {
  if (e is Resistor) {
    e.resistance = value;
  } else if (e is VoltageSource) {
    e.voltage = value;
  } else if (e is CurrentSource) {
    e.current = value;
  } else if (e is VCVS) {
    e.gain = value;
  } else if (e is VCCS) {
    e.gm = value;
  } else if (e is CCCS) {
    e.gain = value;
  } else if (e is CCVS) {
    e.transresistance = value;
  } else {
    throw Exception('${e.runtimeType} has no live-adjustable value');
  }
}

double _nodeVoltage(Solution s, int node) {
  return s.voltage(node);
}

double _safeExp(double value) {
  return math.exp(value.clamp(-80.0, 80.0));
}

ComponentCurrent _makeCurrent(List<double> terminals) {
  return ComponentCurrent(
    current: terminals.isEmpty ? 0.0 : terminals.first,
    terminalCurrents: terminals,
  );
}

ComponentCurrent _twoTerminalCurrent(double current) {
  return _makeCurrent([current, -current]);
}

ComponentCurrent _extractCurrent(Element e, Solution s) {
  // --------------------------------------------------
  // RESISTOR
  // Positive current flows from nodeA to nodeB.
  // --------------------------------------------------
  if (e is Resistor) {
    final voltage =
        _nodeVoltage(s, e.nodeA) - _nodeVoltage(s, e.nodeB);

    final current = voltage / e.resistance;

    return _twoTerminalCurrent(current);
  }

  // --------------------------------------------------
  // CURRENT SOURCE
  // Its current flows out of nodeFrom and into nodeTo.
  // --------------------------------------------------
  if (e is CurrentSource) {
    return _makeCurrent([-e.current, e.current]);
  }

  // --------------------------------------------------
  // VOLTAGE SOURCE
  // Branch current is positive into the positive terminal.
  // --------------------------------------------------
  if (e is VoltageSource) {
    final current = s.branchCurrents[e] ?? 0.0;
    return _twoTerminalCurrent(current);
  }

  // --------------------------------------------------
  // CAPACITOR
  // Current is calculated by the transient model.
  // --------------------------------------------------
  if (e is Capacitor) {
    return _twoTerminalCurrent(e.current);
  }

  // --------------------------------------------------
  // INDUCTOR
  // Branch current flows from nodeA to nodeB.
  // --------------------------------------------------
  if (e is Inductor) {
    final current = s.branchCurrents[e] ?? 0.0;
    return _twoTerminalCurrent(current);
  }

  // --------------------------------------------------
  // ZENER DIODE
  // Check before Diode in case it extends Diode.
  // --------------------------------------------------
  if (e is ZenerDiode) {
    final vd =
        _nodeVoltage(s, e.anode) - _nodeVoltage(s, e.cathode);

    final forward = e.Is *
        (_safeExp(vd / (e.n * e.Vt)) - 1.0);

    final reverse = -e.breakdownIs *
        (_safeExp(
              -(vd + e.breakdownVoltage) /
                  (e.breakdownN * e.Vt),
            ) -
            1.0);

    return _twoTerminalCurrent(forward + reverse);
  }

  // --------------------------------------------------
  // DIODE / LED
  // Positive current flows from anode to cathode.
  // --------------------------------------------------
  if (e is Diode) {
    final vd =
        _nodeVoltage(s, e.anode) - _nodeVoltage(s, e.cathode);

    final current = e.Is *
        (_safeExp(vd / (e.n * e.Vt)) - 1.0);

    return _twoTerminalCurrent(current);
  }

  // --------------------------------------------------
  // BJT
  // Terminal order: collector, base, emitter.
  // All currents are positive INTO the component.
  // --------------------------------------------------
  if (e is BJT) {
    final sign = e.isPnp ? -1.0 : 1.0;

    final vc = _nodeVoltage(s, e.nodeC);
    final vb = _nodeVoltage(s, e.nodeB);
    final ve = _nodeVoltage(s, e.nodeE);

    final vbe = sign * (vb - ve);
    final vbc = sign * (vb - vc);

    final ebe = _safeExp(vbe / e.Vt);
    final ebc = _safeExp(vbc / e.Vt);

    final icMagnitude =
        e.Is * (ebe - ebc) -
        (e.Is / e.BR) * (ebc - 1.0);

    final ibMagnitude =
        (e.Is / e.BF) * (ebe - 1.0) +
        (e.Is / e.BR) * (ebc - 1.0);

    final ic = sign * icMagnitude;
    final ib = sign * ibMagnitude;
    final ie = -(ic + ib);

    return _makeCurrent([ic, ib, ie]);
  }

  // --------------------------------------------------
  // MOSFET
  // Terminal order: drain, gate, source.
  // All currents are positive INTO the component.
  // --------------------------------------------------
  if (e is MOSFET) {
    final sign = e.isPmos ? -1.0 : 1.0;

    final vd = _nodeVoltage(s, e.nodeD);
    final vg = _nodeVoltage(s, e.nodeG);
    final vs = _nodeVoltage(s, e.nodeS);

    final vgs = sign * (vg - vs);
    final vds = sign * (vd - vs);

    final vov = vgs - e.vth;

    double idMagnitude = 0.0;

    if (vov > 0.0) {
      if (vds < vov) {
        idMagnitude =
            e.k * (vov * vds - 0.5 * vds * vds);
      } else {
        idMagnitude =
            0.5 * e.k * vov * vov *
            (1.0 + e.lambda * vds);
      }
    }

    final id = sign * idMagnitude;

    return _makeCurrent([id, 0.0, -id]);
  }

  // Unsupported element.
  return _makeCurrent([0.0]);
}

void _engineMain(SendPort mainSendPort) {
  final engineReceive = ReceivePort();
  // Handshake: hand back our inbox so the UI side can start sending commands.
  mainSendPort.send(engineReceive.sendPort);

  final state = _EngineState();

  void runFrame(int stepsPerFrame) {
  final circuit = state.circuit;
  if (circuit == null || !state.running) return;

  try {
    Solution s = circuit.step(state.dt);
    state.simTime += state.dt;

    for (int i = 1; i < stepsPerFrame; i++) {
      s = circuit.step(state.dt);
      state.simTime += state.dt;
    }

    final currents = <String, double>{};
    final terminalCurrents = <String, ComponentCurrent>{};

    state.byLabel.forEach((label, element) {
      final result = _extractCurrent(element, s);

      currents[label] = result.current;
      terminalCurrents[label] = result;
    });

    mainSendPort.send(
      SimulationSnapshot(
        state.simTime,
        List<double>.from(s.nodeVoltages),
        currents,
        terminalCurrents: terminalCurrents,
      ),
    );
  } catch (e) {
    mainSendPort.send(
      EngineErrorEvent('Simulation step failed: $e'),
    );

    state.running = false;
    state.loopTimer?.cancel();
  }
}

  void scheduleNextFrame(int stepsPerFrame) {
    if (!state.running) return;
    state.loopTimer = Timer(const Duration(milliseconds: 16), () {
      runFrame(stepsPerFrame);
      scheduleNextFrame(stepsPerFrame);
    });
  }

  engineReceive.listen((message) {
    if (message is LoadCircuitCmd) {
      try {
        state.loopTimer?.cancel();
        state.running = false;
        final circuit = Circuit(message.nodeCount);
        state.byLabel.clear();
        for (final spec in message.components) {
          state.byLabel[spec.label] = _buildElement(circuit, spec);
        }
        state.circuit = circuit;
        state.dt = message.dt;
        state.simTime = 0.0;
        // Establish the correct initial operating point (like SPICE's
        // .OP) before any transient stepping starts, so capacitors/
        // inductors/diodes/transistors don't lurch on frame 1.
        final initialSolution = circuit.solveDC();

        for (final element in state.byLabel.values) {
          if (element is TransientElement) {
            (element as TransientElement).updateState(initialSolution);
          }
        }
      } catch (e) {
        mainSendPort.send(EngineErrorEvent('Failed to load circuit: $e'));
      }
    } else if (message is SetValueCmd) {
      final e = state.byLabel[message.label];
      if (e == null) {
        mainSendPort.send(
          EngineErrorEvent('Unknown component label: ${message.label}'),
        );
        return;
      }
      try {
        _applySetValue(e, message.value);
      } catch (err) {
        mainSendPort.send(EngineErrorEvent(err.toString()));
      }
    } else if (message is StartCmd) {
      state.running = true;
      state.loopTimer?.cancel();
      scheduleNextFrame(message.stepsPerFrame);
    } else if (message is StopCmd) {
      state.running = false;
      state.loopTimer?.cancel();
      mainSendPort.send(EngineStoppedEvent());
    } else if (message is ShutdownCmd) {
      state.loopTimer?.cancel();
      engineReceive.close();
    }
  });
}

// =====================================================================
// UI-isolate side -- this is what your Flutter widgets talk to.
// =====================================================================

class CircuitEngineHandle {
  Isolate? _isolate;
  SendPort? _commandPort;
  ReceivePort? _mainReceive;
  final _events = StreamController<EngineEvent>.broadcast();
  final _readyCompleter = Completer<void>();

  /// Broadcast so multiple widgets (a voltmeter, a scope trace, an LED
  /// glow) can each listen independently.
  Stream<EngineEvent> get events => _events.stream;
  Future<void> get ready => _readyCompleter.future;

  Future<void> start() async {
    final mainReceive = ReceivePort();
    _isolate = await Isolate.spawn(_engineMain, mainReceive.sendPort);
    mainReceive.listen((message) {
      if (message is SendPort) {
        _commandPort = message;
        if (!_readyCompleter.isCompleted) _readyCompleter.complete();
      } else if (message is EngineEvent) {
        if (!_events.isClosed) _events.add(message);
      }
    });
  }

  void loadCircuit(
    int nodeCount,
    List<ComponentSpec> components, {
    double dt = 1e-5,
  }) {
    _commandPort?.send(LoadCircuitCmd(nodeCount, components, dt: dt));
  }

  void setValue(String label, double value) =>
      _commandPort?.send(SetValueCmd(label, value));
  void startSimulation({int stepsPerFrame = 50}) =>
      _commandPort?.send(StartCmd(stepsPerFrame: stepsPerFrame));
  void stopSimulation() => _commandPort?.send(StopCmd());

  void dispose() {
    _commandPort?.send(ShutdownCmd());
    _isolate?.kill(priority: Isolate.immediate);
    _mainReceive?.close();
    _events.close();
  }
}

// =====================================================================
// Example: what this looks like from Flutter (or plain Dart) code.
// =====================================================================

void main() async {
  final engine = CircuitEngineHandle();
  await engine.start();
  await engine.ready;

  final sub = engine.events.listen((event) {
    if (event is SimulationSnapshot) {
      print(
        't=${event.simTime.toStringAsFixed(6)}s  '
        'V(node2)=${event.nodeVoltages[1].toStringAsFixed(4)}',
      );
    } else if (event is EngineErrorEvent) {
      print('ENGINE ERROR: ${event.message}');
    } else if (event is EngineStoppedEvent) {
      print('stopped');
    }
  });

  // RC charging circuit: 5V source -> 1k -> cap to ground.
  engine.loadCircuit(2, [
    ComponentSpec('voltageSource', 'V1', [1, 0], {'volts': 5.0}),
    ComponentSpec('resistor', 'R1', [1, 2], {'ohms': 1000}),
    ComponentSpec('capacitor', 'C1', [2, 0], {'farads': 1e-6}),
  ], dt: 1e-6);

  engine.startSimulation();

  // Simulate a user dragging a "resistance" slider mid-run.
  // await Future.delayed(const Duration(milliseconds: 500));
  //engine.setValue('R1', 2000);

  await Future.delayed(const Duration(seconds: 5));
  engine.stopSimulation();
  await sub.cancel();
  engine.dispose();
}
