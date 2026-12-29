import 'dart:math' as math;
import 'dart:async';
import 'package:flutter/scheduler.dart';

import '../circuit_model.dart';
import '../sim_display_options.dart';
import '../component_limits.dart';
import 'netlist_builder.dart'; // your unified netlist file; use its real name
import 'circuit_isolate.dart';
import 'scope_trace.dart';
import '../sim_view.dart';
import '../../mcu/mcu_console.dart';
import '../../ic/custom_ic.dart' show flattenCustomIcs;
import '../../digitalSim/digital_netlist.dart'
    show DigitalSignal, digitalPinNames;
import 'package:material_ui/material_ui.dart' show Color;
import '../../digitalSim/digital_sim_controller.dart'
    show DigitalSimController, LogicSource, TracePoint;
import '../../digitalSim/engine/digital_parts_info.dart'
    show kDigitalPartByEngineType;
import '../../digitalSim/engine/logic.dart' show Logic, LogicOps;

/// Result of asking the scope to plot something.
enum AddTraceResult { added, alreadyPresent, full, invalid }

/// One logical electrical net for the node-voltage readout. A net is
/// described only by the component terminals it joins; wires never appear.
class MonitorNet {
  const MonitorNet({
    required this.nodeId,
    required this.name,
    required this.pinNames,
  });

  /// Raw solver node id (use with [SimController.voltageAtNodeId]).
  final int nodeId;

  /// Display name, "N1", "N2", ...
  final String name;

  /// Terminals on this net, e.g. ["R1.2", "Q1.1"].
  final List<String> pinNames;
}

class SimController extends SimView implements LogicSource {
  /// Set by the editor when this controller backs a Mixed circuit.
  bool mixed = false;

  @override
  bool get isMixed => mixed;

  final _engine = CircuitEngineHandle();
  StreamSubscription<EngineEvent>? _sub;
  Netlist? _net;
  CircuitBoard? _board;
  final Map<String, String> _labelByComponentId = {};
  Timer? _rebuildDebounce;
  int _rebuildGeneration = 0;
  bool _loadingCircuit = false;
  bool _circuitLoaded = false;
  bool _resumeAfterLoad = false;

  /// True once the current circuit has been loaded into the engine and is
  /// ready to run. The lesson window uses this to auto-start.
  bool get circuitLoaded => _circuitLoaded && !_loadingCircuit;

  /// The board last given to the engine (read-only use by the monitor).
  CircuitBoard? get board => _board;

  @override
  SimulationSnapshot? snapshot;
  @override
  List<String> errors = const [];
  @override
  String? engineError;
  @override
  bool running = false;

  // ------------------------------------------------------------------
  // TIMING
  //
  // Two independent knobs:
  //   * timeScale  - how fast simulated time runs relative to the wall
  //                  clock (simulated seconds per real second). Changing it
  //                  is live: the worker just re-bases its pacing.
  //   * time step  - the integration step. Smaller = more accurate but more
  //                  solver work per simulated second. "Auto" picks the
  //                  smallest step on a 1-2-5 ladder that keeps the solver
  //                  near [kAutoStepsPerSecond] steps per real second at the
  //                  chosen speed, so raising the speed does not demand
  //                  more steps per second than the CPU can usually supply.
  //                  Changing the step reloads the circuit (state kept).
  // ------------------------------------------------------------------
  static const double minTimeScale = 1e-8;
  static const double maxTimeScale = 100.0;
  static const double kAutoStepsPerSecond = 20000.0;
  static const double minTimeStep = 1e-10;
  static const double maxTimeStep = 1e-3;

  /// 1-2-5 ladder of selectable integration steps (seconds).
  static const List<double> timeStepLadder = <double>[
    1e-10,
    2e-10,
    5e-10,
    1e-9,
    2e-9,
    5e-9,
    1e-8,
    2e-8,
    5e-8,
    1e-7,
    2e-7,
    5e-7,
    1e-6,
    2e-6,
    5e-6,
    1e-5,
    2e-5,
    5e-5,
    1e-4,
    2e-4,
    5e-4,
    1e-3,
  ];

  double timeScale = 1.0;
  // Fixed 200 us by default; automatic stepping is opt-in.
  bool autoTimeStep = false;
  double manualTimeStep = 2e-4;
  double _loadedDt = 0.0;

  /// Integration step actually in force for the next load.
  double get effectiveDt {
    if (!autoTimeStep) return manualTimeStep;
    final byRate = autoTimeStepFor(timeScale);
    final hz = _highestSourceHz();
    if (hz <= 0) return byRate;
    // Fidelity first: a fast source needs enough steps per period (about
    // 40) or the wave is drawn wrongly, even if that slows the simulation.
    return math.min(byRate, stepForFrequency(hz));
  }

  /// Largest ladder step that gives at least [stepsPerPeriod] steps per
  /// period of a [hz] signal (never below the smallest step).
  static double stepForFrequency(double hz, {double stepsPerPeriod = 40}) {
    final wanted = 1.0 / (hz * stepsPerPeriod);
    var best = timeStepLadder.first;
    for (final step in timeStepLadder) {
      if (step <= wanted * (1 + 1e-9)) best = step;
    }
    return best;
  }

