import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Canvas display switches shared by the settings drawer, the wire painter
/// and the floating controls. Saved on the device: they stay as the user
/// set them until changed again (also across app restarts).
class SimDisplayOptions extends ChangeNotifier {
  SimDisplayOptions._() {
    _load();
  }
  static final SimDisplayOptions instance = SimDisplayOptions._();

  static const _kValues = 'voltsim.display.wireCurrentValues';
  static const _kDots = 'voltsim.display.wireCurrentDots';
  static const _kNodes = 'voltsim.display.nodeVoltages';
  static const _kSpeed = 'voltsim.display.floatingSpeed';

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      _wireCurrentValues = p.getBool(_kValues) ?? _wireCurrentValues;
      _wireCurrentDots = p.getBool(_kDots) ?? _wireCurrentDots;
      _nodeVoltages = p.getBool(_kNodes) ?? _nodeVoltages;
      _floatingSpeed = p.getBool(_kSpeed) ?? _floatingSpeed;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kValues, _wireCurrentValues);
      await p.setBool(_kDots, _wireCurrentDots);
      await p.setBool(_kNodes, _nodeVoltages);
      await p.setBool(_kSpeed, _floatingSpeed);
    } catch (_) {}
  }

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
    _save();
  }
}
