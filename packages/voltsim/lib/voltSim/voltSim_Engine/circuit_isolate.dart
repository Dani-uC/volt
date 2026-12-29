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
// UI just drops. So the worker runs several internal steps per output tick
// and posts one snapshot per tick. Two pacing modes exist:
//   * paced (timeScale != null): steps are driven by the wall clock so the
//     simulation advances `timeScale` simulated seconds per real second,
//     with a compute budget per tick and ~32 waveform samples streamed per
//     frame for a smooth scope;
//   * legacy (timeScale == null): a fixed `stepsPerFrame` per tick.

import 'dart:async';
import 'dart:isolate';
import '../../digitalSim/engine/digital_elements.dart'
    show InputElement, ClockElement;
import 'mna_solver.dart';
import 'component.dart';
import 'mixed_signal.dart';
import '../../digitalSim/engine/logic.dart' show Logic;
import 'live_base.dart';
import 'live_opamp.dart';
import 'live_electromech.dart';
import 'live_analog.dart';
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

/// Expected external terminal count for every engine factory key.
/// Kept public so palette and integration tests can verify mappings.
const Map<String, int> engineTerminalCounts = {
  'resistor': 2,
  'variableResistor': 2,
  'ntc': 2,
  'ptc': 2,
  'ldr': 2,
  'varistor': 2,
  'crystal': 2,
  'currentSource': 2,
  'voltageSource': 2,
  'acVoltageSource': 2,
  'acCurrentSource': 2,
  'pulseVoltageSource': 2,
  'pulseCurrentSource': 2,
  'squareWaveVoltageSource': 2,
  'pwmVoltageSource': 2,
  'squareWaveCurrentSource': 2,
  'triangleWaveSource': 2,
  'sawtoothWaveSource': 2,
  'sinusoidalVoltageSource': 2,
  'sinusoidalCurrentSource': 2,
  'capacitor': 2,
  'inductor': 2,
  'diode': 2,
  'led': 2,
  'zener': 2,
  'schottky': 2,
  'photodiode': 2,
  'tvs': 2,
  'tunnel': 2,
  'diac': 2,
  'triac': 3,
  'vcvs': 4,
  'vccs': 4,
  'cccs': 2,
  'ccvs': 2,
  'bjt': 3,
  'mosfet': 3,
  'jfet': 3,
  'igbt': 3,
  'phototransistor': 3,
  'depletionMosfet': 3,
  'enhancementMosfet': 3,
  'potentiometer': 3,
  'idealOpAmp': 3,
  'nonIdealOpAmp': 3,
  'lm741': 3,
  'lm358': 3,
  'tl081': 3,
  'railToRailOpAmp': 3,
  'comparator': 3,
  'schmittTrigger': 3,
  'poweredOpAmp': 5,
  'coupledInductors': 4,
  'transformer': 4,
  'relay': 4,
  'spdtSwitch': 3,
  'analogSwitch': 3,
  'voltageControlledSwitch': 3,
  'currentControlledSwitch': 3,
  'dpdtSwitch': 6,
  'timer555': 6,
  'voltageRegulator': 3,
  'adjustableVoltageRegulator': 3,
  'differentialAmplifier': 3,
  'instrumentationAmplifier': 3,
  'currentMirror': 3,
  'activeLowPassFilter': 3,
  'activeHighPassFilter': 3,
  'bandPassFilter': 3,
  'bandStopFilter': 3,
  'integrator': 3,
  'differentiator': 3,
  'sampleAndHold': 3,
  'phaseLockedLoop': 4,
  'voltageReference': 2,
  'oscillator': 2,
  'rectifier': 2,
  'clipper': 2,
  'clamper': 2,
  'peakDetector': 2,
  'chargePump': 2,
  'electromagneticCoil': 2,
  'solenoid': 2,
  'dcMotor': 2,
  'acMotor': 2,
  'generator': 2,
  'magneticCore': 2,
  'saturableReactor': 2,
  'electromagneticActuator': 2,
  'spstSwitch': 2,
  'fuse': 2,
  'circuitBreaker': 2,
  'battery': 2,
  'photovoltaic': 2,
  'electrochemicalCell': 2,
};

class LoadCircuitCmd implements EngineCommand {
  final int requestId;
  final int nodeCount;
  final List<ComponentSpec> components;
  final double dt; // internal integration timestep, seconds
  /// Preserve stored energy for ordinary topology rebuilds, not explicit reset.
  final bool preserveTransientState;

  /// Split a step where the integration error would be too large.
  final bool adaptiveTimestep;

  /// Digital half of a mixed-signal circuit (null for a purely analog one).
  final MixedSetup? mixed;
  LoadCircuitCmd(
    this.nodeCount,
    this.components, {
    this.dt = 1e-5,
    this.requestId = 0,
    this.preserveTransientState = true,
    this.adaptiveTimestep = false,
    this.mixed,
  });
}

/// Live-adjust one component's value (e.g. a potentiometer drag).
/// Field name matches the ComponentSpec params key you'd use when
/// building that component ('ohms', 'volts', 'amps', 'gain', 'gm').
class SetValueCmd implements EngineCommand {
  final String label;
  final double value;
  SetValueCmd(this.label, this.value);
}

/// Text typed into a microcontroller's serial monitor.
class McuSerialInCmd implements EngineCommand {
  final String label;
  final String text;
  McuSerialInCmd(this.label, this.text);
}

class StartCmd implements EngineCommand {
  /// Legacy fixed-work mode: how many internal steps to run per output tick.
  /// Used only when [timeScale] is null (kept for deterministic tests).
  final int stepsPerFrame;

  /// Wall-clock paced mode. When non-null the worker advances simulated time
  /// at `timeScale` simulated seconds per real second (1.0 = real time,
  /// 0.1 = ten times slower, 10 = ten times faster). Each output tick it
  /// runs exactly as many steps as are "due" on the wall clock, bounded by
  /// a compute budget so the isolate degrades gracefully (the achieved speed
  /// is reported back in every snapshot) instead of falling ever further
  /// behind. Intermediate waveform samples are streamed with each snapshot so
  /// the scope stays smooth at any speed.
  final double? timeScale;

  StartCmd({this.stepsPerFrame = 50, this.timeScale});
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

/// One intermediate waveform sample captured between two UI frames.
/// [currents] is aligned with [SimulationSnapshot.sampleLabels].
class ScopeSample {
  final double t;
  final List<double> nodeVoltages;
  final List<double> currents;

  const ScopeSample(this.t, this.nodeVoltages, this.currents);
}

class SimulationSnapshot implements EngineEvent {
  final double simTime;
  final List<double> nodeVoltages;
  final Map<String, double> componentCurrents;
  final Map<String, ComponentCurrent> terminalCurrents;

  /// Time-averaged current of every element over the frame (empty when no
  /// step ran). PWM-driven parts should be displayed from this.
  final Map<String, double> averageCurrents;

  /// Real rotor speed (rad/s, signed) of every DC motor, keyed by label.
  /// Positive = rotating in the direction of positive pin0 -> pin1 voltage.
  final Map<String, double> motorSpeeds;

  /// Waveform samples recorded since the previous snapshot (paced mode only).
  final List<ScopeSample> samples;

  /// Component labels, in the order used by [ScopeSample.currents].
  final List<String> sampleLabels;

  /// Achieved simulation speed (simulated s / real s) and solver throughput,
  /// measured over a short sliding window. Zero until the first measurement.
  final double achievedSpeed;
  final double stepsPerSecond;

  /// Logic-analyzer events since the previous snapshot (mixed circuits).
  final List<DigitalEvent> digitalEvents;

  /// Current level of every digital net (mixed circuits), else empty.
  final List<Logic> digitalValues;

  /// Serial output and errors of microcontrollers since the last snapshot.
  final List<McuOutput> mcuOutput;

  /// Character LCD screens that changed (label -> text), else empty.
  final Map<String, String> displays;

  SimulationSnapshot(
    this.simTime,
    this.nodeVoltages,
    this.componentCurrents, {
    this.terminalCurrents = const {},
    this.averageCurrents = const {},
    this.motorSpeeds = const {},
    this.samples = const [],
    this.sampleLabels = const [],
    this.achievedSpeed = 0.0,
    this.stepsPerSecond = 0.0,
    this.digitalEvents = const [],
    this.digitalValues = const [],
    this.mcuOutput = const [],
    this.displays = const {},
  });
}

class EngineErrorEvent implements EngineEvent {
  final String message;
  EngineErrorEvent(this.message);
}

class EngineStoppedEvent implements EngineEvent {}

/// Result of one LoadCircuitCmd. A failed load does not replace the worker's
/// previous valid circuit, but callers must not resume that old circuit as if
/// the requested replacement had succeeded.
class CircuitLoadResultEvent implements EngineEvent {
  final int requestId;
  final bool succeeded;
  final String? error;
  const CircuitLoadResultEvent(this.requestId, this.succeeded, {this.error});
}

// =====================================================================
// Worker side -- everything below this line runs INSIDE the isolate.
// =====================================================================

class _TransientElementState {
  final double? capacitorVoltage;
  final double? capacitorCurrent;
  final double? inductorCurrent;

  const _TransientElementState.capacitor({
    required double voltage,
    required double current,
  }) : capacitorVoltage = voltage,
       capacitorCurrent = current,
       inductorCurrent = null;

  const _TransientElementState.inductor({required double current})
    : capacitorVoltage = null,
      capacitorCurrent = null,
      inductorCurrent = current;
}

class _EngineState {
  Circuit? circuit;
  MixedSignalHost? mixed;
  final Map<String, Element> byLabel = {};
  double dt = 1e-5;
  double simTime = 0.0;
  Timer? loopTimer;
  bool running = false;

  // ---- Wall-clock pacing (paced mode) ----
  final Stopwatch clock = Stopwatch()..start();
  double timeScale = 1.0;

  /// Wall time (us) and simulated time that the "due steps" calculation is
  /// measured from. Re-based on start and whenever the worker falls behind.
  int paceWallUs = 0;
  double paceSimTime = 0.0;

  /// Record one waveform sample every [sampleEvery] steps.
  int sampleEvery = 1;
  int stepCounter = 0;

  /// Labels/elements in a stable order for sample extraction.
  List<String> labelOrder = const [];

  /// Running sum of every element's current over the steps since the last
  /// snapshot: the true time average (used for LED glow and other displays
  /// that must not flicker with PWM).
  List<double> avgSum = <double>[];
  int avgCount = 0;
  List<Element> elementOrder = const [];

