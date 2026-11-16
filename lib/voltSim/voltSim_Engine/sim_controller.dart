import 'dart:async';
import 'package:flutter/foundation.dart';

import '../circuit_model.dart';
import 'netlist_builder.dart'; // your unified netlist file; use its real name
import 'circuit_isolate.dart';

class SimController extends ChangeNotifier {
  final _engine = CircuitEngineHandle();
  StreamSubscription<EngineEvent>? _sub;
  Netlist? _net;
  Timer? _rebuildDebounce;

  SimulationSnapshot? snapshot;
  List<String> errors = const [];
  String? engineError;
  bool running = false;
  int stepsPerFrame = 500;
  double dt = 1e-5;

  // Scope history: node index -> samples
  final Map<int, List<double>> scope = {};
  static const _scopeLen = 600;

  Future<void> init() async {
    await _engine.start();
    await _engine.ready;
    _sub = _engine.events.listen(_onEvent);
  }

  void _onEvent(EngineEvent e) {
    if (e is SimulationSnapshot) {
      snapshot = e;
      for (var i = 0; i < e.nodeVoltages.length; i++) {
        final buf = scope.putIfAbsent(i + 1, () => <double>[]);
        buf.add(e.nodeVoltages[i]);
        if (buf.length > _scopeLen) buf.removeAt(0);
      }
    } else if (e is EngineErrorEvent) {
      engineError = e.message;
      running = false;
    } else if (e is EngineStoppedEvent) {
      running = false;
    }
    notifyListeners();
  }

  /// Call when connectivity or the component set changes (add/delete
  /// part or wire). NOT on drags or value edits.
  void rebuild(CircuitBoard board) {
    _rebuildDebounce?.cancel();
    _rebuildDebounce = Timer(const Duration(milliseconds: 50), () {
      final wasRunning = running;
      final net = buildNetlist(board);
      _net = net;
      errors = net.errors;
      engineError = null;
      scope.clear();
      snapshot = null;
      if (errors.isNotEmpty) {
        _engine.stopSimulation();
        running = false;
        notifyListeners();
        return;
      }
      _engine.loadCircuit(net.nodeCount, net.components, dt: dt);
      // The worker halts on LoadCircuitCmd without telling us, so resume explicitly
      running = false;
      if (wasRunning) start();
      notifyListeners();
    });
  }

  void start() {
    if (_net == null || errors.isNotEmpty) return;
    running = true;
    _engine.startSimulation(stepsPerFrame: stepsPerFrame);
    notifyListeners();
  }

  void stop() {
    _engine.stopSimulation();
    running = false;
    notifyListeners();
  }

  void reset(CircuitBoard board) {
    stop(); // running = false first, so rebuild won't auto-resume
    rebuild(board);
  }

  /// Dial drag. Live for R / V / I; everything else needs a reload.
  /// Update the component's params on the board BEFORE calling this, so a
  /// rebuild picks up the new value.
  void setValue(
      String label, String engineType, double v, CircuitBoard board) {
    const liveTypes = {'resistor', 'voltageSource', 'currentSource'};
    if (liveTypes.contains(engineType)) {
      _engine.setValue(label, v);
    } else {
      rebuild(board); // capacitor/inductor/zener: baked in at build time
    }
  }

  // --- Read helpers for painters/panels ---
  double? voltageAtPin(PinRef p) {
    final n = _net?.pinNode[p];
    final s = snapshot;
    if (n == null || s == null) return null;
    return n == 0 ? 0.0 : s.nodeVoltages[n - 1]; // nodeVoltages[0] is node 1
  }

  double? currentThrough(String label) => snapshot?.componentCurrents[label];

  @override
  void dispose() {
    _rebuildDebounce?.cancel();
    _sub?.cancel();
    _engine.dispose();
    super.dispose();
  }
}