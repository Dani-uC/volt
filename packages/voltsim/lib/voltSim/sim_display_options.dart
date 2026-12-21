import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Canvas display switches shared by the settings drawer, the wire painter
/// and the floating controls. Saved on the device: they stay as the user
/// set them until changed again (also across app restarts).
class SimDisplayOptions extends ChangeNotifier {
  SimDisplayOptions._() : _persist = true {
    _load();
  }

  /// Switches that belong to one lesson window rather than to the user: they
  /// start from [initial] (the map from [toJson]) and are never written to
  /// the device, so they cannot change the user's own VoltSim settings.
  SimDisplayOptions.scoped([Map<String, dynamic>? initial]) : _persist = false {
    applyJson(initial);
  }

  static final SimDisplayOptions instance = SimDisplayOptions._();

  final bool _persist;

  /// Reads the switches from a map made by [toJson]; missing keys keep the
  /// current value.
  void applyJson(Map<String, dynamic>? m) {
    if (m == null) return;
    bool? b(String k) => m[k] is bool ? m[k] as bool : null;
    _wireCurrentValues = b('wireCurrentValues') ?? _wireCurrentValues;
    _wireCurrentDots = b('wireCurrentDots') ?? _wireCurrentDots;
    _nodeVoltages = b('nodeVoltages') ?? _nodeVoltages;
    _floatingSpeed = b('floatingSpeed') ?? _floatingSpeed;
    _partLimits = b('partLimits') ?? _partLimits;
  }

  Map<String, dynamic> toJson() => {
    'wireCurrentValues': _wireCurrentValues,
    'wireCurrentDots': _wireCurrentDots,
    'nodeVoltages': _nodeVoltages,
    'floatingSpeed': _floatingSpeed,
    'partLimits': _partLimits,
  };

  static const _kValues = 'voltsim.display.wireCurrentValues';
  static const _kDots = 'voltsim.display.wireCurrentDots';
  static const _kNodes = 'voltsim.display.nodeVoltages';
  static const _kSpeed = 'voltsim.display.floatingSpeed';
  static const _kLimits = 'voltsim.display.partLimits';

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      _wireCurrentValues = p.getBool(_kValues) ?? _wireCurrentValues;
      _wireCurrentDots = p.getBool(_kDots) ?? _wireCurrentDots;
      _nodeVoltages = p.getBool(_kNodes) ?? _nodeVoltages;
      _floatingSpeed = p.getBool(_kSpeed) ?? _floatingSpeed;
      _partLimits = p.getBool(_kLimits) ?? _partLimits;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _save() async {
    if (!_persist) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kValues, _wireCurrentValues);
      await p.setBool(_kDots, _wireCurrentDots);
      await p.setBool(_kNodes, _nodeVoltages);
      await p.setBool(_kSpeed, _floatingSpeed);
      await p.setBool(_kLimits, _partLimits);
    } catch (_) {}
  }

  // Off by default: the canvas starts clean. Switch them on in the settings
  // drawer when you want the numbers / the speed slider.
  bool _wireCurrentValues = false;
  bool _wireCurrentDots = true;
  bool _nodeVoltages = false;
  bool _floatingSpeed = false;

  // On by default: parts burn out when pushed past their ratings.
  bool _partLimits = true;

  /// Numeric current label (e.g. "2.40 mA") in the middle of each wire.
  bool get wireCurrentValues => _wireCurrentValues;

  /// Animated current-flow dots along the wires.
  bool get wireCurrentDots => _wireCurrentDots;

  /// Voltage label at each node (net) on the canvas.
  bool get nodeVoltages => _nodeVoltages;

  /// Floating, draggable simulation-speed slider over the canvas.
  bool get floatingSpeed => _floatingSpeed;

  /// When off, parts never burn out (LEDs, resistors, diodes, capacitors...
  /// keep working however hard they are driven).
  bool get partLimits => _partLimits;

  void setPartLimits(bool v) => _set(() => _partLimits = v);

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
