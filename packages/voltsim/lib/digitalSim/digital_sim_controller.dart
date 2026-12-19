import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../voltSim/circuit_model.dart';
import '../voltSim/sim_view.dart';
import '../voltSim/voltSim_Engine/circuit_isolate.dart' show SimulationSnapshot;
import 'digital_colors.dart';
import 'digital_netlist.dart';
import 'engine/digital_build.dart';
import 'engine/digital_circuit.dart';
import 'engine/digital_elements.dart';
import 'engine/logic.dart';

/// One recorded change on a net, for the logic analyzer.
class TracePoint {
  const TracePoint(this.timeNs, this.value);
  final int timeNs;
  final Logic value;
}

/// What the logic analyzer needs from a source of logic waveforms. The
/// digital simulator implements it directly; the analog engine implements
/// it for the logic parts of a mixed circuit.
abstract interface class LogicSource implements Listenable {
  List<DigitalSignal> get logicSignals;
  Set<int> get logicWatched;
  Map<int, List<TracePoint>> get logicTraces;
  double get logicWindowNs;
  int get logicTimeNs;
  List<String> get logicErrors;
  String? get logicEngineError;
  bool get logicSupportsStepping;
  void logicStepOnce();
  void logicZoomIn();
  void logicZoomOut();
  void logicToggleWatch(int net);
}

/// Runs the event-driven logic engine for the shared simulator UI.
///
/// It plugs into the same canvas, toolbar and properties panel as the analog
/// `SimController` through [SimView]. Simulation time advances in real time
/// multiplied by [speed], so a 1 Hz clock really blinks once a second at 1x
/// and a 1 MHz clock can be slowed to something visible.
class DigitalSimController extends SimView implements LogicSource {
  DigitalSimController();

  // ---- logic colours (shared by wires and symbols) ----------------------
  static const Color colorHigh = kLogicHigh;
  static const Color colorLow = kLogicLow;
  static const Color colorUnknown = kLogicUnknown;
  static const Color colorFloating = kLogicFloating;

  static Color colorOf(Logic v) => switch (v) {
    Logic.one => colorHigh,
    Logic.zero => colorLow,
    Logic.x => colorUnknown,
    Logic.z => colorFloating,
  };

  // ---- LogicSource --------------------------------------------------------
  @override
  List<DigitalSignal> get logicSignals => signals;
  @override
  Set<int> get logicWatched => watched;
  @override
  Map<int, List<TracePoint>> get logicTraces => traces;
  @override
  double get logicWindowNs => windowNs;
  @override
  int get logicTimeNs => timeNs;
  @override
  List<String> get logicErrors => errors;
  @override
  String? get logicEngineError => engineError;
  @override
  bool get logicSupportsStepping => supportsStepping;
  @override
  void logicStepOnce() => stepOnce();
  @override
  void logicZoomIn() => zoomIn();
  @override
  void logicZoomOut() => zoomOut();
  @override
  void logicToggleWatch(int net) => toggleWatch(net);

  // ---- speed ------------------------------------------------------------
  /// Simulated seconds per real second.
  static const List<double> speeds = [
    1e-6, 1e-5, 1e-4, 1e-3, 1e-2, 1e-1, 1.0, 10.0, 100.0, 1000.0, //
  ];
  int speedIndex = 6; // 1x

  double get speed => speeds[speedIndex.clamp(0, speeds.length - 1)];

  static String speedLabel(double s) {
    if (s >= 1) return '${s.toStringAsFixed(0)}x';
    final inv = (1 / s).round();
    return '1/${inv}x';
  }

  void setSpeedIndex(int index) {
    speedIndex = index.clamp(0, speeds.length - 1);
    notifyListeners();
  }

  // ---- state --------------------------------------------------------------
  DigitalCircuit? _circuit;
  DigitalNetlist? _net;
  bool _running = false;
  List<String> _errors = const [];
  String? _engineError;
  SimulationSnapshot? _snapshot;

  Timer? _timer;
  final Stopwatch _clock = Stopwatch();
  int _lastTickUs = 0;
  double _carryNs = 0;
  bool _disposed = false;

  @override
  bool get running => _running;
  @override
  List<String> get errors => _errors;
  @override
  String? get engineError => _engineError;
  @override
  SimulationSnapshot? get snapshot => _snapshot;

  /// Current simulation time in nanoseconds.
  int get timeNs => _circuit?.timeNs ?? 0;

  bool get hasCircuit => _circuit != null;

  // ---- logic analyzer -----------------------------------------------------
  List<DigitalSignal> signals = const [];
  final Set<int> watched = <int>{};
  final Map<int, List<TracePoint>> traces = {};