  /// Highest source frequency (Hz) on the board, or 0 when there is none.
  double _highestSourceHz() {
    final board = _board;
    if (board == null) return 0.0;
    var best = 0.0;
    for (final c in board.components.values) {
      final f = c.params['frequencyHz'];
      if (f is num && f.isFinite && f > best) best = f.toDouble();
    }
    return best;
  }

  /// Backwards-compatible alias.
  double get dt => effectiveDt;

  /// Smallest ladder step that keeps `timeScale / dt <= kAutoStepsPerSecond`.
  static double autoTimeStepFor(double timeScale) {
    final wanted = timeScale / kAutoStepsPerSecond;
    for (final step in timeStepLadder) {
      if (step >= wanted * (1 - 1e-9)) return step;
    }
    return timeStepLadder.last;
  }

  /// Achieved simulation speed / solver throughput reported by the worker.
  double get achievedSpeed => snapshot?.achievedSpeed ?? 0.0;
  double get stepsPerSecond => snapshot?.stepsPerSecond ?? 0.0;

  void setTimeScale(double value) {
    final clamped = value.isFinite
        ? value.clamp(minTimeScale, maxTimeScale).toDouble()
        : 1.0;
    if (clamped == timeScale) return;
    timeScale = clamped;
    _applyTiming();
  }

  void setAutoTimeStep(bool value) {
    if (autoTimeStep == value) return;
    autoTimeStep = value;
    _applyTiming();
  }

  void setManualTimeStep(double value) {
    final clamped = value.isFinite
        ? value.clamp(minTimeStep, maxTimeStep).toDouble()
        : manualTimeStep;
    if (clamped == manualTimeStep) return;
    manualTimeStep = clamped;
    _applyTiming();
  }

