import 'package:material_ui/material_ui.dart';

/// A component TYPE from the palette (Resistor, Capacitor, LED, ...).
/// Pins are defined in local, unrotated component space, in grid units.
class ComponentDef {
  ComponentDef({
    required this.type,
    required this.size, // footprint in grid cells, e.g. (2, 1)
    required this.pins, // pin offsets from top-left, in grid cells
    this.engineType,
    this.defaultParams = const {},
    this.isGround = false,
  }) : assert(
         pins.every(
           (p) => p.dx == p.dx.roundToDouble() && p.dy == p.dy.roundToDouble(),
         ),
         'Pin offsets must sit on grid edges (whole grid units) — '
         'got $pins for "$type". If a pin needs to sit on a '
         "component's centerline, make that axis of `size` an even "
         'number so the centerline itself lands on a grid line '
         '(e.g. a horizontal 2-pin part needs an even height).',
       );

  final String type; // display name, e.g. "Resistor"
  final Size size;
  final List<Offset> pins;

  /// Legacy SVG asset path retained for compatibility with existing
  /// palette data. CircuitCanvas now renders symbols with CustomPainter,
  /// so this is no longer used for on-canvas rendering.

  /// The string Circuit_isolate.dart's ComponentSpec/_buildElement()
  /// expects (e.g. 'resistor', 'capacitor', 'led', 'mosfet'). Null for
  /// palette items that aren't real engine elements (e.g. Ground/Probe).
  final String? engineType;

  /// Seed values for PlacedComponent.params — keys match the param
  /// names _buildElement() reads (e.g. {'ohms': 1000}).
  final Map<String, dynamic> defaultParams;

  /// True for the Ground symbol: has one pin, contributes no
  /// ComponentSpec, just forces whatever net it touches to node 0.
  final bool isGround;
}

/// A component that has been placed on the board.
class PlacedComponent {
  PlacedComponent({
    required this.id,
    required this.def,
    required this.gridPosition, // top-left cell
    this.rotationQuarterTurns = 2,
    String? label,
    Map<String, dynamic>? params,
  }) : label = label ?? id,
       params = params ?? Map.of(def.defaultParams);

  final String id;
  final ComponentDef def;
  Offset gridPosition;
  int rotationQuarterTurns; // 0..3, each = 90°

  /// User-facing handle (e.g. "R1") — matches ComponentSpec.label /
  /// SetValueCmd.label in circuit_isolate.dart, so a properties-panel
  /// edit can be sent straight to the engine.
  String label;

  /// Editable values (ohms, farads, volts, ...) — seeded from
  /// def.defaultParams, overridden per-instance by the properties panel.
  Map<String, dynamic> params;

  /// World position (grid units) of pin [index], accounting for rotation.
  Offset pinWorldPosition(int index) {
    final local = def.pins[index];

    final center = Offset(def.size.width / 2, def.size.height / 2);

    var p = local - center;

    for (var i = 0; i < rotationQuarterTurns; i++) {
      p = Offset(p.dy, -p.dx);
    }

    return gridPosition + center + p;
  }
}

/// A connection between two pins. Stored as pin references, not raw
/// points, so moving a component automatically moves its wires.
class Wire {
  Wire({required this.id, required this.fromRef, required this.toRef});

  final String id;
  final PinRef fromRef;
  final PinRef toRef;
}

class PinRef {
  const PinRef(this.componentId, this.pinIndex);
  final String componentId;
  final int pinIndex;

  @override
  bool operator ==(Object other) =>
      other is PinRef &&
      other.componentId == componentId &&
      other.pinIndex == pinIndex;

  @override
  int get hashCode => Object.hash(componentId, pinIndex);
}

/// Board state: every placed component + every wire. A ChangeNotifier
/// so the canvas can just listen and repaint.
class CircuitBoard extends ChangeNotifier {
  final Map<String, PlacedComponent> components = {};
  final Map<String, Wire> wires = {};
  int _nextId = 0;

  // Row-placement cursor — used when a part is added from the drawer
  // (i.e. not tapped onto a specific canvas spot). Starts a little
  // inset from the canvas origin, walks rightward packing each new
  // part after the previous one's footprint, and wraps to a new row
  // once it would overflow the canvas width.
  double _rowCursorX = 2.0;
  double _rowCursorY = 2.0;
  double _rowMaxHeightThisRow = 0.0;
  static const double _rowSpacing = 1.5;
  // Canvas is 4000px wide at cellSize=20 (see circuit_canvas.dart) =
  // 200 grid units. Wrap a bit before that so components never sit
  // flush against the far edge.
  static const double _rowWrapWidth = 190.0;

