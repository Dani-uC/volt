import 'package:material_ui/material_ui.dart';

import 'component_palette.dart' show kJunctionComponent;
import '../digitalSim/engine/digital_parts_info.dart'
    show digitalReferencePrefix;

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
    this.defaultRotationQuarterTurns = 2,
    this.isLabel = false,
    this.isJunction = false,
    this.pinNames = const [],
  }) : assert(
         pins.every(
           (p) => p.dx == p.dx.roundToDouble() && p.dy == p.dy.roundToDouble(),
         ),
         'Pin offsets must sit on grid edges (whole grid units) — '
         'got $pins for "$type". If a pin needs to sit on a '
         "component's centerline, make that axis of `size` an even "
         'number so the centerline itself lands on a grid line '
         '(e.g. a horizontal 2-pin part needs an even height).',
       ),
       assert(
         size.width.isFinite &&
             size.height.isFinite &&
             size.width > 0 &&
             size.height > 0,
         'Component footprint must have positive width and height.',
       ),
       assert(
         pins.isNotEmpty &&
             pins.every(
               (p) =>
                   p.dx >= 0 &&
                   p.dx <= size.width &&
                   p.dy >= 0 &&
                   p.dy <= size.height,
             ),
         'Every pin must lie within the component footprint.',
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

  /// Rotation a newly placed instance starts with (quarter turns).
  /// Analog parts are drawn for 2; digital parts face left-to-right at 0.
  final int defaultRotationQuarterTurns;

  /// True for the "Text label" palette entry. It is not a component: tapping
  /// it adds a [CircuitNote] (free text on the canvas) instead.
  final bool isLabel;

  /// A wire junction: a one-pin node that exists only to join a wire to the
  /// middle of another wire. It has no body, takes no room, is never
  /// simulated and is created by the canvas, not placed from the drawer.
  final bool isJunction;

  /// Optional name of each pin (custom ICs show them on the package).
  final List<String> pinNames;
}

/// Free text placed on the canvas to describe a circuit. It has no pins, is
/// never simulated, can sit anywhere (even over parts) and moves like a part.
class CircuitNote {
  CircuitNote({
    required this.id,
    required this.text,
    required this.position,
    this.size = 1,
  });

  final String id;
  String text;

  /// Top-left corner, in grid units.
  Offset position;

  /// 0 = small, 1 = medium, 2 = large.
  int size;

  static const int maxLength = 400;

  /// Font size in canvas pixels for [size].
  static double fontFor(int size) => switch (size) {
    0 => 13.0,
    2 => 26.0,
    _ => 18.0,
  };

  CircuitNote copy() =>
      CircuitNote(id: id, text: text, position: position, size: size);
}

/// A component that has been placed on the board.
class PlacedComponent {
  PlacedComponent({
    required this.id,
    required this.def,
    required this.gridPosition, // top-left cell
    this.rotationQuarterTurns = 2,
    this.flipped = false,
    String? label,
    Map<String, dynamic>? params,
  }) : label = label ?? id,
       params = params ?? Map.of(def.defaultParams);

  final String id;
  final ComponentDef def;
  Offset gridPosition;
  int rotationQuarterTurns; // 0..3, each = 90°

  /// Mirrored left-to-right (before rotation). Used for transistors so a
  /// part can face the other way without changing which pin is which.
  bool flipped;

  /// User-facing handle (e.g. "R1") — matches ComponentSpec.label /
  /// SetValueCmd.label in circuit_isolate.dart, so a properties-panel
  /// edit can be sent straight to the engine.
  String label;

  /// Editable values (ohms, farads, volts, ...) — seeded from
  /// def.defaultParams, overridden per-instance by the properties panel.
  Map<String, dynamic> params;