  void _applyTiming() {
    final board = _board;
    if (board != null && _loadedDt > 0 && effectiveDt != _loadedDt) {
      rebuild(board); // keeps stored energy; resumes automatically if running
    } else if (running) {
      // Live re-time: the worker re-bases its wall-clock pacing.
      _engine.startSimulation(timeScale: timeScale);
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // SCOPE
  // ------------------------------------------------------------------

  /// Legacy per-node history (one entry per UI frame), kept for callers and
  /// tests that read [scope]. The oscilloscope uses [traces] instead.
  final Map<int, List<double>> scope = {};
  static const _scopeLen = 600;

  /// Active oscilloscope channels (at most [kMaxScopeTraces]).
  final List<ScopeTrace> traces = [];
  int _nextTraceId = 1;

  /// The engine restarts its clock at 0 on every circuit load. The scope's
  /// time axis must keep increasing, so loads accumulate into this offset.
  double _timeOffset = 0.0;
  double _lastEngineTime = 0.0;

  /// Continuous simulated time shown on the scope (seconds).
  double get scopeTime => _timeOffset + _lastEngineTime;

  bool get scopeFull => traces.length >= kMaxScopeTraces;

  // ------------------------------------------------------------------
  // LOGIC PARTS (mixed circuits)
  //
  // When the board has logic parts, the engine runs them in the digital
  // engine alongside the analog solver. Their waveforms arrive with every
  // snapshot and feed the logic analyzer through [LogicSource].
  // ------------------------------------------------------------------
  List<DigitalSignal> _logicSignals = const [];
  final Set<int> _logicWatched = <int>{};
  final Map<int, List<TracePoint>> _logicTraces = {};
  double _logicWindowNs = 1e8;
  bool _logicUserZoomed = false;
  static const int _maxLogicPoints = 4000;

  @override
  List<DigitalSignal> get logicSignals => _logicSignals;
  @override
  Set<int> get logicWatched => _logicWatched;
  @override
  Map<int, List<TracePoint>> get logicTraces => _logicTraces;
  @override
  double get logicWindowNs => _logicWindowNs;
  @override
  int get logicTimeNs => (scopeTime * 1e9).round();
  @override
  List<String> get logicErrors => errors;
  @override
  String? get logicEngineError => engineError;
  @override
  bool get logicSupportsStepping => false;
  @override
  void logicStepOnce() {}
  @override
  void logicZoomIn() {
    _logicUserZoomed = true;
    _logicWindowNs = (_logicWindowNs / 2).clamp(1e3, 1e12).toDouble();
    notifyListeners();
  }

  @override
  void logicZoomOut() {
    _logicUserZoomed = true;
    _logicWindowNs = (_logicWindowNs * 2).clamp(1e3, 1e12).toDouble();
    notifyListeners();
  }

  @override
  void logicToggleWatch(int net) {
    if (_logicWatched.add(net)) {
      final v = _logicNow(net);
      if (v != null) _recordLogic(net, v, logicTimeNs);
    } else {
      _logicWatched.remove(net);
      _logicTraces.remove(net);
    }
    notifyListeners();
  }

  Logic? _logicNow(int net) {
    final values = snapshot?.digitalValues;
    if (values == null || net < 0 || net >= values.length) return null;
    return values[net];
  }

  void _recordLogic(int net, Logic v, int tNs) {
    if (!_logicWatched.contains(net)) return;
    final list = _logicTraces.putIfAbsent(net, () => <TracePoint>[]);
    if (list.isNotEmpty && list.last.value == v) return;
    list.add(TracePoint(tNs, v));
    if (list.length > _maxLogicPoints) {
      list.removeRange(0, list.length - _maxLogicPoints);
    }
  }

  final McuConsole _mcuConsole = McuConsole();

  @override
  McuConsole? get mcuConsole => _mcuConsole;

  @override
  void sendSerial(String label, String text) =>
      _engine.sendSerial(label, text);

  // ---- LCD screens and keypads ---------------------------------------

  final Map<String, String> _screens = {}; // part label -> 64 characters
  final Map<String, int> _keypadMask = {}; // part label -> held keys
  final Map<String, Set<String>> _padHeld = {};

  @override
  bool handleKeypadKey(String key, bool down) {
    const layout = '123A456B789C*0#D';
    final idx = layout.indexOf(key);
    final b = _board;
    if (idx < 0 || b == null || !_circuitLoaded) return false;
    var handled = false;
    for (final c in b.components.values) {
      if (c.def.engineType != 'dgKeypad') continue;
      handled = true;
      final held = _padHeld.putIfAbsent(c.label, () => <String>{});
      final changed = down ? held.add(key) : held.remove(key);
      if (!changed) continue;
      var mask = 0;
      for (final k in held) {
        mask |= 1 << layout.indexOf(k);
      }
      _keypadMask[c.label] = mask;
      _engine.setValue(c.label, mask.toDouble());
      _notifyOnNextFrame();
    }
    return handled;
  }

  void _ingestDisplays(SimulationSnapshot e) {
    if (e.displays.isEmpty) return;
    _screens.addAll(e.displays);
  }

  void _ingestMcu(SimulationSnapshot e) {
    for (final o in e.mcuOutput) {
      if (o.text.isNotEmpty) _mcuConsole.add(o.label, o.text);
      if (o.error != null) {
        _mcuConsole.setError(o.label, o.error!);
        // Also list it in the Problems tab, with the part's name.
        final msg = '${o.label}: ${o.error!.replaceAll('\n', ' ')}';
        engineError = engineError == null ? msg : '$engineError\n$msg';
      }
    }
  }

  void _ingestLogic(SimulationSnapshot e) {
    if (_logicWatched.isEmpty || e.digitalEvents.isEmpty) return;
    final offsetNs = (_timeOffset * 1e9).round();
    for (final ev in e.digitalEvents) {
      _recordLogic(ev.net, ev.value, offsetNs + ev.timeNs);
    }
  }

  /// Re-selects the analyzer's signals after a rebuild, keeping the ones
  /// the user was watching (matched by name) and their history.
  void _resetLogic(Netlist net, {required bool keepHistory}) {
    final oldNameByNet = {for (final s in _logicSignals) s.net: s.name};
    final oldWatched = {
      for (final n in _logicWatched)
        if (oldNameByNet[n] != null) oldNameByNet[n]!,
    };
    final oldTraces = Map<int, List<TracePoint>>.of(_logicTraces);

    _logicSignals = net.digitalSignals;
    _logicWatched.clear();
    _logicTraces.clear();
    if (_logicSignals.isEmpty) return;

    for (final s in _logicSignals) {
      if (oldWatched.contains(s.name)) _logicWatched.add(s.net);
    }
    if (_logicWatched.isEmpty) {
      for (final s in _logicSignals) {
        if (s.isClock) _logicWatched.add(s.net);
      }
      for (final s in _logicSignals) {
        if (_logicWatched.length >= 6) break;
        _logicWatched.add(s.net);
      }
    }
    if (keepHistory) {
      final oldNetByName = {
        for (final e in oldNameByNet.entries) e.value: e.key,
      };
      for (final s in _logicSignals) {
        final oldNet = oldNetByName[s.name];
        final pts = oldNet == null ? null : oldTraces[oldNet];
        if (pts != null && _logicWatched.contains(s.net)) {
          _logicTraces[s.net] = pts;
        }
      }
    }
    if (!_logicUserZoomed) {
      // About ten periods of the fastest clock, never shorter than 20 us.
      double? fastest;
      final board = _board;
      if (board != null) {
        for (final c in board.components.values) {
          if (c.def.engineType != 'dgClock') continue;
          final f = c.params['frequencyHz'];
          if (f is num && f > 0 && (fastest == null || f > fastest)) {
            fastest = f.toDouble();
          }
        }
      }
      _logicWindowNs = fastest == null
          ? 1e8
          : (10e9 / fastest).clamp(2e4, 1e12).toDouble();
    }
  }

  static bool _isLogicType(String? engineType) =>
      engineType != null && kDigitalPartByEngineType.containsKey(engineType);

  @override
  bool get showsLogic => _logicSignals.isNotEmpty || _hasLogicParts;

  bool get _hasLogicParts {
    final board = _board;
    if (board == null) return false;
    return board.components.values.any((c) => _isLogicType(c.def.engineType));
  }

  @override
  bool isLogicPart(PlacedComponent component) =>
      _isLogicType(component.def.engineType);

  Logic? _pinLogic(PinRef pin) {
    final net = _net?.digitalPinNet[pin];
    if (net == null) return null;
    return _logicNow(net);
  }

  @override
  Color? logicColorAtPin(PinRef pin) {
    // Only purely logic nets are drawn as logic; nets that touch analog
    // parts keep the voltage colouring.
    final net = _net;
    if (net == null || net.pinNode[pin] != null) return null;
    final v = _pinLogic(pin);
    return v == null ? null : DigitalSimController.colorOf(v);
  }

  @override
  List<int>? pinLevelsFor(PlacedComponent component) {
    if (!isLogicPart(component) || _net == null) return null;
    final levels = [
      for (var i = 0; i < component.def.pins.length; i++)
        switch (_pinLogic(PinRef(component.id, i))) {
          Logic.zero => 0,
          Logic.one => 1,
          Logic.x => 2,
          Logic.z => 3,
          null => -1,
        },
    ];
    if (component.def.engineType == 'dgLed') {
      // PWM: an extra entry (10 + duty percent) lets the symbol glow with
      // the average brightness instead of flickering.
      final d = digitalDutyAtPin(PinRef(component.id, 0));
      if (d != null && d > 0.01 && d < 0.99) {
        levels.add(10 + (d * 100).round());
      }
    }
    if (component.def.engineType == 'dgKeypad') {
      levels.add(_keypadMask[component.label] ?? 0);
    } else if (component.def.engineType == 'dgLcd16x4') {
      final text = _screens[component.label] ?? '';
      for (var i = 0; i < 64; i++) {
        levels.add(i < text.length ? text.codeUnitAt(i) : 32);
      }
    }
    return levels;
  }

  @override
  String? stateText(PlacedComponent component) {
    if (!isLogicPart(component) || snapshot == null) return null;
    final names = digitalPinNames(component);
    final parts = <String>[];
    for (var i = 0; i < names.length && i < component.def.pins.length; i++) {
      final v = _pinLogic(PinRef(component.id, i));
      parts.add('${names[i]}=${v == null ? '-' : v.symbol}');
    }
    if (parts.length > 8) return '${parts.take(8).join('  ')} ...';
    return parts.join('  ');
  }

  // Hand-operated logic inputs (toggle switch, 4-bit input).
  int _valueOf(PlacedComponent c) {
    final v = c.params['value'];
    return v is num ? v.round() : 0;
  }

  @override
  String? liveParamKey(String engineType) => switch (engineType) {
    'dgToggle' || 'dgInput4' => 'value',
    'dgClock' => 'frequencyHz',
    _ => null,
  };

  @override
  String? floatingToggleLabel(PlacedComponent component) {
    switch (component.def.engineType) {
      case 'dgToggle':
        return '${_valueOf(component) & 1}';
      case 'dgInput4':
        return (_valueOf(component) & 0xF).toRadixString(16).toUpperCase();
    }
    return null;
  }

  @override
  bool floatingToggleOn(PlacedComponent component) => _valueOf(component) != 0;

  @override
  void pressFloatingToggle(PlacedComponent component, CircuitBoard board) {
    final current = _valueOf(component);
    final int next;
    switch (component.def.engineType) {
      case 'dgToggle':
        next = (current & 1) == 1 ? 0 : 1;
      case 'dgInput4':
        next = ((current & 0xF) + 1) & 0xF;
      default:
        return;
    }
    board.setComponentParamValue(component.id, 'value', next);
  }

  @override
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
      _lastEngineTime = e.simTime;
      for (var i = 0; i < e.nodeVoltages.length; i++) {
        final buf = scope.putIfAbsent(i + 1, () => <double>[]);
        buf.add(e.nodeVoltages[i]);
        if (buf.length > _scopeLen) buf.removeAt(0);
      }
      _updateGlow(e);
      _updateDuty(e);
      _ingestSamples(e);
      _ingestLogic(e);
      _ingestMcu(e);
      _ingestDisplays(e);
      _checkLimits();
      // Data is stored immediately, but listeners are told at most once per
      // display frame so the UI rebuilds in step with vsync.
      _notifyOnNextFrame();
      return;
    } else if (e is EngineErrorEvent) {
      engineError = e.message;
      running = false;
      if (!_loadingCircuit) _resumeAfterLoad = false;
    } else if (e is EngineStoppedEvent) {
      running = false;
    }
    notifyListeners();
  }