  String addComponent(ComponentDef def, Offset gridPosition) {
    final id = 'c${_nextId++}';
    components[id] = PlacedComponent(
      id: id,
      def: def,
      gridPosition: gridPosition,
    );
    notifyListeners();
    return id;
  }

  /// Places [def] at the next free slot in the standing row (used by
  /// the parts drawer) instead of at a tapped canvas position. Wraps
  /// to a new row once the current one would overflow the canvas.
  String addComponentInRow(ComponentDef def) {
    if (_rowCursorX + def.size.width > _rowWrapWidth) {
      _rowCursorX = 2.0;
      _rowCursorY += _rowMaxHeightThisRow + _rowSpacing;
      _rowMaxHeightThisRow = 0.0;
    }

    final id = addComponent(def, Offset(_rowCursorX, _rowCursorY));

    _rowCursorX += def.size.width + _rowSpacing;
    if (def.size.height > _rowMaxHeightThisRow) {
      _rowMaxHeightThisRow = def.size.height;
    }

    return id;
  }

  void moveComponent(String id, Offset newGridPosition) {
    components[id]?.gridPosition = newGridPosition;
    notifyListeners();
  }

  /// Updates one param on a placed component (e.g. 'ohms', 'farads')
  /// and notifies listeners — used by the parameter-editing panel.
  void setComponentParam(String id, String key, double value) {
    final component = components[id];
    if (component == null) return;
    component.params[key] = value;
    notifyListeners();
  }

  /// Renames a placed component's user-facing label (e.g. "R1").
  void renameComponent(String id, String newLabel) {
    final component = components[id];
    if (component == null) return;
    component.label = newLabel;
    notifyListeners();
  }

  /// Rotates a placed component 90° clockwise (wraps 3 -> 0).
  /// PlacedComponent.pinWorldPosition() already accounts for
  /// rotationQuarterTurns, so wires attached to this component's pins
  /// re-route automatically on the next repaint — no other state to
  /// touch here.
  void rotateComponent(String id) {
    final component = components[id];
    if (component == null) return;
    component.rotationQuarterTurns = (component.rotationQuarterTurns + 1) % 4;
    notifyListeners();
  }

  void removeComponent(String id) {
    components.remove(id);
    wires.removeWhere(
      (_, w) => w.fromRef.componentId == id || w.toRef.componentId == id,
    );
    notifyListeners();
  }

  void clearAll() {
    if (components.isEmpty && wires.isEmpty) return;

    components.clear();
    wires.clear();

    // Reset the parts drawer placement cursor.
    _rowCursorX = 2.0;
    _rowCursorY = 2.0;
    _rowMaxHeightThisRow = 0.0;

    notifyListeners();
  }

  String? duplicateComponent(String id) {
    final source = components[id];
    if (source == null) return null;

    final newId = 'c${_nextId++}';

    // Generate a unique label for the simulation engine.
    var newLabel = '${source.label}_copy';
    var suffix = 2;

    while (components.values.any((c) => c.label == newLabel)) {
      newLabel = '${source.label}_copy$suffix';
      suffix++;
    }

    // Move the duplicate far enough to sit beside the original,
    // including when the component is rotated.
    final offset =
        (source.def.size.width > source.def.size.height
            ? source.def.size.width
            : source.def.size.height) +
        1.0;

    components[newId] = PlacedComponent(
      id: newId,
      def: source.def,
      gridPosition: source.gridPosition + Offset(offset, 0),
      rotationQuarterTurns: source.rotationQuarterTurns,
      label: newLabel,
      params: Map<String, dynamic>.of(source.params),
    );

    notifyListeners();
    return newId;
  }

  /// Returns null if the two pins are already connected or identical.
  String? addWire(PinRef from, PinRef to) {
    if (from == to) return null;
    final exists = wires.values.any(
      (w) =>
          (w.fromRef == from && w.toRef == to) ||
          (w.fromRef == to && w.toRef == from),
    );
    if (exists) return null;
    final id = 'w${_nextId++}';
    wires[id] = Wire(id: id, fromRef: from, toRef: to);
    notifyListeners();
    return id;
  }

  void removeWire(String id) {
    wires.remove(id);
    notifyListeners();
  }

  Offset pinWorldPosition(PinRef ref) =>
      components[ref.componentId]!.pinWorldPosition(ref.pinIndex);
}
