import 'package:material_ui/material_ui.dart';

/// Canvas display switches shared by the settings drawer, the wire painter
/// and the floating controls. Plain in-memory values: they reset to the
/// defaults when the app restarts.
class SimDisplayOptions extends ChangeNotifier {
  SimDisplayOptions._();
  static final SimDisplayOptions instance = SimDisplayOptions._();

  // Off by default: the canvas starts clean. Switch them on in the settings
  // drawer when you want the numbers / the speed slider.
  bool _wireCurrentValues = false;
  bool _wireCurrentDots = true;
  bool _nodeVoltages = false;
  bool _floatingSpeed = false;

  /// Numeric current label (e.g. "2.40 mA") in the middle of each wire.
  bool get wireCurrentValues => _wireCurrentValues;

  /// Animated current-flow dots along the wires.
  bool get wireCurrentDots => _wireCurrentDots;

  /// Voltage label at each node (net) on the canvas.
  bool get nodeVoltages => _nodeVoltages;

  /// Floating, draggable simulation-speed slider over the canvas.
  bool get floatingSpeed => _floatingSpeed;

  void setWireCurrentValues(bool v) => _set(() => _wireCurrentValues = v);
  void setWireCurrentDots(bool v) => _set(() => _wireCurrentDots = v);
  void setNodeVoltages(bool v) => _set(() => _nodeVoltages = v);
  void setFloatingSpeed(bool v) => _set(() => _floatingSpeed = v);

  void _set(VoidCallback change) {
    change();
    notifyListeners();
  }
}