  bool _frameNotifyPending = false;
  bool _disposed = false;

  void _notifyOnNextFrame() {
    if (_frameNotifyPending || _disposed) return;
    _frameNotifyPending = true;
    try {
      SchedulerBinding.instance.scheduleFrameCallback((_) {
        _frameNotifyPending = false;
        if (!_disposed) notifyListeners();
      });
    } catch (_) {
      // No Flutter binding (plain unit tests): notify straight away.
      _frameNotifyPending = false;
      notifyListeners();
    }
  }

  void _ingestSamples(SimulationSnapshot e) {
    if (traces.isEmpty || e.samples.isEmpty) return;

    final labelIndex = <String, int>{
      for (var i = 0; i < e.sampleLabels.length; i++) e.sampleLabels[i]: i,
    };

    for (final sample in e.samples) {
      final t = _timeOffset + sample.t;
      for (final trace in traces) {
        final v = _traceValue(trace, sample, labelIndex);
        if (v != null) trace.buffer.add(t, v);
      }
    }
  }

  double? _traceValue(
    ScopeTrace trace,
    ScopeSample sample,
    Map<String, int> labelIndex,
  ) {
    final net = _net;
    if (net == null) return null;

    double? nodeVoltage(int? node) {
      if (node == null) return null;
      if (node == 0) return 0.0;
      final index = node - 1;
      if (index < 0 || index >= sample.nodeVoltages.length) return null;
      return sample.nodeVoltages[index];
    }

    switch (trace.quantity.kind) {
      case ScopeQuantityKind.voltageAcross:
        final a = nodeVoltage(net.pinNode[PinRef(trace.targetId, 0)]);
        final b = nodeVoltage(net.pinNode[PinRef(trace.targetId, 1)]);
        if (a == null || b == null) return null;
        return a - b;
      case ScopeQuantityKind.pinVoltage:
        return nodeVoltage(
          net.pinNode[PinRef(trace.targetId, trace.quantity.pin)],
        );
      case ScopeQuantityKind.wireVoltage:
        final wire = _board?.wires[trace.targetId];
        if (wire == null) return null;
        return nodeVoltage(net.pinNode[wire.fromRef]);
      case ScopeQuantityKind.current:
        final label = trace.isWire
            ? net.wireLabelById[trace.targetId]
            : _labelByComponentId[trace.targetId];
        if (label == null) return null;
        final index = labelIndex[label];
        if (index == null || index >= sample.currents.length) return null;
        return sample.currents[index];
    }
  }