  /// Width of the analyzer's time window, nanoseconds.
  double windowNs = 1e9;
  static const int _maxTracePoints = 4000;

  bool _userZoomed = false;

  void zoomIn() {
    _userZoomed = true;
    windowNs = (windowNs / 2).clamp(10.0, 1e12);
    notifyListeners();
  }

  void zoomOut() {
    _userZoomed = true;
    windowNs = (windowNs * 2).clamp(10.0, 1e12);
    notifyListeners();
  }

  void toggleWatch(int net) {
    if (!watched.remove(net)) {
      watched.add(net);
      final c = _circuit;
      if (c != null) _record(net, c.netValue(net), c.timeNs);
    } else {
      traces.remove(net);
    }
    notifyListeners();
  }

  void _record(int net, Logic v, int t) {
    if (!watched.contains(net)) return;
    final list = traces.putIfAbsent(net, () => <TracePoint>[]);
    if (list.isNotEmpty && list.last.value == v) return;
    list.add(TracePoint(t, v));
    if (list.length > _maxTracePoints) {
      list.removeRange(0, list.length - _maxTracePoints);
    }
  }

  // ---- SimView: lifecycle -------------------------------------------------
  @override
  Future<void> init() async {}

  @override
  String get title => 'VoltSim Digital';

  @override
  bool get isDigital => true;

  @override
  String get statusLine => 'speed ${speedLabel(speed)}';

  @override
  void rebuild(CircuitBoard board, {bool preserveTransientState = true}) {
    final wasRunning = _running;
    _timer?.cancel();
    _timer = null;
    _running = false;

    final net = buildDigitalNetlist(board);
    _net = net;
    _errors = net.errors;
    _engineError = null;
    _circuit = null;
    traces.clear();
    _carryNs = 0;

    if (net.errors.isEmpty) {
      try {
        final c = buildDigitalCircuit(net.netCount, net.specs);
        signals = net.signals;
        _chooseWatched();
        c.onNetChange = (n, v, t) => _record(n, v, t);
        c.start();
        c.advanceTo(0); // settle t = 0 so initial values show while paused
        for (final n in watched) {
          _record(n, c.netValue(n), 0);
        }
        _circuit = c;
        if (!_userZoomed) _autoWindow(net);
      } on ArgumentError catch (e) {
        _errors = [e.message.toString()];
      } on StateError catch (e) {
        _engineError = e.message;
      }
    } else {
      signals = net.signals;
    }

    _publish();
    if (wasRunning && _circuit != null) start();
  }

  void _chooseWatched() {
    final previousNames = {
      for (final s in signals)
        if (watched.contains(s.net)) s.name,
    };
    watched.clear();
    if (previousNames.isNotEmpty) {
      for (final s in signals) {
        if (previousNames.contains(s.name)) watched.add(s.net);
      }
    }
    if (watched.isNotEmpty) return;
    for (final s in signals) {
      if (s.isClock) watched.add(s.net);
    }
    for (final s in signals) {
      if (watched.length >= 6) break;
      watched.add(s.net);
    }
  }

  void _autoWindow(DigitalNetlist net) {
    // Show about ten periods of the fastest clock; otherwise one second.
    double? fastest;
    for (final spec in net.specs) {
      if (spec.engineType != 'dgClock') continue;
      final f = (spec.params['frequencyHz'] as num?)?.toDouble() ?? 1.0;
      if (f > 0 && (fastest == null || f > fastest)) fastest = f;
    }
    windowNs = fastest == null ? 1e9 : (10e9 / fastest).clamp(100.0, 1e12);
  }

  @override
  void start() {
    if (_circuit == null || _errors.isNotEmpty || _running) return;
    _running = true;
    _engineError = null;
    _clock.start();
    _lastTickUs = _clock.elapsedMicroseconds;
    _timer = Timer.periodic(const Duration(milliseconds: 16), (_) => _tick());
    notifyListeners();
  }

  @override
  void stop() {
    _timer?.cancel();
    _timer = null;
    if (!_running) return;
    _running = false;
    notifyListeners();
  }

  @override
  void reset(CircuitBoard board) {
    stop();
    rebuild(board);
  }

