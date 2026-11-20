import 'dart:async';
import 'package:flutter/foundation.dart';

import '../circuit_model.dart';
import 'netlist_builder.dart'; // your unified netlist file; use its real name
import 'circuit_isolate.dart';

class SimController extends ChangeNotifier {
  final _engine = CircuitEngineHandle();
  StreamSubscription<EngineEvent>? _sub;
  Netlist? _net;
  final Map<String, String> _labelByComponentId = {};
  Timer? _rebuildDebounce;
  int _rebuildGeneration = 0;
  bool _loadingCircuit = false;
  bool _circuitLoaded = false;
  bool _resumeAfterLoad = false;

  SimulationSnapshot? snapshot;
  List<String> errors = const [];
  String? engineError;
  bool running = false;
  int stepsPerFrame = 50;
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
      // A frame queued by the previous circuit can arrive while a replacement
      // is loading. Never let that stale frame repopulate a cleared snapshot.
      if (_loadingCircuit || !_circuitLoaded) return;
      snapshot = e;
      for (var i = 0; i < e.nodeVoltages.length; i++) {
        final buf = scope.putIfAbsent(i + 1, () => <double>[]);
        buf.add(e.nodeVoltages[i]);
        if (buf.length > _scopeLen) buf.removeAt(0);
      }
    } else if (e is EngineErrorEvent) {
      engineError = e.message;
      running = false;
      if (!_loadingCircuit) _resumeAfterLoad = false;
    } else if (e is EngineStoppedEvent) {
      running = false;
    }
    notifyListeners();
  }

  /// Call when connectivity or the component set changes (add/delete
  /// part or wire). NOT on drags or value edits.
  void rebuild(CircuitBoard board, {bool preserveTransientState = true}) {
    _rebuildDebounce?.cancel();
    final generation = ++_rebuildGeneration;

    _rebuildDebounce = Timer(const Duration(milliseconds: 50), () async {
      // Keep a pending run request if another rebuild superseded an in-flight
      // load. A user Stop explicitly clears this request.
      final shouldResume = running || _resumeAfterLoad;
      _resumeAfterLoad = shouldResume;
      final net = buildNetlist(board);

      debugPrint('========== NETLIST DEBUG ==========');
      debugPrint('Node count: ${net.nodeCount}');
      debugPrint('Pin assignments:');

      net.pinNode.forEach((pin, node) {
        debugPrint(
          'Component: ${pin.componentId}, '
          'Pin: ${pin.pinIndex}, '
          'Node: $node',
        );
      });

      for (final component in net.components) {
        debugPrint(
          'Element: ${component.label}, '
          'Type: ${component.type}, '
          'Nodes: ${component.nodes}',
        );
      }

      debugPrint('Netlist errors: ${net.errors}');
      debugPrint('===================================');

      _labelByComponentId
        ..clear()
        ..addEntries(
          board.components.values
              .where((c) => !c.def.isGround && c.def.engineType != null)
              .map((c) => MapEntry(c.id, c.label)),
        );
      _net = net;
      errors = net.errors;
      engineError = null;
      scope.clear();
      snapshot = null;

      if (errors.isNotEmpty) {
        _loadingCircuit = false;
        _circuitLoaded = false;
        _resumeAfterLoad = false;
        _engine.stopSimulation();
        running = false;
        notifyListeners();
        return;
      }

      // The worker stops the old simulation when it receives LoadCircuitCmd.
      // Wait for its explicit result before allowing Run or resuming playback.
      _loadingCircuit = true;
      _circuitLoaded = false;
      running = false;
      notifyListeners();

      final loaded = await _engine.loadCircuit(
        net.nodeCount,
        net.components,
        dt: dt,
        preserveTransientState: preserveTransientState,
      );

      // A newer rebuild may have been requested while this load was pending.
      // Its completion must not resume or otherwise mutate the newer request.
      if (generation != _rebuildGeneration) return;

      if (!loaded) {
        _loadingCircuit = false;
        _circuitLoaded = false;
        _resumeAfterLoad = false;
        running = false;
        snapshot = null;
        notifyListeners();
        return;
      }

      _loadingCircuit = false;
      _circuitLoaded = true;
      final resume = _resumeAfterLoad;
      _resumeAfterLoad = false;
      running = false;
      if (resume) start();
      notifyListeners();
    });
  }

  void start() {
    if (_loadingCircuit) {
      _resumeAfterLoad = true;
      return;
    }
    if (!_circuitLoaded || _net == null || errors.isNotEmpty) return;
    _resumeAfterLoad = false;
    running = true;
    _engine.startSimulation(stepsPerFrame: stepsPerFrame);
    notifyListeners();
  }

  void stop() {
    // Stop also cancels an automatic resume waiting for a circuit load.
    _resumeAfterLoad = false;
    _engine.stopSimulation();
    running = false;
    notifyListeners();
  }

  void reset(CircuitBoard board) {
    stop(); // running = false first, so rebuild won't auto-resume
    // Unlike a switch/topology change, an explicit reset clears stored energy.
    rebuild(board, preserveTransientState: false);
  }

  /// Dial drag. Live for R / V / I; everything else needs a reload.
  /// Update the component's params on the board BEFORE calling this, so a
  /// rebuild picks up the new value.
  void setValue(String label, String engineType, double v, CircuitBoard board) {
    const liveTypes = {'resistor', 'voltageSource', 'currentSource'};
    if (liveTypes.contains(engineType)) {
      _engine.setValue(label, v);
    } else {
      rebuild(board); // capacitor/inductor/zener: baked in at build time
    }
  }

  // --- Read helpers for painters/panels ---
  // --- Read helpers for painters/panels ---

  double? voltageAtPin(PinRef p) {
    final n = _net?.pinNode[p];
    final s = snapshot;

    if (n == null || s == null) return null;

    return n == 0 ? 0.0 : s.nodeVoltages[n - 1];
  }

  /// Primary component current.
  double? currentThrough(String label) {
    return snapshot?.componentCurrents[label];
  }

  /// Current entering an individual terminal.
  double? terminalCurrent(String label, int terminalIndex) {
    final terminals = snapshot?.terminalCurrents[label]?.terminalCurrents;

    if (terminals == null ||
        terminalIndex < 0 ||
        terminalIndex >= terminals.length) {
      return null;
    }

    return terminals[terminalIndex];
  }

  /// Current at a particular canvas pin.
  double? currentAtPin(PinRef ref) {
    final label = _labelByComponentId[ref.componentId];

    if (label == null) return null;

    return terminalCurrent(label, ref.pinIndex);
  }

  @override
  void dispose() {
    _rebuildGeneration++;
    _resumeAfterLoad = false;
    _rebuildDebounce?.cancel();
    _sub?.cancel();
    _engine.dispose();
    super.dispose();
  }
}