  /// World position (grid units) of pin [index], accounting for rotation.
  Offset pinWorldPosition(int index) {
    var local = def.pins[index];
    if (flipped) local = Offset(def.size.width - local.dx, local.dy);

    final center = Offset(def.size.width / 2, def.size.height / 2);

    var p = local - center;

    for (var i = 0; i < rotationQuarterTurns; i++) {
      p = Offset(-p.dy, p.dx);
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
  /// Physical canvas dimensions. Keep these aligned with CircuitCanvas.
  static const double cellSize = 20.0;
  static const double canvasSize = 4000.0;
  static const double gridExtent = canvasSize / cellSize;

  /// Minimum clear space between the outer edges of placed components, in grid cells.
  static const double componentSpacing = 1.5;
  static const int _maxHistoryEntries = 100;

  final List<_BoardState> _undoHistory = [];
  final List<_BoardState> _redoHistory = [];
  _BoardState? _transactionStart;

  bool get canUndo => _undoHistory.isNotEmpty;
  bool get canRedo => _redoHistory.isNotEmpty;
  int get undoCount => _undoHistory.length;
  int get redoCount => _redoHistory.length;

  final Map<String, PlacedComponent> components = {};
  final Map<String, Wire> wires = {};

  /// Free text labels (see [CircuitNote]); saved with the circuit.
  final Map<String, CircuitNote> notes = {};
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

  /// Axis-aligned occupied rectangle after applying the component rotation.
  /// gridPosition remains the unrotated top-left anchor used by pin geometry;
  /// rotating around the component centre can therefore shift this rectangle.
  Rect _componentBounds(
    PlacedComponent component, {
    Offset? position,
    int? rotationQuarterTurns,
  }) {
    final anchor = position ?? component.gridPosition;
    final turns = (rotationQuarterTurns ?? component.rotationQuarterTurns) % 4;
    final width = turns.isOdd
        ? component.def.size.height
        : component.def.size.width;
    final height = turns.isOdd
        ? component.def.size.width
        : component.def.size.height;
    final center = Offset(
      anchor.dx + component.def.size.width / 2,
      anchor.dy + component.def.size.height / 2,
    );
    return Rect.fromCenter(center: center, width: width, height: height);
  }

  Offset _constrainPosition(PlacedComponent component, Offset position) {
    // Parts always sit on the grid.
    position = Offset(position.dx.roundToDouble(), position.dy.roundToDouble());
    final bounds = _componentBounds(component, position: position);
    var dx = 0.0;
    var dy = 0.0;
    if (bounds.left < 0) dx = -bounds.left;
    if (bounds.right > gridExtent) dx -= bounds.right - gridExtent;
    if (bounds.top < 0) dy = -bounds.top;
    if (bounds.bottom > gridExtent) dy -= bounds.bottom - gridExtent;
    return position + Offset(dx, dy);
  }

  bool _insideCanvas(Rect bounds) =>
      bounds.left >= -1e-9 &&
      bounds.top >= -1e-9 &&
      bounds.right <= gridExtent + 1e-9 &&
      bounds.bottom <= gridExtent + 1e-9;

  bool _hasCollision(Rect bounds, {String? ignoreId}) {
    for (final other in components.values) {
      if (other.id == ignoreId || other.def.isJunction) continue;
      // Rect.overlaps treats edge-touching footprints as non-overlapping.
      if (bounds.overlaps(_componentBounds(other))) return true;
    }
    return false;
  }

  bool _hasPlacementClearance(Rect bounds, {String? ignoreId}) {
    final spacedBounds = bounds.inflate(componentSpacing);
    for (final other in components.values) {
      if (other.id == ignoreId || other.def.isJunction) continue;
      if (spacedBounds.overlaps(_componentBounds(other))) return false;
    }
    return true;
  }

  bool _canOccupy(
    PlacedComponent component,
    Offset position, {
    int? rotationQuarterTurns,
    String? ignoreId,
  }) {
    final bounds = _componentBounds(
      component,
      position: position,
      rotationQuarterTurns: rotationQuarterTurns,
    );
    return _insideCanvas(bounds) &&
        !_hasCollision(bounds, ignoreId: ignoreId ?? component.id);
  }

  /// Finds the closest free grid location. This keeps the existing non-null
  /// addComponent API while ensuring a newly placed part never overlaps.
  Offset? _findFreePosition(
    ComponentDef def,
    Offset requested, {
    int rotationQuarterTurns = 2,
    String? ignoreId,
  }) {
    final candidate = PlacedComponent(
      id: '__placement_candidate__',
      def: def,
      gridPosition: requested,
      rotationQuarterTurns: rotationQuarterTurns,
    );
    final origin = _constrainPosition(candidate, requested);
    if (_canOccupy(
          candidate,
          origin,
          rotationQuarterTurns: rotationQuarterTurns,
          ignoreId: ignoreId ?? candidate.id,
        ) &&
        _hasPlacementClearance(
          _componentBounds(
            candidate,
            position: origin,
            rotationQuarterTurns: rotationQuarterTurns,
          ),
          ignoreId: ignoreId ?? candidate.id,
        )) {
      return origin;
    }

    // Search outward in square rings, checking only each ring's perimeter.
    for (var radius = 1; radius <= gridExtent.ceil(); radius++) {
      for (var dx = -radius; dx <= radius; dx++) {
        for (var dy = -radius; dy <= radius; dy++) {
          if (dx.abs() != radius && dy.abs() != radius) continue;
          final position = _constrainPosition(
            candidate,
            origin + Offset(dx.toDouble(), dy.toDouble()),
          );
          if (_canOccupy(
                candidate,
                position,
                rotationQuarterTurns: rotationQuarterTurns,
                ignoreId: ignoreId ?? candidate.id,
              ) &&
              _hasPlacementClearance(
                _componentBounds(
                  candidate,
                  position: position,
                  rotationQuarterTurns: rotationQuarterTurns,
                ),
                ignoreId: ignoreId ?? candidate.id,
              )) {
            return position;
          }
        }
      }
    }
    return null;
  }

  _BoardState _captureState() => _BoardState(
    components: {
      for (final entry in components.entries)
        entry.key: _copyComponent(entry.value),
    },
    wires: {
      for (final entry in wires.entries)
        entry.key: Wire(
          id: entry.value.id,
          fromRef: entry.value.fromRef,
          toRef: entry.value.toRef,
        ),
    },
    notes: {for (final e in notes.entries) e.key: e.value.copy()},
    nextId: _nextId,
    rowCursorX: _rowCursorX,
    rowCursorY: _rowCursorY,
    rowMaxHeightThisRow: _rowMaxHeightThisRow,
  );

  PlacedComponent _copyComponent(PlacedComponent component) => PlacedComponent(
    id: component.id,
    def: component.def,
    gridPosition: component.gridPosition,
    rotationQuarterTurns: component.rotationQuarterTurns,
    flipped: component.flipped,
    label: component.label,
    params: Map<String, dynamic>.of(component.params),
  );

  void _recordBeforeMutation() {
    if (_transactionStart != null) return;
    _undoHistory.add(_captureState());
    if (_undoHistory.length > _maxHistoryEntries) {
      _undoHistory.removeAt(0);
    }
    _redoHistory.clear();
  }

  /// Groups a sequence of mutations (such as pointer-move events during a
  /// component drag) into one undoable operation.
  void beginHistoryTransaction() {
    _transactionStart ??= _captureState();
  }

  void endHistoryTransaction() {
    final start = _transactionStart;
    if (start == null) return;
    _transactionStart = null;
    if (start.matches(_captureState())) return;
    _undoHistory.add(start);
    if (_undoHistory.length > _maxHistoryEntries) {
      _undoHistory.removeAt(0);
    }
    _redoHistory.clear();
    notifyListeners();
  }

  bool undo() {
    if (!canUndo || _transactionStart != null) return false;
    _redoHistory.add(_captureState());
    _restoreState(_undoHistory.removeLast());
    notifyListeners();
    return true;
  }

  bool redo() {
    if (!canRedo || _transactionStart != null) return false;
    _undoHistory.add(_captureState());
    if (_undoHistory.length > _maxHistoryEntries) {
      _undoHistory.removeAt(0);
    }
    _restoreState(_redoHistory.removeLast());
    notifyListeners();
    return true;
  }

  void _restoreState(_BoardState state) {
    components
      ..clear()
      ..addAll({
        for (final entry in state.components.entries)
          entry.key: _copyComponent(entry.value),
      });
    wires
      ..clear()
      ..addAll({
        for (final entry in state.wires.entries)
          entry.key: Wire(
            id: entry.value.id,
            fromRef: entry.value.fromRef,
            toRef: entry.value.toRef,
          ),
      });
    notes
      ..clear()
      ..addAll({for (final e in state.notes.entries) e.key: e.value.copy()});
    // IDs are intentionally monotonic across undo/redo. Restoring an older
    // snapshot must not reuse IDs from edits that were undone, because a new
    // edit after undo discards the redo branch and may otherwise collide with
    // an object that existed in that discarded branch.
    if (state.nextId > _nextId) {
      _nextId = state.nextId;
    }
    _rowCursorX = state.rowCursorX;
    _rowCursorY = state.rowCursorY;
    _rowMaxHeightThisRow = state.rowMaxHeightThisRow;
  }

  /// Places a new component near the centre of the currently visible canvas
  /// region. [visibleCenter] is expressed in grid units; the component's
  /// footprint is centred on that point before the collision search begins.
  String addComponentNear(ComponentDef def, Offset visibleCenter) {
    final requestedTopLeft = Offset(
      visibleCenter.dx - def.size.width / 2,
      visibleCenter.dy - def.size.height / 2,
    );
    return addComponent(def, requestedTopLeft);
  }

  String addComponent(ComponentDef def, Offset gridPosition) {
    final freePosition = _findFreePosition(def, gridPosition);
    if (freePosition == null) {
      throw StateError('The circuit canvas has no free space for ${def.type}.');
    }
    _recordBeforeMutation();
    final id = 'c${_nextId++}';
    components[id] = PlacedComponent(
      id: id,
      def: def,
      gridPosition: freePosition,
      rotationQuarterTurns: def.defaultRotationQuarterTurns,
      label: _nextReferenceDesignator(def),
    );
    notifyListeners();
    return id;
  }

  /// Places [def] at the next free slot in the standing row (used by
  /// the parts drawer) instead of at a tapped canvas position. Wraps
  /// to a new row once the current one would overflow the canvas.
  String addComponentInRow(ComponentDef def) {
    beginHistoryTransaction();
    if (_rowCursorX + def.size.width > _rowWrapWidth) {
      _rowCursorX = 2.0;
      _rowCursorY += _rowMaxHeightThisRow + _rowSpacing;
      _rowMaxHeightThisRow = 0.0;
    }

    final id = addComponent(def, Offset(_rowCursorX, _rowCursorY));
    final placed = components[id]!;

    _rowCursorX = placed.gridPosition.dx + def.size.width + _rowSpacing;
    _rowCursorY = placed.gridPosition.dy;
    if (def.size.height > _rowMaxHeightThisRow) {
      _rowMaxHeightThisRow = def.size.height;
    }

    endHistoryTransaction();
    return id;
  }

  String _referencePrefix(ComponentDef def) {
    final engineType = def.engineType;
    if (engineType != null && engineType.startsWith('dg')) {
      return digitalReferencePrefix(engineType);
    }
    if (def.type.startsWith('IC: ')) return 'U';
    final type = def.type.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '_');
    switch (type) {
      case 'IC_PIN':
        return 'P';
      case 'RESISTOR':
      case 'VARIABLE_RESISTOR_(RHEOSTAT)':
      case 'THERMISTOR_(NTC)':
      case 'THERMISTOR_(PTC)':
      case 'PHOTORESISTOR_(LDR)':
        return 'R';
      case 'POTENTIOMETER':
        return 'RV';
      case 'CAPACITOR':
        return 'C';
      case 'INDUCTOR':
      case 'COUPLED_INDUCTORS':
      case 'ELECTROMAGNETIC_COIL':
      case 'SOLENOID':
      case 'MAGNETIC_CORE_WITH_SATURATION':
      case 'SATURABLE_REACTOR':
      case 'ELECTROMAGNETIC_ACTUATOR':
        return 'L';
      case 'TRANSFORMER':
        return 'T';
      case 'VARISTOR_(MOV)':
        return 'RV';
      case 'CRYSTAL_RESONATOR':
        return 'Y';
      case 'DC_VOLTAGE_SOURCE':
      case 'AC_VOLTAGE_SOURCE':
      case 'PULSE_VOLTAGE_SOURCE':
      case 'SQUARE-WAVE_VOLTAGE_SOURCE':
      case 'SINUSOIDAL_VOLTAGE_SOURCE':
      case 'TRIANGLE-WAVE_SOURCE':
      case 'SAWTOOTH-WAVE_SOURCE':
        return 'V';
      case 'DC_CURRENT_SOURCE':
      case 'AC_CURRENT_SOURCE':
      case 'PULSE_CURRENT_SOURCE':
      case 'SQUARE-WAVE_CURRENT_SOURCE':
      case 'SINUSOIDAL_CURRENT_SOURCE':
        return 'I';
      case 'LED':
        return 'LED';
      case 'PN_JUNCTION_DIODE':
      case 'SCHOTTKY_DIODE':
      case 'PHOTODIODE':
      case 'TVS_DIODE':
      case 'TUNNEL_DIODE':
      case 'DIAC':
      case 'TRIAC':
        return 'D';
      case 'ZENER_DIODE':
        return 'DZ';
      case 'NPN_BJT':
      case 'PNP_BJT':
      case 'N-CHANNEL_MOSFET':
      case 'P-CHANNEL_MOSFET':
      case 'N-CHANNEL_JFET':
      case 'P-CHANNEL_JFET':
      case 'IGBT':
      case 'PHOTOTRANSISTOR':
      case 'DEPLETION-MODE_MOSFET':
      case 'ENHANCEMENT-MODE_MOSFET':
        return type.replaceAll(RegExp(r'[^A-Z0-9_]+'), '_');
      case 'VCVS':
        return 'E';
      case 'VCCS':
        return 'G';
      case 'CCCS':
        return 'F';
      case 'CCVS':
        return 'H';
      case 'IDEAL_OP-AMP':
      case 'NON-IDEAL_OP-AMP':
      case 'LM741':
      case 'LM358':
      case 'TL081':
      case 'RAIL-TO-RAIL_OP-AMP':
      case 'GENERAL-PURPOSE_COMPARATOR':
      case 'SCHMITT_TRIGGER':
      case 'POWERED_OP-AMP':
        return 'U';
      case 'RELAY':
        return 'K';
      case 'DC_MOTOR_EQUIVALENT_MODEL':
      case 'AC_MOTOR_EQUIVALENT_MODEL':
        return 'M';
      case 'GENERATOR_EQUIVALENT_MODEL':
        return 'G';
      case 'SPST_SWITCH':
      case 'SPDT_SWITCH':
      case 'DPDT_SWITCH':
      case 'ANALOG_SWITCH':
      case 'VOLTAGE-CONTROLLED_SWITCH':
      case 'CURRENT-CONTROLLED_SWITCH':
        return 'S';
      case 'FUSE':
        return 'F';
      case 'CIRCUIT_BREAKER':
        return 'CB';
      case 'BATTERY_MODEL':
      case 'ELECTROCHEMICAL_CELL_MODEL':
        return 'BAT';
      case 'PHOTOVOLTAIC_MODEL':
        return 'PV';
      case 'GROUND':
        return 'GND';
      case 'DC_MOTOR':
      case 'AC_MOTOR':
        return 'M';
      default:
        return type.replaceAll(RegExp(r'[^A-Z0-9_]+'), '_');
    }
  }

  String _nextReferenceDesignator(ComponentDef def) {
    final prefix = _referencePrefix(def);
    var number = 1;
    final used = components.values.map((c) => c.label).toSet();
    while (used.contains('$prefix$number')) {
      number++;
    }
    return '$prefix$number';
  }

  void moveComponent(String id, Offset newGridPosition) {
    final component = components[id];
    if (component == null) return;
    final constrained = _constrainPosition(component, newGridPosition);
    if (component.gridPosition == constrained ||
        !_canOccupy(component, constrained, ignoreId: id))
      return;
    _recordBeforeMutation();
    component.gridPosition = constrained;
    notifyListeners();
  }

  /// Starts one undoable drag transaction. During the drag, overlap is
  /// permitted as a preview; the component is resolved to a free position
  /// when [finishComponentDrag] is called.
  void beginComponentDrag() => beginHistoryTransaction();

  void previewComponentDrag(String id, Offset newGridPosition) {
    final component = components[id];
    if (component == null) return;
    final constrained = _constrainPosition(component, newGridPosition);
    if (component.gridPosition == constrained) return;
    component.gridPosition = constrained;
    notifyListeners();
  }

  Set<String> collidingComponentIds(String movingId) {
    final moving = components[movingId];
    if (moving == null) return const {};
    final bounds = _componentBounds(moving);
    return {
      for (final other in components.values)
        if (other.id != movingId &&
            !other.def.isJunction &&
            bounds.overlaps(_componentBounds(other)))
          other.id,
    };
  }

  /// Snaps the dragged component to the nearest free grid location, then
  /// commits the entire gesture as one undoable edit.
  void finishComponentDrag(String id, {bool snapToGrid = true}) {
    final component = components[id];
    if (component != null) {
      var requested = component.gridPosition;
      if (snapToGrid) {
        requested = Offset(
          requested.dx.roundToDouble(),
          requested.dy.roundToDouble(),
        );
      }
      final free = _findFreePosition(
        component.def,
        requested,
        rotationQuarterTurns: component.rotationQuarterTurns,
        ignoreId: id,
      );
      if (free != null) component.gridPosition = free;
    }
    endHistoryTransaction();
    notifyListeners();
  }

  /// Updates one param on a placed component (e.g. 'ohms', 'farads')
  /// and notifies listeners — used by the parameter-editing panel.
  void setComponentParam(String id, String key, double value) =>
      setComponentParamValue(id, key, value);

  void setComponentParamValue(String id, String key, Object? value) {
    final component = components[id];
    if (component == null || component.params[key] == value) return;
    _recordBeforeMutation();
    component.params[key] = value;
    notifyListeners();
  }

  /// Sets a parameter many times in a row (dragging a dial). The undo
  /// history gets ONE entry per drag: pass [recordUndo] true for the first
  /// call of a drag only.
  void setComponentParamLive(
    String id,
    String key,
    double value, {
    required bool recordUndo,
  }) {
    final component = components[id];
    if (component == null || component.params[key] == value) return;
    if (recordUndo) _recordBeforeMutation();
    component.params[key] = value;
    notifyListeners();
  }

  /// Marks a part as destroyed (it then behaves as an open circuit).
  void blowComponent(String id) {
    final component = components[id];
    if (component == null || component.params['blown'] == true) return;
    _recordBeforeMutation();
    component.params['blown'] = true;
    notifyListeners();
  }

  /// Replaces a destroyed part with a fresh one.
  void repairComponent(String id, {bool recordUndo = true}) {
    final component = components[id];
    if (component == null || component.params['blown'] != true) return;
    if (recordUndo) _recordBeforeMutation();
    component.params.remove('blown');
    notifyListeners();
  }

  /// Replaces every destroyed part (used when the simulation is reset).
  void repairAll() {
    final blown = [
      for (final c in components.values)
        if (c.params['blown'] == true) c.id,
    ];
    for (final id in blown) {
      repairComponent(id, recordUndo: false);
    }
  }

  /// Renames a placed component's user-facing label (e.g. "R1").
  void renameComponent(String id, String newLabel) {
    final component = components[id];
    if (component == null || component.label == newLabel) return;
    _recordBeforeMutation();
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
    final nextRotation = (component.rotationQuarterTurns + 1) % 4;
    if (!_canOccupy(
      component,
      component.gridPosition,
      rotationQuarterTurns: nextRotation,
      ignoreId: id,
    )) {
      return;
    }
    _recordBeforeMutation();
    component.rotationQuarterTurns = nextRotation;
    notifyListeners();
  }

  /// Mirrors a placed component left-to-right. The footprint doesn't
  /// change, so no collision check is needed; attached wires follow the
  /// mirrored pins on the next repaint.
  void flipComponent(String id) {
    final component = components[id];
    if (component == null) return;
    _recordBeforeMutation();
    component.flipped = !component.flipped;
    notifyListeners();
  }

  void removeComponent(String id) {
    if (!components.containsKey(id)) return;
    _recordBeforeMutation();
    components.remove(id);
    wires.removeWhere(
      (_, w) => w.fromRef.componentId == id || w.toRef.componentId == id,
    );
    _tidyJunctions();
    notifyListeners();
  }

  // ---------------------------------------------------------------- notes

  /// Adds a text label centred near [visibleCenter] (grid units).
  String addNote(Offset visibleCenter, {String text = 'Label'}) {
    _recordBeforeMutation();
    final id = 'n${_nextId++}';
    notes[id] = CircuitNote(
      id: id,
      text: text,
      position: _clampNote(visibleCenter - const Offset(3, 1)),
    );
    notifyListeners();
    return id;
  }

  Offset _clampNote(Offset p) => Offset(
    p.dx.clamp(0.0, gridExtent - 2).toDouble(),
    p.dy.clamp(0.0, gridExtent - 2).toDouble(),
  );

  void updateNote(String id, {String? text, int? size}) {
    final n = notes[id];
    if (n == null) return;
    _recordBeforeMutation();
    if (text != null) {
      n.text = text.length > CircuitNote.maxLength
          ? text.substring(0, CircuitNote.maxLength)
          : text;
    }
    if (size != null) n.size = size.clamp(0, 2).toInt();
    notifyListeners();
  }

  /// Moves a label. Wrap a drag in begin/endHistoryTransaction so the whole
  /// drag is one undo step.
  void moveNote(String id, Offset gridPosition) {
    final n = notes[id];
    if (n == null) return;
    n.position = _clampNote(gridPosition);
    notifyListeners();
  }

  void removeNote(String id) {
    if (!notes.containsKey(id)) return;
    _recordBeforeMutation();
    notes.remove(id);
    notifyListeners();
  }

  void clearAll() {
    if (components.isEmpty && wires.isEmpty && notes.isEmpty) return;
    _recordBeforeMutation();

    components.clear();
    wires.clear();
    notes.clear();

    // Reset the parts drawer placement cursor.
    _rowCursorX = 2.0;
    _rowCursorY = 2.0;
    _rowMaxHeightThisRow = 0.0;

    notifyListeners();
  }

  /// Next id counter value; saved in circuit files so ids continue exactly.
  int get nextId => _nextId;

  /// Replaces the whole board with a loaded circuit (e.g. from a JSON file).
  /// Positions, rotations, labels, parameters and wire ids are kept exactly as
  /// given. One undo step restores the previous board.
  void loadCircuit({
    required Iterable<PlacedComponent> newComponents,
    required Iterable<Wire> newWires,
    int? nextId,

    /// null keeps the labels already on the board (e.g. an AI rebuild);
    /// a list (even empty) replaces them (opening a file or draft).
    Iterable<CircuitNote>? notes,
  }) {
    _recordBeforeMutation();
    if (notes != null) {
      this.notes
        ..clear()
        ..addAll({for (final n in notes) n.id: n});
    }
    components
      ..clear()
      ..addAll({for (final c in newComponents) c.id: c});
    wires
      ..clear()
      ..addAll({for (final w in newWires) w.id: w});

    var next = _nextId;
    if (nextId != null && nextId > next) next = nextId;
    for (final id in [...components.keys, ...wires.keys, ...this.notes.keys]) {
      final n = id.length > 1 ? int.tryParse(id.substring(1)) : null;
      if (n != null && n >= next) next = n + 1;
    }
    _nextId = next;

    _rowCursorX = 2.0;
    _rowCursorY = 2.0;
    _rowMaxHeightThisRow = 0.0;
    notifyListeners();
  }

  String? duplicateComponent(String id) {
    final source = components[id];
    if (source == null) return null;

    // Try beside the source first, then find the nearest available footprint.
    final offset =
        (source.def.size.width > source.def.size.height
            ? source.def.size.width
            : source.def.size.height) +
        1.0;
    final freePosition = _findFreePosition(
      source.def,
      source.gridPosition + Offset(offset, 0),
      rotationQuarterTurns: source.rotationQuarterTurns,
    );
    if (freePosition == null) return null;

    _recordBeforeMutation();
    final newId = 'c${_nextId++}';
    final newLabel = _nextReferenceDesignator(source.def);
    components[newId] = PlacedComponent(
      id: newId,
      def: source.def,
      gridPosition: freePosition,
      rotationQuarterTurns: source.rotationQuarterTurns,
      flipped: source.flipped,
      label: newLabel,
      params: Map<String, dynamic>.of(source.params),
    );

    notifyListeners();
    return newId;
  }

  // ------------------------------------------------------- group edits
  //
  // Used by box-select: move, delete, copy and paste many parts and labels
  // as ONE undo step.

  /// Footprint of part [id] in grid units (after rotation).
  Rect? componentRect(String id) {
    final c = components[id];
    return c == null ? null : _componentBounds(c);
  }

  /// Approximate footprint of label [id] in grid units.
  Rect? noteRect(String id) {
    final n = notes[id];
    if (n == null) return null;
    final font = CircuitNote.fontFor(n.size);
    var chars = 1;
    for (final line in n.text.split('\n')) {
      if (line.length > chars) chars = line.length;
    }
    if (chars > 30) chars = 30;
    final lines = '\n'.allMatches(n.text).length + 1;
    final w = (chars * font * 0.6 / cellSize).clamp(2.0, 40.0).toDouble();
    final h = (lines * font * 1.4 / cellSize).clamp(1.0, 20.0).toDouble();
    return Rect.fromLTWH(n.position.dx, n.position.dy, w, h);
  }

  /// Parts and labels touched by [area] (grid units).
  ({Set<String> parts, Set<String> notes}) itemsInRect(Rect area) {
    final parts = <String>{};
    for (final c in components.values) {
      final r = _componentBounds(c);
      final hit = c.def.isJunction ? area.contains(r.center) : area.overlaps(r);
      if (hit) parts.add(c.id);
    }
    final ns = <String>{};
    for (final n in notes.values) {
      final r = noteRect(n.id);
      if (r != null && area.overlaps(r)) ns.add(n.id);
    }
    return (parts: parts, notes: ns);
  }

  /// Moves the parts and labels to their start position plus [deltaGrid].
  /// Call [beginComponentDrag] first and [finishGroupDrag] at the end.
  void previewGroupDrag(
    Map<String, Offset> partStarts,
    Map<String, Offset> noteStarts,
    Offset deltaGrid,
  ) {
    Rect? union;
    for (final e in partStarts.entries) {
      final c = components[e.key];
      if (c == null) continue;
      final r = _componentBounds(c, position: e.value);
      union = union == null ? r : union.expandToInclude(r);
    }
    for (final e in noteStarts.entries) {
      final n = notes[e.key];
      if (n == null) continue;
      final r = Rect.fromLTWH(e.value.dx, e.value.dy, 1, 1);
      union = union == null ? r : union.expandToInclude(r);
    }
    if (union == null) return;
    var dx = deltaGrid.dx.roundToDouble();
    var dy = deltaGrid.dy.roundToDouble();
    if (union.left + dx < 0) dx = (-union.left).ceilToDouble();
    if (union.right + dx > gridExtent) {
      dx = (gridExtent - union.right).floorToDouble();
    }
    if (union.top + dy < 0) dy = (-union.top).ceilToDouble();
    if (union.bottom + dy > gridExtent) {
      dy = (gridExtent - union.bottom).floorToDouble();
    }
    var changed = false;
    for (final e in partStarts.entries) {
      final c = components[e.key];
      if (c == null) continue;
      final pos = e.value + Offset(dx, dy);
      if (c.gridPosition != pos) {
        c.gridPosition = pos;
        changed = true;
      }
    }
    for (final e in noteStarts.entries) {
      final n = notes[e.key];
      if (n == null) continue;
      final pos = e.value + Offset(dx, dy);
      if (n.position != pos) {
        n.position = pos;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  /// Ends a group move. If the group would sit on top of other parts it goes
  /// back to where it started (and nothing is added to the undo history).
  /// Returns false in that case.
  bool finishGroupDrag(
    Map<String, Offset> partStarts,
    Map<String, Offset> noteStarts,
  ) {
    final moved = partStarts.keys.toSet();
    var ok = true;
    for (final id in moved) {
      final c = components[id];
      if (c == null || c.def.isJunction) continue;
      final b = _componentBounds(c);
      for (final other in components.values) {
        if (moved.contains(other.id) || other.def.isJunction) continue;
        if (b.overlaps(_componentBounds(other))) {
          ok = false;
          break;
        }
      }
      if (!ok) break;
    }
    if (!ok) {
      for (final e in partStarts.entries) {
        components[e.key]?.gridPosition = e.value;
      }
      for (final e in noteStarts.entries) {
        notes[e.key]?.position = e.value;
      }
    }
    endHistoryTransaction();
    notifyListeners();
    return ok;
  }

  /// Deletes many parts (with their wires) and labels in one undo step.
  void removeItems(Set<String> partIds, Set<String> noteIds) {
    final ps = partIds.where(components.containsKey).toSet();
    final ns = noteIds.where(notes.containsKey).toSet();
    if (ps.isEmpty && ns.isEmpty) return;
    _recordBeforeMutation();
    for (final id in ps) {
      components.remove(id);
    }
    wires.removeWhere(
      (_, w) =>
          ps.contains(w.fromRef.componentId) || ps.contains(w.toRef.componentId),
    );
    for (final id in ns) {
      notes.remove(id);
    }
    _tidyJunctions();
    notifyListeners();
  }

  /// Copies parts and labels, plus the wires that join two copied parts.
  CircuitClip? copyItems(Set<String> partIds, Set<String> noteIds) {
    final ps = [
      for (final id in partIds)
        if (components[id] != null) _copyComponent(components[id]!),
    ];
    final ns = [
      for (final id in noteIds)
        if (notes[id] != null) notes[id]!.copy(),
    ];
    if (ps.isEmpty && ns.isEmpty) return null;
    final inside = {for (final c in ps) c.id};
    final ws = [
      for (final w in wires.values)
        if (inside.contains(w.fromRef.componentId) &&
            inside.contains(w.toRef.componentId))
          Wire(id: w.id, fromRef: w.fromRef, toRef: w.toRef),
    ];
    Rect? union;
    for (final c in ps) {
      final r = _componentBounds(c);
      union = union == null ? r : union.expandToInclude(r);
    }
    for (final n in ns) {
      final r = Rect.fromLTWH(n.position.dx, n.position.dy, 1, 1);
      union = union == null ? r : union.expandToInclude(r);
    }
    return CircuitClip._(ps, ws, ns, union!.topLeft);
  }

  bool _clipFits(CircuitClip clip, Offset shift) {
    for (final src in clip.parts) {
      final pos = src.gridPosition + shift;
      final b = _componentBounds(src, position: pos);
      if (!_insideCanvas(b)) return false;
      if (!src.def.isJunction && _hasCollision(b, ignoreId: '')) return false;
    }
    for (final n in clip.notes) {
      final p = n.position + shift;
      if (p.dx < 0 || p.dy < 0 || p.dx > gridExtent - 2 || p.dy > gridExtent - 2) {
        return false;
      }
    }
    return true;
  }

  /// Pastes [clip] with its top-left corner near [at] (grid units), moved to
  /// the closest free spot. One undo step. Returns the new part and label ids,
  /// or null when there is no room.
  ({Set<String> parts, Set<String> notes})? pasteClip(
    CircuitClip clip, {
    Offset? at,
  }) {
    if (clip.isEmpty) return null;
    final want = (at ?? clip.origin + const Offset(2, 2)) - clip.origin;
    final base = Offset(want.dx.roundToDouble(), want.dy.roundToDouble());
    Offset? shift;
    for (var r = 0; r <= 80 && shift == null; r++) {
      for (var dx = -r; dx <= r && shift == null; dx++) {
        for (var dy = -r; dy <= r; dy++) {
          if (dx.abs() != r && dy.abs() != r) continue;
          final s = base + Offset(dx.toDouble(), dy.toDouble());
          if (_clipFits(clip, s)) {
            shift = s;
            break;
          }
        }
      }
    }
    if (shift == null) return null;

    _recordBeforeMutation();
    final idMap = <String, String>{};
    final newParts = <String>{};
    for (final src in clip.parts) {
      final id = 'c${_nextId++}';
      idMap[src.id] = id;
      components[id] = PlacedComponent(
        id: id,
        def: src.def,
        gridPosition: src.gridPosition + shift,
        rotationQuarterTurns: src.rotationQuarterTurns,
        flipped: src.flipped,
        label: _nextReferenceDesignator(src.def),
        params: Map<String, dynamic>.of(src.params),
      );
      newParts.add(id);
    }
    for (final w in clip.wires) {
      final id = 'w${_nextId++}';
      wires[id] = Wire(
        id: id,
        fromRef: PinRef(idMap[w.fromRef.componentId]!, w.fromRef.pinIndex),
        toRef: PinRef(idMap[w.toRef.componentId]!, w.toRef.pinIndex),
      );
    }
    final newNotes = <String>{};
    for (final n in clip.notes) {
      final id = 'n${_nextId++}';
      notes[id] = CircuitNote(
        id: id,
        text: n.text,
        position: _clampNote(n.position + shift),
        size: n.size,
      );
      newNotes.add(id);
    }
    _tidyJunctions();
    notifyListeners();
    return (
      parts: newParts.where(components.containsKey).toSet(),
      notes: newNotes,
    );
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
    _recordBeforeMutation();
    final id = 'w${_nextId++}';
    wires[id] = Wire(id: id, fromRef: from, toRef: to);
    notifyListeners();
    return id;
  }

  void removeWire(String id) {
    if (!wires.containsKey(id)) return;
    _recordBeforeMutation();
    wires.remove(id);
    _tidyJunctions();
    notifyListeners();
  }

  // ----------------------------------------------------------- junctions

  /// Joins [pin] to the middle of wire [wireId] at [point] (grid units, on
  /// the wire): the wire is split by a junction there and the junction is
  /// wired to [pin]. One undo step. Returns false if nothing was joined.
  bool connectPinToWire(PinRef pin, String wireId, Offset point) {
    final wire = wires[wireId];
    if (wire == null || wire.fromRef == pin || wire.toRef == pin) return false;
    _recordBeforeMutation();
    final id = 'c${_nextId++}';
    components[id] = PlacedComponent(
      id: id,
      def: kJunctionComponent,
      // The pin is the footprint's centre.
      gridPosition:
          point -
          Offset(
            kJunctionComponent.size.width / 2,
            kJunctionComponent.size.height / 2,
          ),
      rotationQuarterTurns: 0,
      label: 'J$_nextId',
    );
    final junction = PinRef(id, 0);
    wires.remove(wireId);
    final a = 'w${_nextId++}';
    wires[a] = Wire(id: a, fromRef: wire.fromRef, toRef: junction);
    final b = 'w${_nextId++}';
    wires[b] = Wire(id: b, fromRef: junction, toRef: wire.toRef);
    final c = 'w${_nextId++}';
    wires[c] = Wire(id: c, fromRef: pin, toRef: junction);
    notifyListeners();
    return true;
  }

  /// Removes junctions that no longer join anything: with no wire, or one,
  /// they go; with exactly two they are a plain bend of one wire again, so the
  /// two wires are merged back into one.
  bool _tidyJunctions() {
    var changed = false;
    var again = true;
    while (again) {
      again = false;
      for (final c in components.values.toList()) {
        if (!c.def.isJunction) continue;
        final mine = wires.values
            .where(
              (w) =>
                  w.fromRef.componentId == c.id || w.toRef.componentId == c.id,
            )
            .toList();
        if (mine.length >= 3) continue;
        components.remove(c.id);
        for (final w in mine) {
          wires.remove(w.id);
        }
        if (mine.length == 2) {
          final p = mine[0].fromRef.componentId == c.id
              ? mine[0].toRef
              : mine[0].fromRef;
          final q = mine[1].fromRef.componentId == c.id
              ? mine[1].toRef
              : mine[1].fromRef;
          final duplicate = wires.values.any(
            (w) =>
                (w.fromRef == p && w.toRef == q) ||
                (w.fromRef == q && w.toRef == p),
          );
          if (p != q && !duplicate) {
            final id = 'w${_nextId++}';
            wires[id] = Wire(id: id, fromRef: p, toRef: q);
          }
        }
        changed = true;
        again = true;
        break;
      }
    }
    return changed;
  }

  Offset pinWorldPosition(PinRef ref) =>
      components[ref.componentId]!.pinWorldPosition(ref.pinIndex);
}

/// Parts, wires and labels copied from a board (see [CircuitBoard.copyItems]).
class CircuitClip {
  CircuitClip._(this.parts, this.wires, this.notes, this.origin);

  final List<PlacedComponent> parts;
  final List<Wire> wires;
  final List<CircuitNote> notes;

  /// Top-left corner of the copied group, in grid units.
  final Offset origin;

  bool get isEmpty => parts.isEmpty && notes.isEmpty;
}

class _BoardState {
  const _BoardState({
    required this.components,
    required this.wires,
    required this.notes,
    required this.nextId,
    required this.rowCursorX,
    required this.rowCursorY,
    required this.rowMaxHeightThisRow,
  });

  final Map<String, PlacedComponent> components;
  final Map<String, Wire> wires;
  final Map<String, CircuitNote> notes;
  final int nextId;
  final double rowCursorX;
  final double rowCursorY;
  final double rowMaxHeightThisRow;

  bool matches(_BoardState other) {
    if (nextId != other.nextId ||
        rowCursorX != other.rowCursorX ||
        rowCursorY != other.rowCursorY ||
        rowMaxHeightThisRow != other.rowMaxHeightThisRow ||
        components.length != other.components.length ||
        wires.length != other.wires.length ||
        notes.length != other.notes.length) {
      return false;
    }
    for (final entry in notes.entries) {
      final a = entry.value;
      final b = other.notes[entry.key];
      if (b == null ||
          a.text != b.text ||
          a.position != b.position ||
          a.size != b.size) {
        return false;
      }
    }
    for (final entry in components.entries) {
      final a = entry.value;
      final b = other.components[entry.key];
      if (b == null ||
          a.def != b.def ||
          a.gridPosition != b.gridPosition ||
          a.rotationQuarterTurns != b.rotationQuarterTurns ||
          a.flipped != b.flipped ||
          a.label != b.label ||
          !_mapsEqual(a.params, b.params)) {
        return false;
      }
    }
    for (final entry in wires.entries) {
      final otherWire = other.wires[entry.key];
      if (otherWire == null ||
          entry.value.fromRef != otherWire.fromRef ||
          entry.value.toRef != otherWire.toRef) {
        return false;
      }
    }
    return true;
  }

  static bool _mapsEqual(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) || b[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }
}
