import 'dart:async';

import '../circuit_model.dart';
import '../circuit_serializer.dart';
import '../sim_display_options.dart';
import '../sim_view.dart';

/// Rounds to 4 significant digits and drops NaN / infinity, so the summary
/// stays small and always valid JSON.
double? _r(double? v) {
  if (v == null || !v.isFinite) return null;
  if (v == 0) return 0;
  return double.parse(v.toStringAsPrecision(4));
}

/// The active circuit as VoltSim JSON, for the assistant. Uses the app's own
/// serializer, so what the model sees is exactly what the loader accepts.
Map<String, dynamic> circuitContext(
  CircuitBoard board, {
  required bool digital,
  bool mixed = false,
}) =>
    circuitToJson(
      board,
      simulator: mixed
          ? kSimulatorMixed
          : (digital ? kSimulatorDigital : kSimulatorAnalog),
      includeNotes: false,
    );

/// A compact, read-only summary of the engine's current results. VoltSim stays
/// the authority on the physics: the assistant only reads these numbers.
///
/// Analog: node voltages per net, plus current through / voltage across every
/// engine component. Digital: the logic state text of each part. Empty values
/// are omitted (e.g. when the simulation has not run yet).
Map<String, dynamic> buildSimulationState(CircuitBoard board, SimView sim) {
  final blown = <String>[
    for (final c in board.components.values)
      if (c.params['blown'] == true) c.label,
  ];

  final components = <Map<String, dynamic>>[];
  for (final c in board.components.values) {
    if (components.length >= 80) break;
    if (c.def.isGround || c.def.engineType == null) continue;
    final entry = <String, dynamic>{'label': c.label, 'type': c.def.type};
    if (sim.isLogicPart(c)) {
      final text = sim.stateText(c);
      if (text == null) continue;
      entry['state'] = text;
    } else {
      final i = _r(sim.currentThroughComponent(c));
      final v = _r(sim.voltageAcrossComponent(c));
      if (i == null && v == null) continue;
      if (i != null) entry['current_A'] = i;
      final w = _r(sim.powerOfComponent(c));
      if (w != null) entry['power_W'] = w;
      if (v != null) entry['voltage_pin0_minus_pin1_V'] = v;
    }
    components.add(entry);
  }

  return <String, dynamic>{
    'simulator': sim.isMixed ? 'mixed' : (sim.isDigital ? 'digital' : 'analog'),
    'component_limits_enabled': SimDisplayOptions.instance.partLimits,
    'running': sim.running,
    'sim_time_s': _r(sim.snapshot?.simTime),
    if (sim.errors.isNotEmpty) 'netlist_errors': sim.errors.take(10).toList(),
    if (sim.engineError != null) 'engine_error': sim.engineError,
    if (blown.isNotEmpty) 'destroyed_components': blown,
    'has_results': sim.snapshot != null,
    'components': components,
  };
}

/// Waits (up to [timeout]) for the engine to accept or reject a freshly
/// loaded circuit. Returns an error message, or null when it loaded cleanly.
///
/// [isReady] reports "loaded without problems" for the backend in use.
Future<String?> awaitEngineVerdict(
  SimView sim, {
  required bool Function() isReady,
  Duration timeout = const Duration(seconds: 4),
}) {
  final done = Completer<String?>();
  String? verdict() {
    if (sim.errors.isNotEmpty) return sim.errors.first;
    if (sim.engineError != null) return sim.engineError;
    return null;
  }

  void check() {
    if (done.isCompleted) return;
    final problem = verdict();
    if (problem != null) {
      done.complete(problem);
    } else if (isReady()) {
      done.complete(null);
    }
  }

  void listener() => check();
  sim.addListener(listener);
  final timer = Timer(timeout, () {
    if (!done.isCompleted) done.complete(verdict());
  });
  // The first rebuild is debounced, so nothing may have happened yet.
  scheduleMicrotask(check);
  return done.future.whenComplete(() {
    timer.cancel();
    sim.removeListener(listener);
  });
}