  // ---- Achieved-speed measurement window ----
  int meterWallUs = 0;
  double meterSimTime = 0.0;
  int meterSteps = 0;
  double achievedSpeed = 0.0;
  double stepsPerSecond = 0.0;
}

/// Worker timing constants for paced mode.
// Ticks run at ~120 Hz (twice per 60 Hz UI frame) in small batches, so the
// UI always has a fresh snapshot for each frame instead of alternating
// between 0 and 2 snapshots when a timer fires a little late.
const int _frameIntervalUs = 8000;
const int _frameComputeBudgetUs = 6000; // max solver time per tick
const int _targetSamplesPerFrame = 64; // waveform buckets per tick
const int _meterWindowUs = 400000; // speed readout smoothing window

/// An optional model parameter: 0 (off) when absent, never negative.
double _extra(ComponentSpec spec, String name) {
  if (!spec.params.containsKey(name)) return 0;
  _requireFiniteParameter(spec, name);
  final value = (spec.params[name]! as num).toDouble();
  if (value < 0) {
    throw ArgumentError('${spec.type} (${spec.label}) requires a non-negative parameter "$name".');
  }
  return value;
}

double _temperature(ComponentSpec spec) {
  final t = _extra(spec, 'temperatureK');
  return t > 0 ? t : kNominalTemperature;
}

Diode _junctionDiode(ComponentSpec spec, double isDefault, double nDefault) {
  final p = spec.params;
  return Diode(
    spec.nodes[0],
    spec.nodes[1],
    Is: (p['Is'] ?? isDefault).toDouble(),
    n: (p['n'] ?? nDefault).toDouble(),
    rs: _extra(spec, 'rs'),
    cj0: _extra(spec, 'cj0'),
    tt: _extra(spec, 'tt'),
    bv: _extra(spec, 'bv'),
    temperature: _temperature(spec),
  );
}

void _validateNodeCount(ComponentSpec spec, int expected) {
  if (spec.nodes.length != expected) {
    throw ArgumentError(
      '${spec.type} (${spec.label}) requires '
      '$expected nodes, but received ${spec.nodes.length}.',
    );
  }
}

void _requireFiniteParameter(ComponentSpec spec, String parameter) {
  final value = spec.params[parameter];

  if (value is! num || !value.isFinite) {
    throw ArgumentError(
      '${spec.type} (${spec.label}) requires a finite numeric '
      'parameter "$parameter".',
    );
  }
}

void _requirePositiveParameter(ComponentSpec spec, String parameter) {
  _requireFiniteParameter(spec, parameter);

  final value = spec.params[parameter] as num;

  if (value <= 0) {
    throw ArgumentError(
      '${spec.type} (${spec.label}) requires a positive '
      'parameter "$parameter".',
    );
  }
}

bool _readBooleanFlag(ComponentSpec spec, String parameter) {
  final value = spec.params[parameter];
  if (value == null) return false;
  if (value is bool) return value;
  if (value is num && value.isFinite && (value == 0 || value == 1)) {
    return value == 1;
  }
  throw ArgumentError(
    '${spec.type} (${spec.label}) requires "$parameter" '
    'to be a boolean or numeric 0/1.',
  );
}

int _readIntegerParameter(ComponentSpec spec, String parameter) {
  final value = spec.params[parameter] ?? 0;

  if (value is! num || !value.isFinite || value % 1 != 0) {
    throw ArgumentError(
      '${spec.type} (${spec.label}) requires "$parameter" '
      'to be a finite integer.',
    );
  }

  return value.toInt();
}

double _modelNumber(ComponentSpec spec, String key, double fallback) {
  final raw = spec.params[key];
  final value = raw == null ? fallback : (raw as num).toDouble();
  if (!value.isFinite) throw ArgumentError('$key must be finite.');
  return value;
}

bool _modelFlag(ComponentSpec spec, String key, {bool fallback = false}) {
  final value = spec.params[key];
  if (value == null) return fallback;
  if (value is! bool) throw ArgumentError('$key must be a boolean.');
  return value;
}

NetworkElement _network(
  Circuit circuit,
  List<int> nodes,
  String model,
  List<NetworkBranch> branches, {
  List<NetworkInjection> injections = const [],
}) {
  final element = NetworkElement(
    nodes: List<int>.unmodifiable(nodes),
    branches: List<NetworkBranch>.unmodifiable(branches),
    injections: List<NetworkInjection>.unmodifiable(injections),
    model: model,
  );
  circuit.add(element);
  return element;
}

/// Tries every live-model builder; null when [type] has no live model.
Element? _buildLiveElement(
  Circuit c,
  String type,
  List<int> n,
  Map<String, dynamic> p,
) {
  final opAmp = buildLiveOpAmp(c, type, n, p);
  if (opAmp != null) return opAmp;
  final em = buildLiveElectromech(c, type, n, p);
  if (em != null) return em;
  return buildLiveAnalog(c, type, n, p);
}

Element _buildElement(
  Circuit c,
  ComponentSpec spec,
  Map<String, Element> byLabel,
) {
  final n = spec.nodes;
  final p = spec.params;
  final expectedNodes = engineTerminalCounts[spec.type];

  // 555s saved before the discharge pin was added have five terminals.
  if (expectedNodes != null && !(spec.type == 'timer555' && n.length == 5)) {
    _validateNodeCount(spec, expectedNodes);
  }

  // Live (stateful, SPICE-style) models take priority over the legacy
  // static equivalents below.
  final live = _buildLiveElement(c, spec.type, n, p);
  if (live != null) return live;

  switch (spec.type) {
    case 'resistor':
      _requirePositiveParameter(spec, 'ohms');
      return c.addResistor(n[0], n[1], p['ohms']!.toDouble());
    case 'potentiometer':
      _requirePositiveParameter(spec, 'ohms');
      _requireFiniteParameter(spec, 'position');

      return c.addPotentiometer(
        n[0],
        n[1],
        n[2],
        p['ohms']!.toDouble(),
        p['position']!.toDouble(),
      );
    case 'variableResistor':
      _requirePositiveParameter(spec, 'maxOhms');
      _requireFiniteParameter(spec, 'position');
      return c.addVariableResistor(
        n[0],
        n[1],
        p['maxOhms']!.toDouble(),
        p['position']!.toDouble(),
      );
    case 'ntc':
      _requirePositiveParameter(spec, 'r0');
      _requirePositiveParameter(spec, 'beta');
      _requirePositiveParameter(spec, 'temperatureK');
      return c.addNTCThermistor(
        n[0],
        n[1],
        p['r0']!.toDouble(),
        p['beta']!.toDouble(),
        p['temperatureK']!.toDouble(),
        referenceTemperature: (p['referenceTemperatureK'] ?? 298.15).toDouble(),
      );
    case 'ptc':
      _requirePositiveParameter(spec, 'r0');
      _requirePositiveParameter(spec, 'alpha');
      _requirePositiveParameter(spec, 'temperatureK');
      return c.addPTCThermistor(
        n[0],
        n[1],
        p['r0']!.toDouble(),
        p['alpha']!.toDouble(),
        p['temperatureK']!.toDouble(),
        referenceTemperature: (p['referenceTemperatureK'] ?? 298.15).toDouble(),
      );
    case 'ldr':
      _requirePositiveParameter(spec, 'referenceOhms');
      _requirePositiveParameter(spec, 'lux');
      if (p.containsKey('referenceLux')) {
        _requirePositiveParameter(spec, 'referenceLux');
      }
      if (p.containsKey('gamma')) _requirePositiveParameter(spec, 'gamma');
      return c.addPhotoresistor(
        n[0],
        n[1],
        p['referenceOhms']!.toDouble(),
        p['lux']!.toDouble(),
        referenceLux: (p['referenceLux'] ?? 10.0).toDouble(),
        gamma: (p['gamma'] ?? 0.7).toDouble(),
      );
    case 'varistor':
      return c.addVaristor(
        n[0],
        n[1],
        referenceVoltage: (p['referenceVoltage'] ?? 100.0).toDouble(),
        referenceCurrent: (p['referenceCurrent'] ?? 1e-3).toDouble(),
        alpha: (p['alpha'] ?? 5.0).toDouble(),
      );
    case 'crystal':
      _requirePositiveParameter(spec, 'motionalResistance');
      _requirePositiveParameter(spec, 'motionalInductance');
      _requirePositiveParameter(spec, 'motionalCapacitance');
      return c.addCrystalResonator(
        n[0],
        n[1],
        motionalResistance: p['motionalResistance']!.toDouble(),
        motionalInductance: p['motionalInductance']!.toDouble(),
        motionalCapacitance: p['motionalCapacitance']!.toDouble(),
        shuntCapacitance: (p['shuntCapacitance'] ?? 1e-12).toDouble(),
      );
    case 'coupledInductors':
      _requirePositiveParameter(spec, 'l1');
      _requirePositiveParameter(spec, 'l2');
      _requireFiniteParameter(spec, 'coupling');
      return c.addCoupledInductors(
        n[0],
        n[1],
        n[2],
        n[3],
        p['l1']!.toDouble(),
        p['l2']!.toDouble(),
        p['coupling']!.toDouble(),
      );
    case 'transformer':
      _requirePositiveParameter(spec, 'turnsRatio');
      return c.addTransformer(
        n[0],
        n[1],
        n[2],
        n[3],
        p['turnsRatio']!.toDouble(),
      );
    case 'currentSource':
      _requireFiniteParameter(spec, 'amps');
      return c.addCurrentSource(n[0], n[1], p['amps']!.toDouble());
    case 'voltageSource':
      _requireFiniteParameter(spec, 'volts');
      return c.addVoltageSource(n[0], n[1], p['volts']!.toDouble());
    case 'acVoltageSource':
      _requireFiniteParameter(spec, 'rmsVolts');
      _requirePositiveParameter(spec, 'frequencyHz');
      return c.addACVoltageSource(
        n[0],
        n[1],
        p['rmsVolts']!.toDouble(),
        p['frequencyHz']!.toDouble(),
        phaseRadians: (p['phaseRadians'] ?? 0.0).toDouble(),
        offset: (p['offset'] ?? 0.0).toDouble(),
      );
    case 'acCurrentSource':
      _requireFiniteParameter(spec, 'rmsAmps');
      _requirePositiveParameter(spec, 'frequencyHz');
      return c.addACCurrentSource(
        n[0],
        n[1],
        p['rmsAmps']!.toDouble(),
        p['frequencyHz']!.toDouble(),
        phaseRadians: (p['phaseRadians'] ?? 0.0).toDouble(),
        offset: (p['offset'] ?? 0.0).toDouble(),
      );
    case 'sinusoidalVoltageSource':
      _requireFiniteParameter(spec, 'amplitude');
      _requirePositiveParameter(spec, 'frequencyHz');
      return c.addSinusoidalVoltageSource(
        n[0],
        n[1],
        p['amplitude']!.toDouble(),
        p['frequencyHz']!.toDouble(),
        phaseRadians: (p['phaseRadians'] ?? 0.0).toDouble(),
        offset: (p['offset'] ?? 0.0).toDouble(),
      );
    case 'sinusoidalCurrentSource':
      _requireFiniteParameter(spec, 'amplitude');
      _requirePositiveParameter(spec, 'frequencyHz');
      return c.addSinusoidalCurrentSource(
        n[0],
        n[1],
        p['amplitude']!.toDouble(),
        p['frequencyHz']!.toDouble(),
        phaseRadians: (p['phaseRadians'] ?? 0.0).toDouble(),
        offset: (p['offset'] ?? 0.0).toDouble(),
      );
    case 'pulseVoltageSource':
      _requireFiniteParameter(spec, 'low');
      _requireFiniteParameter(spec, 'high');
      _requirePositiveParameter(spec, 'period');
      _requirePositiveParameter(spec, 'pulseWidth');
      return c.addPulseVoltageSource(
        n[0],
        n[1],
        low: p['low']!.toDouble(),
        high: p['high']!.toDouble(),
        period: p['period']!.toDouble(),
        pulseWidth: p['pulseWidth']!.toDouble(),
        delay: (p['delay'] ?? 0.0).toDouble(),
        riseTime: (p['riseTime'] ?? 0.0).toDouble(),
        fallTime: (p['fallTime'] ?? 0.0).toDouble(),
      );
    case 'pulseCurrentSource':
      _requireFiniteParameter(spec, 'low');
      _requireFiniteParameter(spec, 'high');
      _requirePositiveParameter(spec, 'period');
      _requirePositiveParameter(spec, 'pulseWidth');
      return c.addPulseCurrentSource(
        n[0],
        n[1],
        low: p['low']!.toDouble(),
        high: p['high']!.toDouble(),
        period: p['period']!.toDouble(),
        pulseWidth: p['pulseWidth']!.toDouble(),
        delay: (p['delay'] ?? 0.0).toDouble(),
        riseTime: (p['riseTime'] ?? 0.0).toDouble(),
        fallTime: (p['fallTime'] ?? 0.0).toDouble(),
      );
    case 'pwmVoltageSource':
      _requireFiniteParameter(spec, 'amplitude');
      _requirePositiveParameter(spec, 'frequencyHz');
      _requireFiniteParameter(spec, 'dutyPercent');
      {
        final period = 1.0 / p['frequencyHz']!.toDouble();
        final duty = (p['dutyPercent']!.toDouble() / 100.0).clamp(0.001, 0.999);
        return c.addPulseVoltageSource(
          n[0],
          n[1],
          low: 0.0,
          high: p['amplitude']!.toDouble(),
          period: period,
          pulseWidth: period * duty,
        );
      }
    case 'squareWaveVoltageSource':
      _requireFiniteParameter(spec, 'amplitude');
      _requirePositiveParameter(spec, 'frequencyHz');
      return c.addSquareWaveVoltageSource(
        n[0],
        n[1],
        p['amplitude']!.toDouble(),
        p['frequencyHz']!.toDouble(),
        offset: (p['offset'] ?? 0.0).toDouble(),
        dutyCycle: (p['dutyCycle'] ?? 0.5).toDouble(),
        phaseRadians: (p['phaseRadians'] ?? 0.0).toDouble(),
      );
    case 'squareWaveCurrentSource':
      _requireFiniteParameter(spec, 'amplitude');
      _requirePositiveParameter(spec, 'frequencyHz');
      return c.addSquareWaveCurrentSource(
        n[0],
        n[1],
        p['amplitude']!.toDouble(),
        p['frequencyHz']!.toDouble(),
        offset: (p['offset'] ?? 0.0).toDouble(),
        dutyCycle: (p['dutyCycle'] ?? 0.5).toDouble(),
        phaseRadians: (p['phaseRadians'] ?? 0.0).toDouble(),
      );
    case 'triangleWaveSource':
      _requireFiniteParameter(spec, 'amplitude');
      _requirePositiveParameter(spec, 'frequencyHz');
      return c.addTriangleWaveSource(
        n[0],
        n[1],
        p['amplitude']!.toDouble(),
        p['frequencyHz']!.toDouble(),
        offset: (p['offset'] ?? 0.0).toDouble(),
        phaseRadians: (p['phaseRadians'] ?? 0.0).toDouble(),
      );
    case 'sawtoothWaveSource':
      _requireFiniteParameter(spec, 'amplitude');
      _requirePositiveParameter(spec, 'frequencyHz');
      return c.addSawtoothWaveSource(
        n[0],
        n[1],
        p['amplitude']!.toDouble(),
        p['frequencyHz']!.toDouble(),
        offset: (p['offset'] ?? 0.0).toDouble(),
        phaseRadians: (p['phaseRadians'] ?? 0.0).toDouble(),
      );
    case 'vcvs':
      _requireFiniteParameter(spec, 'gain');
      return c.addVCVS(n[0], n[1], n[2], n[3], p['gain']!.toDouble());

    case 'vccs':
      _requireFiniteParameter(spec, 'gm');
      return c.addVCCS(n[0], n[1], n[2], n[3], p['gm']!.toDouble());

    case 'cccs':
      _requireFiniteParameter(spec, 'gain');

      final control = byLabel[p['controlLabel']];
      if (control == null) {
        throw Exception(
          'CCCS control component not found: ${p['controlLabel']}',
        );
      }

      return c.addCCCS(n[0], n[1], p['gain']!.toDouble(), control);

    case 'ccvs':
      _requireFiniteParameter(spec, 'transresistance');

      final control = byLabel[p['controlLabel']];
      if (control == null) {
        throw Exception(
          'CCVS control component not found: ${p['controlLabel']}',
        );
      }

      return c.addCCVS(n[0], n[1], p['transresistance']!.toDouble(), control);

    case 'idealOpAmp':
      _validateNodeCount(spec, 3);
      for (final key in [
        'openLoopGain',
        'inputResistance',
        'outputResistance',
      ]) {
        if (p.containsKey(key)) _requirePositiveParameter(spec, key);
      }
      for (final key in ['outputLow', 'outputHigh', 'offsetVoltage']) {
        if (p.containsKey(key)) _requireFiniteParameter(spec, key);
      }
      return c.addIdealOpAmp(
        n[0],
        n[1],
        n[2],
        openLoopGain: (p['openLoopGain'] ?? 1e6).toDouble(),
        inputResistance: (p['inputResistance'] ?? 1e12).toDouble(),
        outputResistance: (p['outputResistance'] ?? 1e-3).toDouble(),
        outputLow: (p['outputLow'] ?? -15.0).toDouble(),
        outputHigh: (p['outputHigh'] ?? 15.0).toDouble(),
        offsetVoltage: (p['offsetVoltage'] ?? 0.0).toDouble(),
      );
    case 'nonIdealOpAmp':
      _validateNodeCount(spec, 3);
      for (final key in [
        'openLoopGain',
        'inputResistance',
        'outputResistance',
      ]) {
        if (p.containsKey(key)) _requirePositiveParameter(spec, key);
      }
      for (final key in ['outputLow', 'outputHigh', 'offsetVoltage']) {
        if (p.containsKey(key)) _requireFiniteParameter(spec, key);
      }
      return c.addNonIdealOpAmp(
        n[0],
        n[1],
        n[2],
        openLoopGain: (p['openLoopGain'] ?? 100000.0).toDouble(),
        inputResistance: (p['inputResistance'] ?? 2e6).toDouble(),
        outputResistance: (p['outputResistance'] ?? 75.0).toDouble(),
        outputLow: (p['outputLow'] ?? -12.0).toDouble(),
        outputHigh: (p['outputHigh'] ?? 12.0).toDouble(),
        offsetVoltage: (p['offsetVoltage'] ?? 0.0).toDouble(),
      );
    case 'lm741':
      _validateNodeCount(spec, 3);
      for (final key in [
        'openLoopGain',
        'inputResistance',
        'outputResistance',
      ]) {
        if (p.containsKey(key)) _requirePositiveParameter(spec, key);
      }
      for (final key in ['outputLow', 'outputHigh', 'offsetVoltage']) {
        if (p.containsKey(key)) _requireFiniteParameter(spec, key);
      }
      return c.addLM741(
        n[0],
        n[1],
        n[2],
        openLoopGain: (p['openLoopGain'] ?? 200000.0).toDouble(),
        inputResistance: (p['inputResistance'] ?? 2e6).toDouble(),
        outputResistance: (p['outputResistance'] ?? 75.0).toDouble(),
        outputLow: (p['outputLow'] ?? -13.0).toDouble(),
        outputHigh: (p['outputHigh'] ?? 13.0).toDouble(),
        offsetVoltage: (p['offsetVoltage'] ?? 0.0).toDouble(),
      );
    case 'lm358':
      _validateNodeCount(spec, 3);
      for (final key in [
        'openLoopGain',
        'inputResistance',
        'outputResistance',
      ]) {
        if (p.containsKey(key)) _requirePositiveParameter(spec, key);
      }
      for (final key in ['outputLow', 'outputHigh', 'offsetVoltage']) {
        if (p.containsKey(key)) _requireFiniteParameter(spec, key);
      }
      return c.addLM358(
        n[0],
        n[1],
        n[2],
        openLoopGain: (p['openLoopGain'] ?? 100000.0).toDouble(),
        inputResistance: (p['inputResistance'] ?? 2e6).toDouble(),
        outputResistance: (p['outputResistance'] ?? 50.0).toDouble(),
        outputLow: (p['outputLow'] ?? 0.0).toDouble(),
        outputHigh: (p['outputHigh'] ?? 28.0).toDouble(),
        offsetVoltage: (p['offsetVoltage'] ?? 0.0).toDouble(),
      );
    case 'tl081':
      _validateNodeCount(spec, 3);
      for (final key in [
        'openLoopGain',
        'inputResistance',
        'outputResistance',
      ]) {
        if (p.containsKey(key)) _requirePositiveParameter(spec, key);
      }
      for (final key in ['outputLow', 'outputHigh', 'offsetVoltage']) {
        if (p.containsKey(key)) _requireFiniteParameter(spec, key);
      }
      return c.addTL081(
        n[0],
        n[1],
        n[2],
        openLoopGain: (p['openLoopGain'] ?? 200000.0).toDouble(),
        inputResistance: (p['inputResistance'] ?? 1e12).toDouble(),
        outputResistance: (p['outputResistance'] ?? 100.0).toDouble(),
        outputLow: (p['outputLow'] ?? -13.5).toDouble(),
        outputHigh: (p['outputHigh'] ?? 13.5).toDouble(),
        offsetVoltage: (p['offsetVoltage'] ?? 0.0).toDouble(),
      );
    case 'railToRailOpAmp':
      _validateNodeCount(spec, 3);
      for (final key in [
        'openLoopGain',
        'inputResistance',
        'outputResistance',
      ]) {
        if (p.containsKey(key)) _requirePositiveParameter(spec, key);
      }
      for (final key in ['outputLow', 'outputHigh', 'offsetVoltage']) {
        if (p.containsKey(key)) _requireFiniteParameter(spec, key);
      }
      return c.addRailToRailOpAmp(
        n[0],
        n[1],
        n[2],
        openLoopGain: (p['openLoopGain'] ?? 100000.0).toDouble(),
        inputResistance: (p['inputResistance'] ?? 10e6).toDouble(),
        outputResistance: (p['outputResistance'] ?? 20.0).toDouble(),
        outputLow: (p['outputLow'] ?? 0.0).toDouble(),
        outputHigh: (p['outputHigh'] ?? 5.0).toDouble(),
        offsetVoltage: (p['offsetVoltage'] ?? 0.0).toDouble(),
      );
    case 'comparator':
      _validateNodeCount(spec, 3);
      for (final key in [
        'openLoopGain',
        'inputResistance',
        'outputResistance',
      ]) {
        if (p.containsKey(key)) _requirePositiveParameter(spec, key);
      }
      for (final key in ['outputLow', 'outputHigh', 'offsetVoltage']) {
        if (p.containsKey(key)) _requireFiniteParameter(spec, key);
      }
      return c.addGeneralPurposeComparator(
        n[0],
        n[1],
        n[2],
        openLoopGain: (p['openLoopGain'] ?? 1e6).toDouble(),
        inputResistance: (p['inputResistance'] ?? 1e9).toDouble(),
        outputResistance: (p['outputResistance'] ?? 50.0).toDouble(),
        outputLow: (p['outputLow'] ?? 0.0).toDouble(),
        outputHigh: (p['outputHigh'] ?? 5.0).toDouble(),
        offsetVoltage: (p['offsetVoltage'] ?? 0.0).toDouble(),
      );
    case 'schmittTrigger':
      _validateNodeCount(spec, 3);
      for (final key in ['inputResistance', 'outputResistance']) {
        if (p.containsKey(key)) _requirePositiveParameter(spec, key);
      }
      for (final key in [
        'upperThreshold',
        'lowerThreshold',
        'outputLow',
        'outputHigh',
      ]) {
        if (p.containsKey(key)) _requireFiniteParameter(spec, key);
      }

      return c.addSchmittTrigger(
        n[0],
        n[1],
        n[2],
        upperThreshold: (p['upperThreshold'] ?? 0.1).toDouble(),
        lowerThreshold: (p['lowerThreshold'] ?? -0.1).toDouble(),
        inputResistance: (p['inputResistance'] ?? 1e9).toDouble(),
        outputResistance: (p['outputResistance'] ?? 50.0).toDouble(),
        outputLow: (p['outputLow'] ?? 0.0).toDouble(),
        outputHigh: (p['outputHigh'] ?? 5.0).toDouble(),
      );

    case 'capacitor':
      _requirePositiveParameter(spec, 'farads');
      if (p.containsKey('initialVoltage')) {
        _requireFiniteParameter(spec, 'initialVoltage');
      }

      return c.addCapacitor(
        n[0],
        n[1],
        p['farads']!.toDouble(),
        initialVoltage: (p['initialVoltage'] ?? 0.0).toDouble(),
      );
    case 'inductor':
      _requirePositiveParameter(spec, 'henries');
      if (p.containsKey('initialCurrent')) {
        _requireFiniteParameter(spec, 'initialCurrent');
      }

      return c.addInductor(
        n[0],
        n[1],
        p['henries']!.toDouble(),
        initialCurrent: (p['initialCurrent'] ?? 0.0).toDouble(),
      );
    case 'diode':
      if (p.containsKey('Is')) {
        _requirePositiveParameter(spec, 'Is');
      }
      if (p.containsKey('n')) {
        _requirePositiveParameter(spec, 'n');
      }

      final diode = _junctionDiode(spec, 1e-14, 1.0);
      c.add(diode);
      return diode;
    case 'led':
      final colorIndex = _readIntegerParameter(spec, 'colorIndex');

      if (colorIndex < 0 || colorIndex >= LedColor.values.length) {
        throw ArgumentError(
          'Invalid LED color index: $colorIndex. '
          'Expected 0 to ${LedColor.values.length - 1}.',
        );
      }

      return c.addLED(n[0], n[1], color: LedColor.values[colorIndex]);
    case 'zener':
      _requirePositiveParameter(spec, 'breakdownVoltage');

      return c.addZenerDiode(
        n[0],
        n[1],
        breakdownVoltage: p['breakdownVoltage']!.toDouble(),
      );
    case 'schottky':
      if (p.containsKey('Is')) _requirePositiveParameter(spec, 'Is');
      if (p.containsKey('n')) _requirePositiveParameter(spec, 'n');
      final diode = _junctionDiode(spec, 2e-8, 1.05);
      c.add(diode);
      return diode;
    case 'photodiode':
      _requirePositiveParameter(spec, 'Is');
      _requirePositiveParameter(spec, 'n');
      _requireFiniteParameter(spec, 'photocurrent');
      if (p['photocurrent'] < 0)
        throw ArgumentError('Photodiode photocurrent must be non-negative.');
      return c.addPhotodiode(
        n[0],
        n[1],
        Is: p['Is'].toDouble(),
        n: p['n'].toDouble(),
        photocurrent: p['photocurrent'].toDouble(),
      );
    case 'tvs':
      _requirePositiveParameter(spec, 'breakdownVoltage');
      return c.addTVSDiode(
        n[0],
        n[1],
        breakdownVoltage: p['breakdownVoltage'].toDouble(),
      );
    case 'tunnel':
      _requirePositiveParameter(spec, 'peakCurrent');
      _requirePositiveParameter(spec, 'peakVoltage');
      _requirePositiveParameter(spec, 'valleyConductance');
      return c.addTunnelDiode(
        n[0],
        n[1],
        peakCurrent: p['peakCurrent'].toDouble(),
        peakVoltage: p['peakVoltage'].toDouble(),
        valleyConductance: p['valleyConductance'].toDouble(),
      );
    case 'diac':
      _requirePositiveParameter(spec, 'breakoverVoltage');
      return c.addDIAC(
        n[0],
        n[1],
        breakoverVoltage: p['breakoverVoltage'].toDouble(),
      );
    case 'triac':
      _requirePositiveParameter(spec, 'onConductance');
      _requirePositiveParameter(spec, 'offConductance');
      _requirePositiveParameter(spec, 'gateTriggerVoltage');
      return c.addTRIAC(
        n[0],
        n[1],
        n[2],
        onConductance: p['onConductance'].toDouble(),
        offConductance: p['offConductance'].toDouble(),
        gateTriggerVoltage: p['gateTriggerVoltage'].toDouble(),
      );
    case 'bjt':
      if (p.containsKey('Is')) {
        _requirePositiveParameter(spec, 'Is');
      }
      if (p.containsKey('BF')) {
        _requirePositiveParameter(spec, 'BF');
      }
      if (p.containsKey('BR')) {
        _requirePositiveParameter(spec, 'BR');
      }

      return c.addBJT(
        n[0], // Collector
        n[1], // Base
        n[2], // Emitter
        Is: (p['Is'] ?? 1e-14).toDouble(),
        BF: (p['BF'] ?? 100.0).toDouble(),
        BR: (p['BR'] ?? 4.0).toDouble(),
        isPnp: _readBooleanFlag(spec, 'isPnp'),
        vaf: _extra(spec, 'vaf'),
        rb: _extra(spec, 'rb'),
        rc: _extra(spec, 'rc'),
        re: _extra(spec, 're'),
        cje: _extra(spec, 'cje'),
        cjc: _extra(spec, 'cjc'),
        tf: _extra(spec, 'tf'),
        tr: _extra(spec, 'tr'),
        temperature: _temperature(spec),
      );
    case 'mosfet':
      _requirePositiveParameter(spec, 'k');
      _requireFiniteParameter(spec, 'vth');

      if (p.containsKey('lambda')) {
        _requireFiniteParameter(spec, 'lambda');

        if (p['lambda'] < 0) {
          throw ArgumentError(
            'MOSFET (${spec.label}) requires a non-negative '
            'parameter "lambda".',
          );
        }
      }

      return c.addMOSFET(
        n[0],
        n[1],
        n[2],
        k: p['k']!.toDouble(),
        vth: p['vth']!.toDouble(),
        lambda: (p['lambda'] ?? 0.0).toDouble(),
        isPmos: _readBooleanFlag(spec, 'isPmos'),
        cgs: _extra(spec, 'cgs'),
        cgd: _extra(spec, 'cgd'),
        cds: _extra(spec, 'cds'),
        bodyIs: _extra(spec, 'bodyIs'),
        subthresholdSlope: _extra(spec, 'subthresholdSlope'),
        temperature: _temperature(spec),
      );
    case 'jfet':
      _requirePositiveParameter(spec, 'idss');
      _requirePositiveParameter(spec, 'pinchOffVoltage');
      if (p.containsKey('lambda')) _requireFiniteParameter(spec, 'lambda');
      if ((p['lambda'] ?? 0.0) < 0)
        throw ArgumentError('JFET lambda must be non-negative.');
      return c.addJFET(
        n[0],
        n[1],
        n[2],
        idss: p['idss']!.toDouble(),
        pinchOffVoltage: p['pinchOffVoltage']!.toDouble(),
        isPchannel: _readBooleanFlag(spec, 'isPchannel'),
        lambda: (p['lambda'] ?? 0.0).toDouble(),
      );
    case 'igbt':
      _requirePositiveParameter(spec, 'k');
      _requirePositiveParameter(spec, 'vth');
      if (p.containsKey('lambda')) _requireFiniteParameter(spec, 'lambda');
      if ((p['lambda'] ?? 0.0) < 0)
        throw ArgumentError('IGBT lambda must be non-negative.');
      return c.addIGBT(
        n[0],
        n[1],
        n[2],
        k: p['k']!.toDouble(),
        vth: p['vth']!.toDouble(),
        lambda: (p['lambda'] ?? 0.0).toDouble(),
      );
    case 'phototransistor':
      if (p.containsKey('Is')) _requirePositiveParameter(spec, 'Is');
      if (p.containsKey('BF')) _requirePositiveParameter(spec, 'BF');
      if (p.containsKey('BR')) _requirePositiveParameter(spec, 'BR');
      _requireFiniteParameter(spec, 'photocurrent');
      if (p['photocurrent'] < 0)
        throw ArgumentError(
          'Phototransistor photocurrent must be non-negative.',
        );
      return c.addPhototransistor(
        n[0],
        n[1],
        n[2],
        Is: (p['Is'] ?? 1e-14).toDouble(),
        BF: (p['BF'] ?? 100.0).toDouble(),
        BR: (p['BR'] ?? 4.0).toDouble(),
        isPnp: _readBooleanFlag(spec, 'isPnp'),
        photocurrent: p['photocurrent']!.toDouble(),
      );
    case 'depletionMosfet':
      _requirePositiveParameter(spec, 'k');
      _requirePositiveParameter(spec, 'thresholdMagnitude');
      if (p.containsKey('lambda')) _requireFiniteParameter(spec, 'lambda');
      if ((p['lambda'] ?? 0.0) < 0)
        throw ArgumentError('Depletion MOSFET lambda must be non-negative.');
      return c.addDepletionModeMOSFET(
        n[0],
        n[1],
        n[2],
        k: p['k']!.toDouble(),
        thresholdMagnitude: p['thresholdMagnitude']!.toDouble(),
        lambda: (p['lambda'] ?? 0.0).toDouble(),
        isPmos: _readBooleanFlag(spec, 'isPmos'),
      );
    case 'enhancementMosfet':
      _requirePositiveParameter(spec, 'k');
      _requirePositiveParameter(spec, 'thresholdMagnitude');
      if (p.containsKey('lambda')) _requireFiniteParameter(spec, 'lambda');
      if ((p['lambda'] ?? 0.0) < 0)
        throw ArgumentError('Enhancement MOSFET lambda must be non-negative.');
      return c.addEnhancementModeMOSFET(
        n[0],
        n[1],
        n[2],
        k: p['k']!.toDouble(),
        thresholdMagnitude: p['thresholdMagnitude']!.toDouble(),
        lambda: (p['lambda'] ?? 0.0).toDouble(),
        isPmos: _readBooleanFlag(spec, 'isPmos'),
      );
    // Category 7: electromechanical and magnetic equivalents.
    case 'relay':
      final coilR = _modelNumber(spec, 'coilResistance', 120.0);
      final contactR = _modelNumber(spec, 'contactResistance', 0.05);
      final openR = _modelNumber(spec, 'openResistance', 1e12);
      if (coilR <= 0 || contactR <= 0 || openR <= 0)
        throw ArgumentError('Relay resistances must be positive.');
      return _network(c, n, 'relay (static contact state)', [
        NetworkBranch(0, 1, coilR),
        NetworkBranch(2, 3, _modelFlag(spec, 'closed') ? contactR : openR),
      ]);
    case 'electromagneticCoil':
    case 'solenoid':
    case 'electromagneticActuator':
      final windingR = _modelNumber(spec, 'windingResistance', 20.0);
      if (windingR <= 0)
        throw ArgumentError('windingResistance must be positive.');
      return _network(c, n, spec.type, [NetworkBranch(0, 1, windingR)]);
    case 'dcMotor':
      final r = _modelNumber(spec, 'armatureResistance', 2.0);
      final emf = _modelNumber(spec, 'backEmfVolts', 0.0);
      if (r <= 0) throw ArgumentError('armatureResistance must be positive.');
      return _network(
        c,
        n,
        'dc motor (fixed back-EMF equivalent)',
        [NetworkBranch(0, 1, r)],
        injections: [NetworkInjection(1, 0, emf / r)],
      );
    case 'acMotor':
      final r = _modelNumber(spec, 'equivalentResistance', 20.0);
      if (r <= 0) throw ArgumentError('equivalentResistance must be positive.');
      return _network(c, n, 'ac motor (resistive steady-state equivalent)', [
        NetworkBranch(0, 1, r),
      ]);
    case 'generator':
      final r = _modelNumber(spec, 'internalResistance', 1.0);
      final emf = _modelNumber(spec, 'generatedVoltage', 12.0);
      if (r <= 0) throw ArgumentError('internalResistance must be positive.');
      return _network(
        c,
        n,
        'generator (fixed Thevenin/Norton equivalent)',
        [NetworkBranch(0, 1, r)],
        injections: [NetworkInjection(1, 0, emf / r)],
      );
    case 'magneticCore':
    case 'saturableReactor':
      final r = _modelNumber(spec, 'equivalentResistance', 100.0);
      if (r <= 0) throw ArgumentError('equivalentResistance must be positive.');
      return _network(
        c,
        n,
        '${spec.type} (DC resistive equivalent; no flux state)',
        [NetworkBranch(0, 1, r)],
      );

    // Category 8: switches and electrochemical equivalents.
    case 'spstSwitch':
    case 'fuse':
    case 'circuitBreaker':
      final onR = _modelNumber(spec, 'onResistance', 1e-3);
      final offR = _modelNumber(spec, 'offResistance', 1e12);
      if (onR <= 0 || offR <= 0)
        throw ArgumentError('Switch resistances must be positive.');
      final closed = spec.type == 'fuse'
          ? !_modelFlag(spec, 'blown')
          : spec.type == 'circuitBreaker'
          ? _modelFlag(spec, 'closed', fallback: true)
          : _modelFlag(spec, 'closed');
      return _network(c, n, '${spec.type} (static state)', [
        NetworkBranch(0, 1, closed ? onR : offR),
      ]);
    case 'spdtSwitch':
      final r = _modelNumber(spec, 'onResistance', 1e-3);
      final openR = _modelNumber(spec, 'offResistance', 1e12);
      if (r <= 0 || openR <= 0)
        throw ArgumentError('Switch resistances must be positive.');
      final position = _readIntegerParameter(spec, 'position');
      if (position != 0 && position != 1) {
        throw ArgumentError('position must be 0 or 1.');
      }
      return _network(c, n, 'spdt switch (static position)', [
        NetworkBranch(0, 1, position == 0 ? r : openR),
        NetworkBranch(0, 2, position == 1 ? r : openR),
      ]);
    case 'dpdtSwitch':
      final r = _modelNumber(spec, 'onResistance', 1e-3);
      final openR = _modelNumber(spec, 'offResistance', 1e12);
      if (r <= 0 || openR <= 0)
        throw ArgumentError('Switch resistances must be positive.');
      final position = _readIntegerParameter(spec, 'position');
      if (position != 0 && position != 1) {
        throw ArgumentError('position must be 0 or 1.');
      }
      return _network(c, n, 'dpdt switch (static position)', [
        NetworkBranch(0, position == 0 ? 1 : 2, r),
        NetworkBranch(3, position == 0 ? 4 : 5, r),
        NetworkBranch(0, position == 0 ? 2 : 1, openR),
        NetworkBranch(3, position == 0 ? 5 : 4, openR),
      ]);
    case 'analogSwitch':
    case 'voltageControlledSwitch':
    case 'currentControlledSwitch':
      final onR = _modelNumber(spec, 'onResistance', 10.0);
      final offR = _modelNumber(spec, 'offResistance', 1e12);
      if (onR <= 0 || offR <= 0)
        throw ArgumentError('Switch resistances must be positive.');
      // The control pin is retained as a terminal, but switching state is
      // deliberately supplied as a parameter until a dynamic control law is added.
      return _network(
        c,
        n,
        '${spec.type} (parameter-controlled static state)',
        [
          NetworkBranch(0, 1, _modelFlag(spec, 'closed') ? onR : offR),
          NetworkBranch(2, 1, 1e12), // high-impedance control input reference
        ],
      );
    case 'battery':
      final emf = _modelNumber(spec, 'voltage', 9.0);
      final r = _modelNumber(spec, 'internalResistance', 0.5);
      if (r <= 0) throw ArgumentError('internalResistance must be positive.');
      return _network(
        c,
        n,
        'battery (fixed Thevenin equivalent)',
        [NetworkBranch(0, 1, r)],
        injections: [NetworkInjection(1, 0, emf / r)],
      );
    case 'photovoltaic':
      final photocurrent = _modelNumber(spec, 'photocurrent', 0.02);
      final shuntR = _modelNumber(spec, 'shuntResistance', 1000.0);
      if (photocurrent < 0 || shuntR <= 0)
        throw ArgumentError(
          'photocurrent must be non-negative and shuntResistance positive.',
        );
      return _network(
        c,
        n,
        'photovoltaic (Norton photocurrent/shunt equivalent)',
        [NetworkBranch(0, 1, shuntR)],
        injections: [NetworkInjection(1, 0, photocurrent)],
      );
    case 'electrochemicalCell':
      final emf = _modelNumber(spec, 'openCircuitVoltage', 1.5);
      final r =
          _modelNumber(spec, 'internalResistance', 0.2) +
          _modelNumber(spec, 'polarizationResistance', 0.1);
      if (r <= 0)
        throw ArgumentError('Total cell resistance must be positive.');
      return _network(
        c,
        n,
        'electrochemical cell (static polarization resistance)',
        [NetworkBranch(0, 1, r)],
        injections: [NetworkInjection(1, 0, emf / r)],
      );

    // Category 9: advanced analog building blocks.
    // These are explicit educational equivalents. Blocks whose behaviour
    // fundamentally depends on frequency, switching history or stored state
    // are represented by DC/quasi-static networks unless stated otherwise.
    case 'timer555':
      final vcc = _modelNumber(spec, 'supplyVoltage', 5.0);
      final output = _modelNumber(spec, 'outputVoltage', 0.0);
      final rout = _modelNumber(spec, 'outputResistance', 50.0);
      if (vcc <= 0 || rout <= 0)
        throw ArgumentError(
          '555 supplyVoltage and outputResistance must be positive.',
        );
      if (output < 0 || output > vcc)
        throw ArgumentError(
          '555 outputVoltage must be between 0 V and supplyVoltage.',
        );
      return _network(
        c,
        n,
        '555 timer (static output-state/divider equivalent)',
        [
          NetworkBranch(0, 1, 1e6),
          NetworkBranch(2, 1, 1e9),
          NetworkBranch(3, 1, 1e9),
          NetworkBranch(4, 1, rout),
        ],
        injections: [NetworkInjection(1, 4, output / rout)],
      );
    case 'voltageRegulator':
    case 'adjustableVoltageRegulator':
      final target = _modelNumber(
        spec,
        'outputVoltage',
        spec.type == 'voltageRegulator' ? 5.0 : 3.3,
      );
      final rout = _modelNumber(spec, 'outputResistance', 0.1);
      if (target < 0 || rout <= 0)
        throw ArgumentError(
          'Regulator outputVoltage must be non-negative and outputResistance positive.',
        );
      return _network(
        c,
        n,
        '${spec.type} (fixed set-point Thevenin equivalent)',
        [NetworkBranch(0, 2, 1e6), NetworkBranch(1, 2, rout)],
        injections: [NetworkInjection(2, 1, target / rout)],
      );
    case 'differentialAmplifier':
      final gain = _modelNumber(spec, 'openLoopGain', 100.0);
      final rout = _modelNumber(spec, 'outputResistance', 10.0);
      final commonModeR = _modelNumber(spec, 'commonModeResistance', 1e12);
      if (gain <= 0 || rout <= 0 || commonModeR <= 0) {
        throw ArgumentError(
          'Amplifier gain, outputResistance, and commonModeResistance must be positive.',
        );
      }
      // The differential input resistance alone leaves the common-mode input
      // voltage floating. Add a very high-value bias path from each input to
      // ground so the MNA system has a defined common-mode reference.
      c.addResistor(n[0], 0, commonModeR);
      c.addResistor(n[1], 0, commonModeR);
      return c.addNonIdealOpAmp(
        n[0],
        n[1],
        n[2],
        openLoopGain: gain,
        inputResistance: _modelNumber(spec, 'inputResistance', 1e9),
        outputResistance: rout,
        outputLow: _modelNumber(spec, 'outputLow', -12.0),
        outputHigh: _modelNumber(spec, 'outputHigh', 12.0),
      );
    case 'instrumentationAmplifier':
      final gain = _modelNumber(spec, 'gain', 100.0);
      final commonModeR = _modelNumber(spec, 'commonModeResistance', 1e12);
      if (gain <= 0 || commonModeR <= 0) {
        throw ArgumentError(
          'Instrumentation amplifier gain and commonModeResistance must be positive.',
        );
      }
      // Real amplifier inputs have finite bias-current paths. These weak
      // common-mode paths prevent an otherwise floating differential pair.
      c.addResistor(n[0], 0, commonModeR);
      c.addResistor(n[1], 0, commonModeR);
      return c.addIdealOpAmp(
        n[0],
        n[1],
        n[2],
        openLoopGain: gain,
        inputResistance: _modelNumber(spec, 'inputResistance', 1e12),
        outputResistance: _modelNumber(spec, 'outputResistance', 0.01),
        outputLow: _modelNumber(spec, 'outputLow', -12.0),
        outputHigh: _modelNumber(spec, 'outputHigh', 12.0),
      );
    case 'currentMirror':
      final referenceR = _modelNumber(spec, 'referenceResistance', 1000.0);
      final outputR = _modelNumber(spec, 'outputResistance', 1e6);
      if (referenceR <= 0 || outputR <= 0)
        throw ArgumentError('Current mirror resistances must be positive.');
      return _network(
        c,
        n,
        'current mirror (resistive reference/output approximation)',
        [NetworkBranch(0, 2, referenceR), NetworkBranch(1, 2, outputR)],
      );
    case 'voltageReference':
      final voltage = _modelNumber(spec, 'referenceVoltage', 2.5);
      final rout = _modelNumber(spec, 'outputResistance', 1.0);
      if (rout <= 0)
        throw ArgumentError(
          'Voltage reference outputResistance must be positive.',
        );
      return _network(
        c,
        n,
        'voltage reference (fixed Thevenin equivalent)',
        [NetworkBranch(0, 1, rout)],
        injections: [NetworkInjection(1, 0, voltage / rout)],
      );
    case 'oscillator':
      final amplitude = _modelNumber(spec, 'amplitude', 2.5);
      final frequency = _modelNumber(spec, 'frequencyHz', 1000.0);
      final offset = _modelNumber(spec, 'offset', 2.5);
      if (frequency <= 0)
        throw ArgumentError('Oscillator frequencyHz must be positive.');
      return c.addSquareWaveVoltageSource(
        n[0],
        n[1],
        amplitude,
        frequency,
        offset: offset,
        dutyCycle: _modelNumber(spec, 'dutyCycle', 0.5),
      );
    case 'activeLowPassFilter':
      final seriesR = _modelNumber(spec, 'resistance', 1000.0);
      final shuntR = _modelNumber(spec, 'dcLeakResistance', 1e9);
      if (seriesR <= 0 || shuntR <= 0)
        throw ArgumentError('Filter resistances must be positive.');
      return _network(
        c,
        n,
        'active low-pass filter (DC resistive equivalent; capacitor dynamics omitted)',
        [NetworkBranch(0, 1, seriesR), NetworkBranch(1, 2, shuntR)],
      );
    case 'activeHighPassFilter':
      final loadR = _modelNumber(spec, 'loadResistance', 10000.0);
      final inputR = _modelNumber(spec, 'dcInputResistance', 1e9);
      if (loadR <= 0 || inputR <= 0)
        throw ArgumentError('Filter resistances must be positive.');
      return _network(
        c,
        n,
        'active high-pass filter (DC resistive equivalent; capacitor dynamics omitted)',
        [NetworkBranch(0, 1, inputR), NetworkBranch(1, 2, loadR)],
      );
    case 'bandPassFilter':
    case 'bandStopFilter':
      final r1 = _modelNumber(spec, 'inputResistance', 1000.0);
      final r2 = _modelNumber(spec, 'outputResistance', 1000.0);
      final bridge = _modelNumber(
        spec,
        'bridgeResistance',
        spec.type == 'bandPassFilter' ? 10000.0 : 100.0,
      );
      if (r1 <= 0 || r2 <= 0 || bridge <= 0)
        throw ArgumentError('Filter resistances must be positive.');
      return _network(
        c,
        n,
        '${spec.type} (three-terminal resistive equivalent)',
        [
          NetworkBranch(0, 1, r1),
          NetworkBranch(1, 2, r2),
          NetworkBranch(0, 2, bridge),
        ],
      );
    case 'integrator':
      final inputR = _modelNumber(spec, 'inputResistance', 10000.0);
      final feedbackR = _modelNumber(spec, 'dcFeedbackResistance', 1e9);
      if (inputR <= 0 || feedbackR <= 0)
        throw ArgumentError('Integrator resistances must be positive.');
      return _network(
        c,
        n,
        'integrator (DC leakage equivalent; no ideal integration state)',
        [NetworkBranch(0, 1, inputR), NetworkBranch(1, 2, feedbackR)],
      );
    case 'differentiator':
      final inputR = _modelNumber(spec, 'dcInputResistance', 1e9);
      final feedbackR = _modelNumber(spec, 'feedbackResistance', 10000.0);
      if (inputR <= 0 || feedbackR <= 0)
        throw ArgumentError('Differentiator resistances must be positive.');
      return _network(
        c,
        n,
        'differentiator (DC resistive equivalent; no ideal differentiation state)',
        [NetworkBranch(0, 1, inputR), NetworkBranch(1, 2, feedbackR)],
      );
    case 'rectifier':
      final forwardR = _modelNumber(spec, 'forwardResistance', 1.0);
      final reverseR = _modelNumber(spec, 'reverseResistance', 1e9);
      if (forwardR <= 0 || reverseR <= 0)
        throw ArgumentError('Rectifier resistances must be positive.');
      final forward = _modelFlag(spec, 'forwardBiased', fallback: true);
      return _network(c, n, 'rectifier (static polarity-selected equivalent)', [
        NetworkBranch(0, 1, forward ? forwardR : reverseR),
      ]);
    case 'clipper':
    case 'clamper':
      final level = _modelNumber(spec, 'clampVoltage', 0.0);
      final rout = _modelNumber(spec, 'equivalentResistance', 100.0);
      if (rout <= 0)
        throw ArgumentError(
          'Clipper/clamper equivalentResistance must be positive.',
        );
      return _network(
        c,
        n,
        '${spec.type} (fixed clamp-level Thevenin equivalent)',
        [NetworkBranch(0, 1, rout)],
        injections: [NetworkInjection(0, 1, level / rout)],
      );
    case 'peakDetector':
      final held = _modelNumber(spec, 'heldVoltage', 0.0);
      final leakage = _modelNumber(spec, 'leakageResistance', 1e9);
      if (leakage <= 0)
        throw ArgumentError(
          'Peak detector leakageResistance must be positive.',
        );
      return _network(
        c,
        n,
        'peak detector (fixed held-voltage/leakage equivalent; no acquisition state)',
        [NetworkBranch(0, 1, leakage)],
        injections: [NetworkInjection(0, 1, held / leakage)],
      );
    case 'sampleAndHold':
      final held = _modelNumber(spec, 'heldVoltage', 0.0);
      final holdR = _modelNumber(spec, 'holdResistance', 1e9);
      final inputR = _modelNumber(spec, 'inputResistance', 1e9);
      if (holdR <= 0 || inputR <= 0)
        throw ArgumentError('Sample-and-hold resistances must be positive.');
      return _network(
        c,
        n,
        'sample-and-hold (fixed held-value equivalent; sampling switch omitted)',
        [NetworkBranch(0, 1, inputR), NetworkBranch(1, 2, holdR)],
        injections: [NetworkInjection(2, 1, held / holdR)],
      );
    case 'chargePump':
      final voltage = _modelNumber(spec, 'outputVoltage', 5.0);
      final rout = _modelNumber(spec, 'outputResistance', 10.0);
      if (rout <= 0)
        throw ArgumentError('Charge pump outputResistance must be positive.');
      return _network(
        c,
        n,
        'charge pump (fixed DC output equivalent; switching ripple omitted)',
        [NetworkBranch(0, 1, rout)],
        injections: [NetworkInjection(1, 0, voltage / rout)],
      );
    case 'phaseLockedLoop':
      final gain = _modelNumber(spec, 'phaseDetectorGain', 1e-3);
      final inputR = _modelNumber(spec, 'inputResistance', 1e9);
      final outputR = _modelNumber(spec, 'outputResistance', 1e9);
      if (gain < 0)
        throw ArgumentError('PLL phaseDetectorGain must be non-negative.');
      if (inputR <= 0 || outputR <= 0) {
        throw ArgumentError(
          'PLL inputResistance and outputResistance must be positive.',
        );
      }
      // A transconductance element by itself has no DC path at either port.
      // Weak shunts provide finite input/output impedances and make its DC
      // operating-point matrix well posed; dynamic loop behaviour remains
      // outside this simplified quasi-static model.
      c.addResistor(n[0], n[1], inputR);
      c.addResistor(n[2], n[3], outputR);
      return c.addVCCS(n[2], n[3], n[0], n[1], gain);

    default:
      throw Exception('Unknown component type: ${spec.type}');
  }
}

/// Applies a live value change. Only the fields we made mutable in
/// mna_solver.dart can be adjusted this way -- see the comment there if
/// you want device parameters (Is, BF, vth, ...) adjustable too.

void _applySetValue(Element e, double value) {
  // Reject unsupported components before attempting an update.
  if (e is! Resistor &&
      e is! VoltageSource &&
      e is! CurrentSource &&
      e is! Capacitor &&
      e is! Inductor &&
      e is! VCVS &&
      e is! VCCS &&
      e is! CCCS &&
      e is! CCVS) {
    throw Exception('${e.runtimeType} has no live-adjustable value');
  }

  // Every live-adjustable value must be finite.
  if (!value.isFinite) {
    throw ArgumentError('Live component values must be finite.');
  }

  // A resistor must always have positive resistance.
  if (e is Resistor && value <= 0) {
    throw ArgumentError('Resistor resistance must be finite and positive.');
  }

  // Apply the update only after validation succeeds.
  if ((e is Capacitor || e is Inductor) && value <= 0) {
    throw ArgumentError('Capacitance and inductance must be positive.');
  }
  if (e is Resistor) {
    e.resistance = value;
  } else if (e is Capacitor) {
    e.capacitance = value;
  } else if (e is Inductor) {
    e.inductance = value;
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
  if (e is LiveElement) return _makeCurrent(e.terminalCurrents(s));
  if (e is NetworkElement) return _makeCurrent(e.terminalCurrents(s));
  if (e is VariableResistor)
    return _twoTerminalCurrent(
      (_nodeVoltage(s, e.nodeA) - _nodeVoltage(s, e.nodeB)) / e.resistance,
    );
  if (e is NTCThermistor)
    return _twoTerminalCurrent(
      (_nodeVoltage(s, e.nodeA) - _nodeVoltage(s, e.nodeB)) / e.resistance,
    );
  if (e is PTCThermistor)
    return _twoTerminalCurrent(
      (_nodeVoltage(s, e.nodeA) - _nodeVoltage(s, e.nodeB)) / e.resistance,
    );
  if (e is Photoresistor)
    return _twoTerminalCurrent(
      (_nodeVoltage(s, e.nodeA) - _nodeVoltage(s, e.nodeB)) / e.resistance,
    );
  if (e is Varistor) return _twoTerminalCurrent(e.calculateCurrent(s));
  if (e is CrystalResonator) return _twoTerminalCurrent(e.current);
  if (e is CoupledInductors) {
    final currents = s.branchCurrentsFor(e);
    return _makeCurrent([currents[0], -currents[0], currents[1], -currents[1]]);
  }
  if (e is Transformer) {
    final currents = s.branchCurrentsFor(e);
    return _makeCurrent([currents[0], -currents[0], currents[1], -currents[1]]);
  }

  // --------------------------------------------------
  // POTENTIOMETER
  // Terminal order: A, W (wiper), B.
  // All terminal currents are positive INTO the component.
  // --------------------------------------------------
  if (e is Potentiometer) {
    final va = _nodeVoltage(s, e.nodeA);
    final vw = _nodeVoltage(s, e.nodeW);
    final vb = _nodeVoltage(s, e.nodeB);

    final resistanceAW = e.resistance * e.position;
    final resistanceWB = e.resistance * (1.0 - e.position);

    final currentA = (va - vw) / resistanceAW;
    final currentB = (vb - vw) / resistanceWB;
    final currentW = -(currentA + currentB);

    return _makeCurrent([currentA, currentW, currentB]);
  }
  // --------------------------------------------------
  // RESISTOR
  // Positive current flows from nodeA to nodeB.
  // --------------------------------------------------
  if (e is Resistor) {
    final voltage = _nodeVoltage(s, e.nodeA) - _nodeVoltage(s, e.nodeB);

    final current = voltage / e.resistance;

    return _twoTerminalCurrent(current);
  }

  if (e is WaveformCurrentSource) {
    return _makeCurrent([-e.value, e.value]);
  }

  if (e is WaveformVoltageSource) {
    final current = s.branchCurrents[e] ?? 0.0;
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
  // CONTROLLED SOURCES
  // Terminal currents are positive into the component. Branch-current
  // controlled voltage sources use the MNA branch-current convention.
  // --------------------------------------------------
  if (e is VCVS || e is CCVS) {
    final current = s.branchCurrents[e] ?? 0.0;
    return _twoTerminalCurrent(current);
  }

  if (e is VCCS) {
    final current = e.calculateCurrent(s);
    // The source injects current into outPlus and withdraws it at outMinus.
    return _makeCurrent([-current, current]);
  }

  if (e is CCCS) {
    final current = e.calculateCurrent(s);
    // Positive control current is defined from nodeFrom to nodeTo.
    return _makeCurrent([current, -current]);
  }

  if (e is OperationalAmplifier) {
    return _makeCurrent(e.terminalCurrents(s));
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
  // Reuse the model's piecewise current law so reverse breakdown contributes
  // only when the breakdown branch is actually active.
  // --------------------------------------------------
  if (e is ZenerDiode) {
    return _twoTerminalCurrent(e.calculateCurrent(s));
  }

  // --------------------------------------------------
  // DIODE / LED
  // Positive current flows from anode to cathode.
  // --------------------------------------------------
  if (e is Diode) {
    final vd = _nodeVoltage(s, e.anode) - _nodeVoltage(s, e.cathode);

    final current = e.Is * (_safeExp(vd / (e.n * e.Vt)) - 1.0);

    return _twoTerminalCurrent(current);
  }

  // --------------------------------------------------
  // BJT
  // Terminal order: collector, base, emitter.
  // All currents are positive INTO the component.
  // --------------------------------------------------
  if (e is Photodiode) return _twoTerminalCurrent(e.calculateCurrent(s));
  if (e is TunnelDiode) return _twoTerminalCurrent(e.calculateCurrent(s));
  if (e is DIAC) return _twoTerminalCurrent(e.calculateCurrent(s));
  if (e is TRIAC) {
    final im = e.mainCurrent(s);
    final ig = e.gateCurrent(s);
    return _makeCurrent([-im - ig, im, ig]);
  }
  if (e is Phototransistor) {
    final currents = e.calculateCurrents(s);
    return _makeCurrent([
      currents['collector']!,
      currents['base']!,
      currents['emitter']!,
    ]);
  }
  if (e is BJT) {
    final sign = e.isPnp ? -1.0 : 1.0;

    final vc = _nodeVoltage(s, e.nodeC);
    final vb = _nodeVoltage(s, e.nodeB);
    final ve = _nodeVoltage(s, e.nodeE);

    final vbe = sign * (vb - ve);
    final vbc = sign * (vb - vc);

    final ebe = _safeExp(vbe / e.Vt);
    final ebc = _safeExp(vbc / e.Vt);

    final icMagnitude = e.Is * (ebe - ebc) - (e.Is / e.BR) * (ebc - 1.0);

    final ibMagnitude =
        (e.Is / e.BF) * (ebe - 1.0) + (e.Is / e.BR) * (ebc - 1.0);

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
  if (e is IGBT) {
    final currents = e.calculateCurrents(s);
    return _makeCurrent([
      currents['collector']!,
      currents['gate']!,
      currents['emitter']!,
    ]);
  }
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
        idMagnitude = e.k * (vov * vds - 0.5 * vds * vds);
      } else {
        idMagnitude = 0.5 * e.k * vov * vov * (1.0 + e.lambda * vds);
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

  SimulationSnapshot buildSnapshot(
    Solution s, {
    List<ScopeSample> samples = const [],
  }) {
    final currents = <String, double>{};
    final terminalCurrents = <String, ComponentCurrent>{};
    final motorSpeeds = <String, double>{};

    state.byLabel.forEach((label, element) {
      final result = _extractCurrent(element, s);
      if (element is LiveDcMotor) motorSpeeds[label] = element.speedRadPerSec;

      currents[label] = result.current;
      terminalCurrents[label] = result;
    });

    final averages = <String, double>{};
    if (state.avgCount > 0 && state.avgSum.length == state.labelOrder.length) {
      for (var i = 0; i < state.labelOrder.length; i++) {
        averages[state.labelOrder[i]] = state.avgSum[i] / state.avgCount;
      }
    }
    state.avgSum = <double>[];
    state.avgCount = 0;

    return SimulationSnapshot(
      state.simTime,
      List<double>.from(s.nodeVoltages),
      currents,
      terminalCurrents: terminalCurrents,
      averageCurrents: averages,
      motorSpeeds: motorSpeeds,
      samples: samples,
      sampleLabels: samples.isEmpty ? const [] : state.labelOrder,
      achievedSpeed: state.achievedSpeed,
      stepsPerSecond: state.stepsPerSecond,
      digitalEvents: state.mixed?.drainEvents() ?? const [],
      mcuOutput: state.mixed?.drainMcuOutput() ?? const [],
      displays: state.mixed?.drainDisplays() ?? const {},
      digitalValues: state.mixed == null
          ? const []
          : [
              for (var n = 0; n < state.mixed!.digital.netCount; n++)
                state.mixed!.digital.netValue(n),
            ],
    );
  }

  // ---------------------------------------------------------------
  // Legacy fixed-work frame (deterministic; used when no timeScale).
  // ---------------------------------------------------------------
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

      mainSendPort.send(buildSnapshot(s));
    } catch (e) {
      mainSendPort.send(EngineErrorEvent('Simulation step failed: $e'));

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

  // ---------------------------------------------------------------
  // Wall-clock paced frame.
  //
  // Simulated time follows the wall clock multiplied by `timeScale`:
  //   targetSim = paceSimTime + (wallNow - paceWall) * timeScale
  // and each tick runs exactly the steps needed to catch up to it. The
  // tick's compute time is capped; when the solver cannot keep up the
  // backlog is dropped (the pacing baseline is re-based) so the app stays
  // responsive and the achieved speed simply reports what the CPU can do.
  // ---------------------------------------------------------------
  // Absolute tick grid: each tick is scheduled relative to the previous
  // *planned* tick, not to when it finished, so timer lateness never
  // accumulates into uneven frame spacing.
  var nextTickUs = 0;

  void rebasePacing() {
    state.paceWallUs = state.clock.elapsedMicroseconds;
    state.paceSimTime = state.simTime;
  }

  void resetSpeedMeter() {
    final now = state.clock.elapsedMicroseconds;
    state.meterWallUs = now;
    state.meterSimTime = state.simTime;
    state.meterSteps = 0;
    state.achievedSpeed = 0.0;
    state.stepsPerSecond = 0.0;
  }

  void runPacedFrame() {
    final circuit = state.circuit;
    if (circuit == null || !state.running) return;

    final frameStartUs = state.clock.elapsedMicroseconds;

    try {
      final wallElapsed = (frameStartUs - state.paceWallUs) / 1e6;
      final targetSim = state.paceSimTime + wallElapsed * state.timeScale;
      final due = ((targetSim - state.simTime) / state.dt).floor();

      if (due > 0) {
        final budgetEndUs = frameStartUs + _frameComputeBudgetUs;
        final samples = <ScopeSample>[];
        // Steps of the current bucket. Instead of keeping every Nth step
        // (which aliases fast waves), each bucket of [sampleEvery] steps is
        // reduced to its first, last and every node voltage's / element
        // current's minimum and maximum, so peaks and edges survive.
        final bucket = <ScopeSample>[];
        void flushBucket() {
          final n = bucket.length;
          if (n == 0) return;
          if (n <= 2) {
            samples.addAll(bucket);
            bucket.clear();
            return;
          }
          final keep = <int>{0, n - 1};
          final nodeCount = bucket.first.nodeVoltages.length;
          for (var k = 0; k < nodeCount; k++) {
            var lo = 0, hi = 0;
            for (var i = 1; i < n; i++) {
              final v = bucket[i].nodeVoltages[k];
              if (v < bucket[lo].nodeVoltages[k]) lo = i;
              if (v > bucket[hi].nodeVoltages[k]) hi = i;
            }
            keep
              ..add(lo)
              ..add(hi);
          }
          final currentCount = bucket.first.currents.length;
          for (var k = 0; k < currentCount; k++) {
            var lo = 0, hi = 0;
            for (var i = 1; i < n; i++) {
              final v = bucket[i].currents[k];
              if (v < bucket[lo].currents[k]) lo = i;
              if (v > bucket[hi].currents[k]) hi = i;
            }
            keep
              ..add(lo)
              ..add(hi);
          }
          final order = keep.toList()..sort();
          for (final i in order) {
            samples.add(bucket[i]);
          }
          bucket.clear();
        }

        Solution? last;
        var steps = 0;

        while (steps < due) {
          last = circuit.step(state.dt);
          state.simTime += state.dt;
          steps++;
          state.stepCounter++;

          {
            final currents = List<double>.filled(
              state.elementOrder.length,
              0.0,
            );
            for (var i = 0; i < currents.length; i++) {
              currents[i] = _extractCurrent(
                state.elementOrder[i],
                last,
              ).current;
            }
            if (state.avgSum.length != currents.length) {
              state.avgSum = List<double>.filled(currents.length, 0.0);
              state.avgCount = 0;
            }
            for (var i = 0; i < currents.length; i++) {
              state.avgSum[i] += currents[i];
            }
            state.avgCount++;
            bucket.add(
              ScopeSample(
                state.simTime,
                List<double>.from(last.nodeVoltages),
                currents,
              ),
            );
            if (bucket.length >= state.sampleEvery) flushBucket();
          }

          // Check the clock every few steps; stop when the budget is spent.
          if ((steps & 3) == 0 &&
              state.clock.elapsedMicroseconds >= budgetEndUs) {
            break;
          }
        }

        flushBucket();

        // Behind schedule: drop the backlog instead of spiralling.
        if (steps < due) rebasePacing();

        // Adapt waveform density so each frame carries ~32 samples no
        // matter how many steps it contained.
        state.sampleEvery = math.max(
          1,
          (steps / _targetSamplesPerFrame).ceil(),
        );

        // Achieved speed over a sliding window.
        state.meterSteps += steps;
        final nowUs = state.clock.elapsedMicroseconds;
        final meterSpan = nowUs - state.meterWallUs;
        if (meterSpan >= _meterWindowUs) {
          final seconds = meterSpan / 1e6;
          state.achievedSpeed = (state.simTime - state.meterSimTime) / seconds;
          state.stepsPerSecond = state.meterSteps / seconds;
          state.meterWallUs = nowUs;
          state.meterSimTime = state.simTime;
          state.meterSteps = 0;
        }

        if (last != null) {
          mainSendPort.send(buildSnapshot(last, samples: samples));
        }
      }
    } catch (e) {
      mainSendPort.send(EngineErrorEvent('Simulation step failed: $e'));

      state.running = false;
      state.loopTimer?.cancel();
    }
  }

  void pacedLoop() {
    if (!state.running) return;
    runPacedFrame();
    if (!state.running) return;
    final now = state.clock.elapsedMicroseconds;
    nextTickUs += _frameIntervalUs;
    // If we fell behind by more than a tick, resynchronise instead of
    // firing a burst of catch-up ticks.
    if (nextTickUs < now + 500) nextTickUs = now + 500;
    state.loopTimer = Timer(
      Duration(microseconds: nextTickUs - now),
      pacedLoop,
    );
  }

  engineReceive.listen((message) {
    if (message is LoadCircuitCmd) {
      try {
        // Stop the previous simulation while preparing the new circuit.
        state.loopTimer?.cancel();
        state.running = false;

        // Validate the command before building anything.
        if (message.nodeCount < 0) {
          throw ArgumentError('Node count cannot be negative.');
        }

        if (!message.dt.isFinite || message.dt <= 0) {
          throw ArgumentError(
            'Simulation timestep must be finite and positive.',
          );
        }

        final labels = <String>{};

        for (final spec in message.components) {
          if (spec.label.trim().isEmpty) {
            throw ArgumentError('Component labels cannot be empty.');
          }

          if (!labels.add(spec.label)) {
            throw ArgumentError('Duplicate component label: ${spec.label}');
          }
        }

        // Preserve energy-storage state across topology changes. Explicit
        // reset skips this snapshot so stored energy can be cleared.
        final previousTransientStates = <String, _TransientElementState>{};
        final previousLiveStates = <String, List<double>>{};
        if (message.preserveTransientState) {
          for (final entry in state.byLabel.entries) {
            final element = entry.value;
            if (element is LiveElement) {
              previousLiveStates[entry.key] = element.saveState();
            }
          }
          for (final entry in state.byLabel.entries) {
            final element = entry.value;
            if (element is Capacitor) {
              previousTransientStates[entry.key] =
                  _TransientElementState.capacitor(
                    voltage: element.initialVoltage,
                    current: element.current,
                  );
            } else if (element is Inductor) {
              previousTransientStates[entry.key] =
                  _TransientElementState.inductor(
                    current: element.initialCurrent,
                  );
            }
          }
        }

        // Build into temporary objects. Do not modify engine state yet.
        final circuit = Circuit(message.nodeCount);
        final newByLabel = <String, Element>{};
        final specsByLabel = <String, ComponentSpec>{
          for (final spec in message.components) spec.label: spec,
        };
        final restoredTransientElements = Set<Element>.identity();

        // Pass 1: Build all components except CCCS and CCVS.
        for (final spec in message.components) {
          if (spec.type == 'cccs' || spec.type == 'ccvs') {
            continue;
          }

          newByLabel[spec.label] = _buildElement(circuit, spec, newByLabel);
        }

        // Pass 2: Build controlled sources after their control elements exist.
        for (final spec in message.components) {
          if (spec.type != 'cccs' && spec.type != 'ccvs') {
            continue;
          }

          newByLabel[spec.label] = _buildElement(circuit, spec, newByLabel);
        }

        // Mixed signal: run the digital circuit next to the analog solver
        // and join them with one bridge element per shared net.
        MixedSignalHost? mixedHost;
        if (message.mixed != null) {
          mixedHost = MixedSignalHost(message.mixed!);
          for (final bridge in mixedHost.buildBridges()) {
            circuit.add(bridge);
          }
          mixedHost.digital.start();
        }

        circuit.adaptiveTimestep = message.adaptiveTimestep;

        // Validate the operating point before committing the new circuit.
        final initialSolution = circuit.solveDC();

        // Live models: carry their internal state across ordinary rebuilds
        // (same label and same model), or return to power-on on Reset.
        for (final entry in newByLabel.entries) {
          final element = entry.value;
          if (element is! LiveElement) continue;
          if (!message.preserveTransientState) {
            element.resetState();
            restoredTransientElements.add(element);
          } else {
            final saved = previousLiveStates[entry.key];
            if (saved != null && saved.isNotEmpty) {
              element.restoreState(saved);
              restoredTransientElements.add(element);
            }
          }
        }

        // Restore matching storage elements by stable component label on
        // ordinary topology rebuilds. Explicit reset deliberately skips this.
        for (final entry in newByLabel.entries) {
          final element = entry.value;
          final previous = previousTransientStates[entry.key];
          if (element is Capacitor &&
              previous != null &&
              previous.capacitorVoltage != null) {
            element.restoreTransientState(
              voltage: previous.capacitorVoltage!,
              current: previous.capacitorCurrent ?? 0.0,
            );
            restoredTransientElements.add(element);
          } else if (element is Inductor &&
              previous != null &&
              previous.inductorCurrent != null) {
            element.restoreTransientState(previous.inductorCurrent!);
            restoredTransientElements.add(element);
          }
        }

        // Explicit reset discards previously stored energy and restarts each
        // element from its configured initial condition (zero by default),
        // rather than from the DC operating point.
        if (!message.preserveTransientState) {
          for (final element in newByLabel.values) {
            if (element is Capacitor) {
              element.restoreTransientState(
                voltage: element.initialVoltage,
                current: 0.0,
              );
              restoredTransientElements.add(element);
            } else if (element is Inductor) {
              element.restoreTransientState(element.initialCurrent);
              restoredTransientElements.add(element);
            }
          }
        }

        // A DC operating point treats an ideal inductor as a short circuit.
        // Copying its DC branch current into the transient history makes a
        // newly loaded RL circuit start at its final steady-state current,
        // hiding the expected current ramp. Keep the constructor-provided
        // initialCurrent (zero by default) for every new inductor, whether or
        // not the user explicitly supplied the parameter.
        //
        // Capacitor startup and all other transient element initialisation
        // retain their existing behaviour. Restored states above are never
        // overwritten here.
        for (final entry in newByLabel.entries) {
          final element = entry.value;
          if (element is! TransientElement ||
              restoredTransientElements.contains(element) ||
              element is Inductor) {
            continue;
          }

          final params = specsByLabel[entry.key]?.params;
          final hasExplicitInitialCondition =
              element is Capacitor &&
              (params?.containsKey('initialVoltage') ?? false);

          if (!hasExplicitInitialCondition) {
           (element as TransientElement).updateState(initialSolution);
          }
        }

        // Commit only after every operation succeeds.
        state.circuit = circuit;
        state.mixed = mixedHost;
        state.byLabel
          ..clear()
          ..addAll(newByLabel);
        state.dt = message.dt;
        // A newly loaded circuit starts a fresh simulation clock.
        // Capacitor voltage and inductor current are restored separately.
        state.simTime = 0.0;
        // Stable ordering for waveform-sample extraction.
        state.labelOrder = List<String>.unmodifiable(state.byLabel.keys);
        state.elementOrder = List<Element>.unmodifiable(state.byLabel.values);
        state.stepCounter = 0;
        state.sampleEvery = 1;
        state.achievedSpeed = 0.0;
        state.stepsPerSecond = 0.0;
        mainSendPort.send(CircuitLoadResultEvent(message.requestId, true));
      } catch (e) {
        final error = 'Failed to load circuit: $e';
        mainSendPort.send(EngineErrorEvent(error));
        mainSendPort.send(
          CircuitLoadResultEvent(message.requestId, false, error: error),
        );
      }
    } else if (message is McuSerialInCmd) {
      state.mixed?.sendSerial(message.label, message.text);
    } else if (message is SetValueCmd) {
      final e = state.byLabel[message.label];
      if (e == null) {
        // Logic parts of a mixed circuit live in the digital engine.
        if (state.mixed != null && _applyDigitalValue(state.mixed!, message)) {
          return;
        }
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
      if (message.stepsPerFrame < 1) {
        mainSendPort.send(
          EngineErrorEvent('stepsPerFrame must be at least 1.'),
        );
        return;
      }

      if (state.circuit == null) {
        mainSendPort.send(
          EngineErrorEvent('Cannot start simulation: no circuit is loaded.'),
        );
        return;
      }

      final timeScale = message.timeScale;
      if (timeScale != null && (!timeScale.isFinite || timeScale <= 0)) {
        mainSendPort.send(
          EngineErrorEvent('timeScale must be finite and positive.'),
        );
        return;
      }

      state.loopTimer?.cancel();
      state.running = true;
      if (timeScale == null) {
        scheduleNextFrame(message.stepsPerFrame);
      } else {
        state.timeScale = timeScale;
        state.stepCounter = 0;
        state.sampleEvery = math.max(
          1,
          ((timeScale / state.dt) *
                  (_frameIntervalUs / 1e6) /
                  _targetSamplesPerFrame)
              .ceil(),
        );
        rebasePacing();
        resetSpeedMeter();
        nextTickUs = state.clock.elapsedMicroseconds;
        pacedLoop();
      }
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

/// Live edit of a logic part (toggle, 4-bit input, clock) in a mixed
/// circuit. Returns false when no logic part has that label.
bool _applyDigitalValue(MixedSignalHost host, SetValueCmd message) {
  for (final el in host.digital.elements) {
    if (el.label != message.label) continue;
    if (el is InputElement) {
      (el as InputElement).setValue(message.value.round());
    } else if (el is ClockElement) {
      el.setFrequency(message.value);
    } else {
      return false;
    }
    // Apply the zero-time consequences of the edit right away.
    host.digital.advanceTo(host.digital.timeNs);
    return true;
  }
  return false;
}

class CircuitEngineHandle {
  Isolate? _isolate;
  SendPort? _commandPort;
  ReceivePort? _mainReceive;
  final _events = StreamController<EngineEvent>.broadcast();
  final _readyCompleter = Completer<void>();
  final Map<int, Completer<bool>> _pendingLoads = {};
  int _nextLoadRequestId = 0;
  bool _disposed = false;

  /// Broadcast so multiple widgets (a voltmeter, a scope trace, an LED
  /// glow) can each listen independently.
  Stream<EngineEvent> get events => _events.stream;
  Future<void> get ready => _readyCompleter.future;

  Future<void> start() async {
    if (_disposed) return;
    if (_mainReceive != null) {
      await _readyCompleter.future;
      return;
    }
    final mainReceive = ReceivePort();
    _mainReceive = mainReceive;
    final isolate = await Isolate.spawn(_engineMain, mainReceive.sendPort);
    if (_disposed) {
      isolate.kill(priority: Isolate.immediate);
      mainReceive.close();
      if (!_readyCompleter.isCompleted) _readyCompleter.complete();
      return;
    }
    _isolate = isolate;
    mainReceive.listen((message) {
      if (message is SendPort) {
        _commandPort = message;
        if (!_readyCompleter.isCompleted) _readyCompleter.complete();
      } else if (message is EngineEvent) {
        if (message is CircuitLoadResultEvent) {
          final completer = _pendingLoads.remove(message.requestId);
          if (completer != null && !completer.isCompleted) {
            completer.complete(message.succeeded);
          }
        }
        if (!_events.isClosed) _events.add(message);
      }
    });
  }

  Future<bool> loadCircuit(
    int nodeCount,
    List<ComponentSpec> components, {
    double dt = 1e-5,
    bool preserveTransientState = true,
    bool adaptiveTimestep = false,
    MixedSetup? mixed,
  }) {
    final port = _commandPort;
    if (_disposed || port == null) return Future<bool>.value(false);

    final requestId = ++_nextLoadRequestId;
    final completer = Completer<bool>();
    _pendingLoads[requestId] = completer;
    port.send(
      LoadCircuitCmd(
        nodeCount,
        components,
        dt: dt,
        requestId: requestId,
        preserveTransientState: preserveTransientState,
        adaptiveTimestep: adaptiveTimestep,
        mixed: mixed,
      ),
    );
    return completer.future;
  }

  void setValue(String label, double value) =>
      _commandPort?.send(SetValueCmd(label, value));

  void sendSerial(String label, String text) =>
      _commandPort?.send(McuSerialInCmd(label, text));

  /// Starts (or re-times) the simulation. Pass [timeScale] for wall-clock
  /// paced playback (simulated seconds per real second); omit it for the
  /// legacy fixed `stepsPerFrame` behaviour.
  void startSimulation({int stepsPerFrame = 50, double? timeScale}) =>
      _commandPort?.send(
        StartCmd(stepsPerFrame: stepsPerFrame, timeScale: timeScale),
      );
  void stopSimulation() => _commandPort?.send(StopCmd());

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (!_readyCompleter.isCompleted) _readyCompleter.complete();
    for (final completer in _pendingLoads.values) {
      if (!completer.isCompleted) completer.complete(false);
    }
    _pendingLoads.clear();
    _commandPort?.send(ShutdownCmd());
    _isolate?.kill(priority: Isolate.immediate);
    _mainReceive?.close();
    _events.close();
  }
}