  /// Name shown on a channel chip: the component label or the wire id.
  String traceTargetName(ScopeTrace trace) {
    if (trace.isWire) return trace.targetId;
    return _board?.components[trace.targetId]?.label ??
        _labelByComponentId[trace.targetId] ??
        trace.targetId;
  }

  String traceName(ScopeTrace trace) =>
      '${traceTargetName(trace)} ${trace.quantity.label}';

  /// Measurements a channel can switch between.
  List<ScopeQuantity> quantityOptionsFor(ScopeTrace trace) {
    if (trace.isWire) {
      return const [ScopeQuantity.wireVoltage, ScopeQuantity.current];
    }
    final pinCount = _board?.components[trace.targetId]?.def.pins.length ?? 2;
    if (pinCount <= 2) {
      return const [ScopeQuantity.across, ScopeQuantity.current];
    }
    return [
      for (var p = 0; p < pinCount; p++) ScopeQuantity.pinVoltage(p),
      ScopeQuantity.current,
    ];
  }

  int _freeColorSlot() {
    final used = {for (final t in traces) t.colorSlot};
    for (var i = 0; i < kMaxScopeTraces; i++) {
      if (!used.contains(i)) return i;
    }
    return 0;
  }

  /// Plots a placed component. Two-terminal parts default to the voltage
  /// across them; parts with three or more terminals default to the voltage
  /// at their first terminal (e.g. a transistor's collector).
  AddTraceResult addComponentTrace(String componentId) {
    final component = _board?.components[componentId];
    if (component == null ||
        component.def.isGround ||
        component.def.pins.isEmpty) {
      return AddTraceResult.invalid;
    }
    if (traces.any((t) => !t.isWire && t.targetId == componentId)) {
      return AddTraceResult.alreadyPresent;
    }
    if (scopeFull) return AddTraceResult.full;

    final pinCount = component.def.pins.length;
    final quantity = pinCount >= 3
        ? ScopeQuantity.pinVoltage(0)
        : (pinCount == 2 ? ScopeQuantity.across : ScopeQuantity.pinVoltage(0));

    traces.add(
      ScopeTrace(
        id: _nextTraceId++,
        targetId: componentId,
        isWire: false,
        quantity: quantity,
        colorSlot: _freeColorSlot(),
      ),
    );
    notifyListeners();
    return AddTraceResult.added;
  }

  /// Plots a wire (voltage of its net by default).
  AddTraceResult addWireTrace(String wireId) {
    if (_board?.wires[wireId] == null) return AddTraceResult.invalid;
    if (traces.any((t) => t.isWire && t.targetId == wireId)) {
      return AddTraceResult.alreadyPresent;
    }
    if (scopeFull) return AddTraceResult.full;

    traces.add(
      ScopeTrace(
        id: _nextTraceId++,
        targetId: wireId,
        isWire: true,
        quantity: ScopeQuantity.wireVoltage,
        colorSlot: _freeColorSlot(),
      ),
    );
    notifyListeners();
    return AddTraceResult.added;
  }

  void removeTrace(int id) {
    final before = traces.length;
    traces.removeWhere((t) => t.id == id);
    if (traces.length != before) notifyListeners();
  }

  void clearTraces() {
    if (traces.isEmpty) return;
    traces.clear();
    notifyListeners();
  }

  /// Switches what a channel measures. History is cleared because the old
  /// samples were a different quantity.
  void setTraceQuantity(int id, ScopeQuantity quantity) {
    for (final trace in traces) {
      if (trace.id == id && trace.quantity != quantity) {
        trace.quantity = quantity;
        trace.buffer.clear();
        notifyListeners();
        return;
      }
    }
  }

  /// Wipes recorded waveform history but keeps the channels.
  void clearScopeData() {
    for (final trace in traces) {
      trace.buffer.clear();
    }
    notifyListeners();
  }

