import 'package:material_ui/material_ui.dart';

import '../mcu/mcu_console.dart';
import 'circuit_model.dart';
import 'voltSim_Engine/circuit_isolate.dart' show SimulationSnapshot;
import 'voltSim_Engine/scope_trace.dart' show ScopeTrace;

/// What the shared simulator UI (canvas, wire painter, properties panel,
/// toolbar) needs from a simulation backend.
///
/// There are two backends: the analog `SimController` (MNA circuit solver)
/// and the `DigitalSimController` (event-driven logic simulator). Every
/// widget that used to take a `SimController` takes a `SimView` instead, so
/// the same canvas and panels drive either engine.
///
/// Members with a body are optional hooks that only the digital backend
/// overrides; the analog backend keeps these defaults, so its behavior is
/// unchanged.
abstract class SimView extends ChangeNotifier {
  // ---- lifecycle / state ----------------------------------------------
  bool get running;
  List<String> get errors;
  String? get engineError;

  /// Latest frame. Digital backends report only [SimulationSnapshot.simTime]
  /// (in seconds) and leave the voltage list empty.
  SimulationSnapshot? get snapshot;

  Future<void> init();
  void rebuild(CircuitBoard board, {bool preserveTransientState = true});
  void start();
  void stop();
  void reset(CircuitBoard board);

  /// Push a live parameter edit (e.g. a resistance) without rebuilding.
  void setValue(String label, String engineType, double v, CircuitBoard board);

  // ---- readouts used by wires and the properties panel -----------------
  double? voltageAtPin(PinRef pin);
  double? currentThroughWire(String wireId);
  double? currentThroughComponent(PlacedComponent component);
  double? voltageAcrossComponent(PlacedComponent component);

  /// Current for visuals (LED glow): averaged over time so PWM-driven parts
  /// glow steadily instead of flickering. Defaults to the live current.
  double? displayCurrentThroughComponent(PlacedComponent component) =>
      currentThroughComponent(component);

  /// Power absorbed by a component in watts (positive = dissipated or stored,
  /// negative = delivered, e.g. a source). Null when not available.
  double? powerOfComponent(PlacedComponent component) => null;

  /// Real simulated rotor speed in rad/s (signed) of a DC motor, or null when
  /// unavailable. Sign only encodes the direction of rotation.
  double? motorSpeedRadPerSec(PlacedComponent component) => null;

  // ---- optional hooks (analog keeps these defaults) ---------------------

  /// Scope channels to mark with a probe on the canvas (analog only).
  List<ScopeTrace> get probeTraces => const [];

  /// Message about a part that was just destroyed, or null. Cleared by the
  /// call.
  String? takeBlowMessage() => null;

  /// Short product name shown in the toolbar.
  String get title => 'VoltSim';

  /// One-line status under the toolbar's info (timestep, speed, ...).
  String get statusLine => '';

  /// True for the logic simulator: wires show logic levels and the
  /// properties panel shows a logic state instead of volts/amps.
  bool get isDigital => false;

  /// True in the Mixed (analog + logic + microcontroller) editor tab.
  bool get isMixed => false;

  /// True when the board has logic parts whose levels should be drawn
  /// (always true for the digital simulator; true for a mixed circuit that
  /// contains logic parts).
  bool get showsLogic => isDigital;

  /// Whether [component] is a logic part (shows pin levels, not volts/amps).
  bool isLogicPart(PlacedComponent component) => isDigital;

  /// Wire colour for the logic level at [pin], or null in analog mode.
  Color? logicColorAtPin(PinRef pin) => null;

  /// Logic level of every pin of [component] for drawing its symbol:
  /// 0, 1, 2 (unknown), 3 (floating), -1 (unconnected). Null in analog mode.
  List<int>? pinLevelsFor(PlacedComponent component) => null;

  /// Smoothed fraction of time a logic pin is high (PWM), or null when the
  /// pin is steady. Used so PWM-driven LEDs glow instead of flicker.
  double? digitalDutyAtPin(PinRef pin) => null;

  /// A computer key was pressed or released; true when a keypad part in the
  /// circuit took it. [key] is one of 0-9, A-D, * or #.
  bool handleKeypadKey(String key, bool down) => false;

  /// Human-readable state of [component] for the properties panel
  /// (e.g. "Q = 1"), or null when there is nothing to show.
  String? stateText(PlacedComponent component) => null;

  /// The parameter that can be changed while running without a rebuild.
  String? liveParamKey(String engineType) => null;

  /// Floating on-canvas button for hand-operated inputs (digital switches).
  /// Returns the label to show, or null when [component] has no such button.
  String? floatingToggleLabel(PlacedComponent component) => null;

  /// Whether the floating button for [component] is in its "on" state.
  bool floatingToggleOn(PlacedComponent component) => false;

  /// Called when the floating button is pressed.
  void pressFloatingToggle(PlacedComponent component, CircuitBoard board) {}

  /// Serial output and errors of microcontrollers (Mixed mode), else null.
  McuConsole? get mcuConsole => null;

  /// Types [text] into the serial input of the MCU called [label].
  void sendSerial(String label, String text) {}

  /// Advance one clock event while paused (digital only).
  bool get supportsStepping => false;
  void stepOnce() {}
}