  void _tick() {
    final c = _circuit;
    if (c == null || _disposed) return;
    final now = _clock.elapsedMicroseconds;
    var dtUs = now - _lastTickUs;
    _lastTickUs = now;
    if (dtUs < 0) dtUs = 0;
    if (dtUs > 50000) dtUs = 50000; // don't burst after a stall

    _carryNs += dtUs * 1e-6 * speed * 1e9;
    final advance = _carryNs.floor();
    _carryNs -= advance;

    try {
      final target = c.timeNs + advance;
      // Cap work per frame so an extremely fast clock cannot freeze the UI;
      // the simulation then simply runs slower than requested.
      final reached = c.advanceTo(target, maxInstants: 20000);
      if (reached < target) _carryNs = 0;
    } on OscillationError catch (e) {
      _engineError = e.message;
      stop();
    }
    _publish();
  }

  /// Advance the circuit by [ns] nanoseconds immediately (used by tests and
  /// by anything that needs deterministic time rather than the real-time
  /// timer).
  void advanceNs(int ns) {
    final c = _circuit;
    if (c == null || ns <= 0) return;
    try {
      c.advanceTo(c.timeNs + ns);
    } on OscillationError catch (e) {
      _engineError = e.message;
      stop();
    }
    _publish();
  }

  /// Process one timestamp's worth of events (single-step while paused).
  @override
  bool get supportsStepping => true;

  @override
  void stepOnce() {
    final c = _circuit;
    if (c == null) return;
    try {
      c.stepToNextEvent();
    } on OscillationError catch (e) {
      _engineError = e.message;
    }
    _publish();
  }

  void _publish() {
    if (_disposed) return;
    final c = _circuit;
    _snapshot = c == null
        ? null
        : SimulationSnapshot(c.timeNs * 1e-9, const <double>[], const {});
    notifyListeners();
  }

  /// Apply zero-time consequences of an edit (e.g. a toggled input).
  void _flush() {
    final c = _circuit;
    if (c == null) return;
    try {
      c.advanceTo(c.timeNs);
    } on OscillationError catch (e) {
      _engineError = e.message;
      stop();
    }
    _publish();
  }

  // ---- live edits ---------------------------------------------------------
  @override
  String? liveParamKey(String engineType) => switch (engineType) {
    'dgToggle' || 'dgInput4' => 'value',
    'dgClock' => 'frequencyHz',
    _ => null,
  };

  @override
  void setValue(String label, String engineType, double v, CircuitBoard board) {
    final c = _circuit;
    if (c == null) return;
    DigitalElement? target;
    for (final e in c.elements) {
      if (e.label == label) {
        target = e;
        break;
      }
    }
    if (target is InputElement) {
      (target as InputElement).setValue(v.round());
      _flush();
    } else if (target is ClockElement) {
      target.setFrequency(v);
      _publish();
    } else {
      rebuild(board);
    }
  }

  // ---- floating on-canvas buttons ----------------------------------------
  int _valueOf(PlacedComponent c) {
    final v = c.params['value'];
    return v is num ? v.round() : 0;
  }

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

  // ---- readouts -------------------------------------------------------------
  /// Logic value on [pin]'s net, or null if the pin is unconnected or the
  /// circuit is not built.
  Logic? pinLogic(PinRef pin) {
    final net = _net?.pinNet[pin];
    final c = _circuit;
    if (net == null || c == null) return null;
    return c.netValue(net);
  }

  @override
  List<int>? pinLevelsFor(PlacedComponent component) =>
      _circuit == null ? null : pinLevels(component);

  /// Per-pin levels for symbol drawing: 0, 1, 2 (X), 3 (Z), -1 (none).
  List<int> pinLevels(PlacedComponent component) => [
    for (var i = 0; i < component.def.pins.length; i++)
      switch (pinLogic(PinRef(component.id, i))) {
        Logic.zero => 0,
        Logic.one => 1,
        Logic.x => 2,
        Logic.z => 3,
        null => -1,
      },
  ];

  @override
  Color? logicColorAtPin(PinRef pin) {
    final v = pinLogic(pin);
    return v == null ? null : colorOf(v);
  }

  @override
  String? stateText(PlacedComponent component) {
    if (_circuit == null) return null;
    final names = digitalPinNames(component);
    final parts = <String>[];
    for (var i = 0; i < names.length && i < component.def.pins.length; i++) {
      final v = pinLogic(PinRef(component.id, i));
      parts.add('${names[i]}=${v == null ? '-' : v.symbol}');
    }
    if (parts.length > 8) return '${parts.take(8).join('  ')} ...';
    return parts.join('  ');
  }

  @override
  double? voltageAtPin(PinRef pin) => null;
  @override
  double? currentThroughWire(String wireId) => null;
  @override
  double? currentThroughComponent(PlacedComponent component) => null;
  @override
  double? voltageAcrossComponent(PlacedComponent component) => null;

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