  void _pruneTraces(CircuitBoard board) {
    traces.removeWhere((trace) {
      if (trace.isWire) return !board.wires.containsKey(trace.targetId);
      final component = board.components[trace.targetId];
      if (component == null) return true;
      // Parts that were replaced by something with fewer pins.
      if (trace.quantity.kind == ScopeQuantityKind.pinVoltage &&
          trace.quantity.pin >= component.def.pins.length) {
        return true;
      }
      return false;
    });
  }

  // ------------------------------------------------------------------
  // LOADING
  // ------------------------------------------------------------------

  /// Call when connectivity or the component set changes (add/delete
  /// part or wire). NOT on drags or value edits.
  @override
  void rebuild(CircuitBoard board, {bool preserveTransientState = true}) {
    _board = board;
    _rebuildDebounce?.cancel();
    final generation = ++_rebuildGeneration;

    _rebuildDebounce = Timer(const Duration(milliseconds: 50), () async {
      // Keep a pending run request if another rebuild superseded an in-flight
      // load. A user Stop explicitly clears this request.
      final shouldResume = running || _resumeAfterLoad;
      _resumeAfterLoad = shouldResume;
      final net = buildNetlist(flattenCustomIcs(board));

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
      _pruneTraces(board);
      _resetLogic(net, keepHistory: preserveTransientState);
      _glowCurrent.clear();
      _duty.clear();
      _dutyLevel.clear();
      _dutyLastNs.clear();
      _dutyFrameStartNs = 0;
      _mcuConsole.clear();
      _screens.clear();
      _keypadMask.clear();
      _padHeld.clear();

      if (!preserveTransientState) {
        // Explicit reset: restart the scope's time axis and wipe history.
        _timeOffset = 0.0;
        _lastEngineTime = 0.0;
        for (final trace in traces) {
          trace.buffer.clear();
        }
      }

      if (errors.isNotEmpty) {
        _loadingCircuit = false;
        _circuitLoaded = false;
        _resumeAfterLoad = false;
        _engine.stopSimulation();
        running = false;
        notifyListeners();
        return;
      }

      // The worker restarts its clock on load; carry the elapsed time into
      // the offset so waveforms stay continuous across switch flips, edits
      // and topology changes.
      _timeOffset += _lastEngineTime;
      _lastEngineTime = 0.0;

      // The worker stops the old simulation when it receives LoadCircuitCmd.
      // Wait for its explicit result before allowing Run or resuming playback.
      _loadingCircuit = true;
      _circuitLoaded = false;
      running = false;
      notifyListeners();

      final dt = effectiveDt;
      final loaded = await _engine.loadCircuit(
        net.nodeCount,
        net.components,
        dt: dt,
        preserveTransientState: preserveTransientState,
        adaptiveTimestep: true,
        mixed: net.mixed,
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

      _loadedDt = dt;
      _loadingCircuit = false;
      _circuitLoaded = true;
      final resume = _resumeAfterLoad;
      _resumeAfterLoad = false;
      running = false;
      if (resume) start();
      notifyListeners();
    });
  }

  @override
  void start() {
    if (_loadingCircuit) {
      _resumeAfterLoad = true;
      return;
    }
    if (!_circuitLoaded || _net == null || errors.isNotEmpty) return;
    _resumeAfterLoad = false;
    running = true;
    _engine.startSimulation(timeScale: timeScale);
    notifyListeners();
  }

  @override
  void stop() {
    // Stop also cancels an automatic resume waiting for a circuit load.
    _resumeAfterLoad = false;
    _engine.stopSimulation();
    running = false;
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // PART LIMITS (see component_limits.dart)
  // ------------------------------------------------------------------

  /// Consecutive frames each part has been over its limit; a part is only
  /// destroyed after a few frames so a one-frame numerical spike cannot
  /// blow it.
  final Map<String, int> _overstressFrames = {};
  static const int _framesToBlow = 3;
  String? _blowMessage;

  void _checkLimits() {
    final board = _board;
    if (board == null) return;
    if (!SimDisplayOptions.instance.partLimits) {
      _overstressFrames.clear();
      return;
    }
    String? message;
    final ids = <String>[];
    for (final c in board.components.values) {
      if (!canBlow(c.def.engineType) || isBlown(c)) continue;
      final reason = overstress(
        c,
        current: currentThroughComponent(c),
        voltage: voltageAcrossComponent(c),
      );
      if (reason == null) {
        _overstressFrames.remove(c.id);
        continue;
      }
      final n = (_overstressFrames[c.id] ?? 0) + 1;
      if (n >= _framesToBlow) {
        _overstressFrames.remove(c.id);
        ids.add(c.id);
        message = '$reason: part destroyed';
      } else {
        _overstressFrames[c.id] = n;
      }
    }
    if (ids.isEmpty) return;
    _blowMessage = message;
    // Board edits are picked up by the canvas, which reloads the circuit.
    for (final id in ids) {
      board.blowComponent(id);
    }
  }

  @override
  String? takeBlowMessage() {
    final m = _blowMessage;
    _blowMessage = null;
    return m;
  }

  @override
  List<ScopeTrace> get probeTraces => traces;

  @override
  void reset(CircuitBoard board) {
    _overstressFrames.clear();
    board.repairAll(); // a reset also replaces destroyed parts
    stop(); // running = false first, so rebuild won't auto-resume
    // Unlike a switch/topology change, an explicit reset clears stored energy.
    rebuild(board, preserveTransientState: false);
  }

  /// Dial drag. Live for R / V / I; everything else needs a reload.
  /// Update the component's params on the board BEFORE calling this, so a
  /// rebuild picks up the new value.
  @override
  void setValue(String label, String engineType, double v, CircuitBoard board) {
    const liveTypes = {
      'resistor',
      'voltageSource',
      'currentSource',
      'capacitor',
      'inductor',
      'dgToggle',
      'dgInput4',
      'dgClock',
    };
    if (liveTypes.contains(engineType)) {
      _engine.setValue(label, v);
    } else {
      rebuild(board); // capacitor/inductor/zener: baked in at build time
    }
  }

  // --- Read helpers for painters/panels ---

  @override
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
  ///
  /// Terminal currents use the solver convention: positive current enters
  /// the component at that terminal.
  double? currentAtPin(PinRef ref) {
    final label = _labelByComponentId[ref.componentId];

    if (label == null) return null;

    return terminalCurrent(label, ref.pinIndex);
  }

  /// Primary current through a placed component.
  ///
  /// The engine's primary component current follows the component's defined
  /// terminal/branch orientation. For multi-terminal parts, use
  /// [currentAtPin] when a specific terminal current is required.
  /// Smoothed copy of each part's frame-averaged current (see
  /// [SimulationSnapshot.averageCurrents]); it never flickers with PWM.
  final Map<String, double> _glowCurrent = {};

  void _updateGlow(SimulationSnapshot e) {
    if (e.averageCurrents.isEmpty) return;
    // Light smoothing across frames (about 0.1 s) on top of the true
    // per-frame average from the engine.
    const alpha = 0.3;
    e.averageCurrents.forEach((label, v) {
      final old = _glowCurrent[label];
      _glowCurrent[label] = old == null ? v : old + (v - old) * alpha;
    });
  }

  // Smoothed "fraction of time high" per logic net, so a PWM-driven digital
  // LED glows steadily instead of flickering.
  final Map<int, double> _duty = {};
  final Map<int, Logic> _dutyLevel = {};
  final Map<int, int> _dutyLastNs = {};
  int _dutyFrameStartNs = 0;

  void _updateDuty(SimulationSnapshot e) {
    final endNs = (e.simTime * 1e9).round();
    final startNs = _dutyFrameStartNs;
    final span = endNs - startNs;
    _dutyFrameStartNs = endNs;
    if (span <= 0) return;
    final high = <int, int>{};
    final touched = <int>{};
    for (final ev in e.digitalEvents) {
      final n = ev.net;
      touched.add(n);
      final prevLevel = _dutyLevel[n] ?? _logicNow(n) ?? Logic.zero;
      final from = _dutyLastNs[n] ?? startNs;
      final t = ev.timeNs.clamp(startNs, endNs);
      if (prevLevel == Logic.one && t > from) {
        high[n] = (high[n] ?? 0) + (t - from);
      }
      _dutyLevel[n] = ev.value;
      _dutyLastNs[n] = t;
    }
    const alpha = 0.3;
    for (final n in touched) {
      final from = _dutyLastNs[n] ?? startNs;
      var h = high[n] ?? 0;
      if (_dutyLevel[n] == Logic.one && endNs > from) h += endNs - from;
      final frac = (h / span).clamp(0.0, 1.0);
      final old = _duty[n];
      _duty[n] = old == null ? frac : old + (frac - old) * alpha;
      _dutyLastNs[n] = endNs;
    }
    // Nets that did not change this frame settle toward their level.
    for (final n in _duty.keys.toList()) {
      if (touched.contains(n)) continue;
      final target = _dutyLevel[n] == Logic.one ? 1.0 : 0.0;
      final old = _duty[n]!;
      final next = old + (target - old) * alpha;
      if ((next - target).abs() < 0.002) {
        _duty.remove(n);
      } else {
        _duty[n] = next;
      }
    }
  }

  @override
  double? digitalDutyAtPin(PinRef pin) {
    final net = _net?.digitalPinNet[pin];
    if (net == null) return null;
    return _duty[net];
  }

  @override
  double? displayCurrentThroughComponent(PlacedComponent component) {
    if (component.def.isGround || component.def.engineType == null) {
      return null;
    }
    final label = _labelByComponentId[component.id] ?? component.label;
    return _glowCurrent[label] ?? currentThrough(label);
  }

  @override
  double? currentThroughComponent(PlacedComponent component) {
    if (component.def.isGround || component.def.engineType == null) {
      return null;
    }

    final label = _labelByComponentId[component.id] ?? component.label;
    return currentThrough(label);
  }

  /// Current through the wire's explicit 1 mΩ netlist branch.
  ///
  /// Wire branches are labelled `__WIRE_<wireId>` by buildNetlist. Reading
  /// that branch directly avoids estimating wire current from a component
  /// terminal (which can be ambiguous for multi-terminal components).
  ///
  /// The solver's branch-current sign follows the wire element's node order,
  /// which is the same order used when the wire branch is built.
  @override
  double? currentThroughWire(String wireId) {
    final label = _net?.wireLabelById[wireId] ?? '__WIRE_$wireId';
    return snapshot?.componentCurrents[label];
  }

  /// Power absorbed by a component: the sum over its terminals of
  /// V(terminal to ground) x I(entering that terminal). Positive means the
  /// part dissipates or stores energy, negative means it delivers energy.
  @override
  double? powerOfComponent(PlacedComponent component) {
    if (component.def.isGround || component.def.engineType == null) {
      return null;
    }
    final label = _labelByComponentId[component.id] ?? component.label;
    final terminals = snapshot?.terminalCurrents[label]?.terminalCurrents;
    if (terminals == null || terminals.isEmpty) return null;
    var p = 0.0;
    var any = false;
    for (var i = 0; i < terminals.length && i < component.def.pins.length; i++) {
      final v = voltageAtPin(PinRef(component.id, i));
      if (v == null) continue;
      p += v * terminals[i];
      any = true;
    }
    return any ? p : null;
  }

  /// Per-component power for the readout list (analog parts only).
  List<MapEntry<String, double>> get componentPowerEntries {
    final board = _board;
    if (board == null || snapshot == null) return const [];
    final out = <MapEntry<String, double>>[];
    for (final c in board.components.values) {
      final p = powerOfComponent(c);
      if (p != null) out.add(MapEntry(c.label, p));
    }
    return out;
  }

  /// Real rotor speed (rad/s, signed) of a DC motor from the live model.
  @override
  double? motorSpeedRadPerSec(PlacedComponent component) {
    if (component.def.engineType != 'dcMotor') return null;
    final label = _labelByComponentId[component.id] ?? component.label;
    return snapshot?.motorSpeeds[label];
  }

  /// Voltage from pin 0 to pin 1 of a placed component.
  ///
  /// This is the conventional two-terminal voltage V(pin 0) - V(pin 1).
  /// Components with fewer than two pins (such as ground) have no voltage
  /// across them and return null.
  @override
  double? voltageAcrossComponent(PlacedComponent component) {
    if (component.def.pins.length < 2) return null;

    final first = voltageAtPin(PinRef(component.id, 0));
    final second = voltageAtPin(PinRef(component.id, 1));
    if (first == null || second == null) return null;

    final v = first - second;
    // Non-polarised two-terminal passives have no "+" side, so flipping the
    // part must not flip the reading: report the magnitude.
    return _nonPolarisedTypes.contains(component.def.engineType) ? v.abs() : v;
  }

  static const Set<String> _nonPolarisedTypes = {
    'resistor',
    'capacitor',
    'inductor',
    'variableResistor',
    'ntc',
    'ptc',
    'ldr',
    'varistor',
    'crystal',
    'fuse',
  };

  /// Logical circuit node IDs available for monitoring.
  ///
  /// Node 0 is ground and is intentionally omitted from the selectable list.
  /// The netlist already merges pins connected by wires, so this list does
  /// not expose individual wire segments or implementation-only pin nodes.
  List<int> get monitorNodeIds {
    final nodes = _net?.pinNode.values.toSet();
    if (nodes == null || nodes.isEmpty) return const <int>[];

    final result = nodes.where((node) => node > 0).toList()..sort();
    return List<int>.unmodifiable(result);
  }

  /// Electrical nets for the node-voltage readout, one per group of
  /// wire-connected terminals. Wires are never listed as nodes; each net is
  /// described by the component terminals it joins.
  List<MonitorNet> get monitorNets {
    final net = _net;
    final board = _board;
    if (net == null || board == null || net.monitorNodeIds.isEmpty) {
      return const <MonitorNet>[];
    }

    final ids = List<int>.of(net.monitorNodeIds)..sort();
    final result = <MonitorNet>[];
    for (var i = 0; i < ids.length; i++) {
      final pins = net.monitorNetPins[ids[i]] ?? const <PinRef>[];
      final names = <String>[
        for (final pin in pins)
          if (board.components[pin.componentId] != null)
            '${board.components[pin.componentId]!.label}.${pin.pinIndex + 1}',
      ]..sort();
      result.add(
        MonitorNet(nodeId: ids[i], name: 'N${i + 1}', pinNames: names),
      );
    }
    return result;
  }

  /// Voltage at a logical node ID (ground is node 0).
  double? voltageAtNodeId(int nodeId) {
    if (nodeId < 0) return null;
    if (nodeId == 0) return 0.0;

    final voltages = snapshot?.nodeVoltages;
    final index = nodeId - 1;
    if (voltages == null || index < 0 || index >= voltages.length) {
      return null;
    }

    return voltages[index];
  }

  /// Component primary currents for the readout list. Internal wire
  /// branches are excluded.
  Iterable<MapEntry<String, double>> get componentCurrentEntries {
    final currents = snapshot?.componentCurrents;
    if (currents == null) return const <MapEntry<String, double>>[];
    return currents.entries.where((e) => !e.key.startsWith('__WIRE_'));
  }

  @override
  void dispose() {
    _disposed = true;
    _rebuildGeneration++;
    _resumeAfterLoad = false;
    _rebuildDebounce?.cancel();
    _sub?.cancel();
    _engine.dispose();
    _mcuConsole.dispose();
    super.dispose();
  }
}
