import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'canvas_info.dart';
import 'sound_service.dart';
import 'circuit_symbols.dart';
import 'circuit_grid.dart';
import 'circuit_model.dart';
import 'component_limits.dart';
import 'component_value_label.dart';
import 'param_dial.dart';
import 'component_properties_panel.dart';
import 'wire_router.dart';
import 'sim_view.dart'; // SIM:
import 'sim_output_panel.dart' show kScopeTraceColors;
import 'voltSim_Engine/scope_trace.dart';
import 'voltSim_Engine/sim_controller.dart' show SimController;
import 'transistor_readout.dart';
import 'dart:async';
import 'dart:math';
import 'sim_display_options.dart';

/// Draws a palette component directly with CustomPainter so the symbol
/// stays vector-sharp while the whole canvas is zoomed by InteractiveViewer.

class CircuitCanvas extends StatefulWidget {
  final bool gridType;
  final CircuitBoard board;
  final bool snapToGrid;

  /// Called (in addition to internally deselecting any selected
  /// component) whenever the user taps empty grid space. A parent that
  /// needs to react to a background tap (e.g. closing side drawers)
  /// must do so through this callback, not its own onTap.
  final VoidCallback? onBackgroundTap;

  // SIM: the simulation controller. Used to push live value edits to the
  // engine and to reload the circuit when a part's params change.
  final SimView sim;

  // SIM: fired when connectivity changes (wire added, component deleted).
  // The screen responds with sim.rebuild(board). NOT fired on drags.
  final VoidCallback? onTopologyChanged;
  final ValueChanged<String?>? onSelectionChanged;

  /// Fired when a component or wire is held for 1 s. The screen plots it on
  /// the oscilloscope.
  final void Function({String? componentId, String? wireId})? onInspect;

  /// Lesson-window mode: the circuit can be panned and zoomed and animates
  /// with the simulation, but parts cannot be selected, moved, wired or
  /// edited, and no properties panel is shown.
  final bool readOnly;

  /// Frame the placed components in the viewport after the first layout.
  final bool fitOnLoad;

  /// Margin (px) kept around the circuit when [fitOnLoad] frames it.
  final double fitPadding;

  /// Largest zoom [fitOnLoad] may use for a small circuit.
  final double fitMaxScale;

  /// Display switches for this canvas; the user's own by default. Lesson
  /// windows pass their own.
  final SimDisplayOptions? displayOptions;

  /// Wide screens: show the part properties as a column on the right edge
  /// instead of a sheet that slides up from the bottom.
  final bool dockedPanel;

  /// Top offset of the docked properties panel.
  final double dockedPanelTop;

  /// Desktop status bar: the canvas reports mouse position, zoom and the
  /// number of selected parts here.
  final CanvasInfo? info;

  const CircuitCanvas({
    super.key,
    this.gridType = true,
    required this.board,
    required this.sim, // SIM:
    this.snapToGrid = true,
    this.onBackgroundTap,
    this.onTopologyChanged, // SIM:
    this.onSelectionChanged,
    this.onInspect,
    this.readOnly = false,
    this.fitOnLoad = false,
    this.fitPadding = 28,
    this.fitMaxScale = 2.0,
    this.displayOptions,
    this.dockedPanel = false,
    this.dockedPanelTop = 64,
    this.info,
  });

  @override
  State<CircuitCanvas> createState() => CircuitCanvasState();
}

final Map<ComponentDef, double> _pinHitRadiusCache = <ComponentDef, double>{};

/// Radius of a pin's tap area: 16 px (a 32 x 32 target) unless another pin of
/// the same part is closer than that allows, in which case half the distance
/// to the nearest pin (never below 8 px).
double _pinHitRadiusFor(ComponentDef def) {
  return _pinHitRadiusCache.putIfAbsent(def, () {
    var nearest = double.infinity;
    final pins = def.pins;
    for (var i = 0; i < pins.length; i++) {
      for (var j = i + 1; j < pins.length; j++) {
        final d = (pins[i] - pins[j]).distance;
        if (d > 0 && d < nearest) nearest = d;
      }
    }
    if (!nearest.isFinite) return 16.0;
    // Big boards (many pins, e.g. the MCU) get a small tap area so a click
    // near a pin does not start a wire by accident.
    final cap = pins.length > 10 ? 9.0 : 16.0;
    return (nearest * CircuitBoard.cellSize / 2).clamp(7.0, cap).toDouble();
  });
}

class CircuitCanvasState extends State<CircuitCanvas> {
  // Must match CircuitGrid's gridSize.
  static const double cellSize = CircuitBoard.cellSize;

  static const double canvasSize = CircuitBoard.canvasSize;

  final TransformationController _transformationController =
      TransformationController();
  final GlobalKey _viewportKey = GlobalKey();

  /// Centre of the visible viewport converted into circuit-grid coordinates.
  /// This lets the parts drawer add components where the user is looking,
  /// including after zooming and panning the canvas.
  Offset visibleCanvasCenterGrid({double obscuredLeft = 0}) {
    final renderObject = _viewportKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return Offset(CircuitBoard.gridExtent / 2, CircuitBoard.gridExtent / 2);
    }
    final visibleLeft = obscuredLeft.clamp(0.0, renderObject.size.width);
    final visibleCenter = Offset(
      visibleLeft + (renderObject.size.width - visibleLeft) / 2,
      renderObject.size.height / 2,
    );
    final sceneCenter = _transformationController.toScene(visibleCenter);
    return sceneCenter / cellSize;
  }

  /// Pans (keeping the current zoom) so [grid] sits in the middle of the
  /// visible canvas. Used after loading a circuit so it is in view.
  void centerOnGrid(Offset grid, {double obscuredLeft = 0}) {
    final renderObject = _viewportKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final m = _transformationController.value.clone();
    final scale = m.getMaxScaleOnAxis();
    final visibleLeft = obscuredLeft.clamp(0.0, renderObject.size.width);
    final viewCenter = Offset(
      visibleLeft + (renderObject.size.width - visibleLeft) / 2,
      renderObject.size.height / 2,
    );
    m.setEntry(0, 3, viewCenter.dx - grid.dx * cellSize * scale);
    m.setEntry(1, 3, viewCenter.dy - grid.dy * cellSize * scale);
    _transformationController.value = m;
    widget.onSelectionChanged?.call(null);
    setState(() {
      _multi.clear();
      _multiNotes.clear();
      _wireRouteCache.clear();
      _selectedComponentId = null;
      _selectedWireId = null;
      _selectedWirePin = null;
      _panelFor = null;
    });
  }

  /// Centre of everything on the board, in grid units: the placed
  /// components, or the text labels when there are no components. Null for
  /// an empty board.
  Offset? contentCenterGrid() {
    Rect? bounds;
    for (final c in widget.board.components.values) {
      final odd = c.rotationQuarterTurns.isOdd;
      final w = odd ? c.def.size.height : c.def.size.width;
      final h = odd ? c.def.size.width : c.def.size.height;
      final center = Offset(
        c.gridPosition.dx + c.def.size.width / 2,
        c.gridPosition.dy + c.def.size.height / 2,
      );
      final r = Rect.fromCenter(center: center, width: w, height: h);
      bounds = bounds == null ? r : bounds.expandToInclude(r);
    }
    if (bounds == null) {
      for (final n in widget.board.notes.values) {
        final r = Rect.fromLTWH(n.position.dx, n.position.dy, 1, 1);
        bounds = bounds == null ? r : bounds.expandToInclude(r);
      }
    }
    return bounds?.center;
  }

  /// Pans/zooms so every placed component is visible and centred.
  void fitToContent({double? padding, double? maxScale}) {
    padding ??= widget.fitPadding;
    final cap = maxScale ?? widget.fitMaxScale;
    final box = _viewportKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    Rect? bounds;
    for (final c in widget.board.components.values) {
      final odd = c.rotationQuarterTurns.isOdd;
      final w = odd ? c.def.size.height : c.def.size.width;
      final h = odd ? c.def.size.width : c.def.size.height;
      final center = Offset(
        c.gridPosition.dx + c.def.size.width / 2,
        c.gridPosition.dy + c.def.size.height / 2,
      );
      final r = Rect.fromCenter(center: center, width: w, height: h);
      bounds = bounds == null ? r : bounds.expandToInclude(r);
    }
    if (bounds == null) return;
    final content = Rect.fromLTRB(
      bounds.left * cellSize,
      bounds.top * cellSize,
      bounds.right * cellSize,
      bounds.bottom * cellSize,
    );
    final vw = box.size.width;
    final vh = box.size.height;
    if (vw <= 0 || vh <= 0 || content.width <= 0 || content.height <= 0) {
      return;
    }
    final scale = [
      (vw - 2 * padding) / content.width,
      (vh - 2 * padding) / content.height,
      cap,
    ].reduce((a, b) => a < b ? a : b).clamp(0.2, 5.0).toDouble();
    final tx = vw / 2 - content.center.dx * scale;
    final ty = vh / 2 - content.center.dy * scale;
    _transformationController.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(0, 3, tx)
      ..setEntry(1, 3, ty);
  }

  // ------------------------------------------------------------
  // WIRING STATE
  // ------------------------------------------------------------
  // SIM: wire routes are expensive (A*); cache them between sim frames.
  final Map<Object, Path> _wireRouteCache = {};

  /// The first pin selected when creating a wire.
  PinRef? _selectedWirePin;

  // ------------------------------------------------------------
  // COMPONENT SELECTION (drives the properties panel)
  // ------------------------------------------------------------

  String? _selectedComponentId;

  /// Transistors whose operating-point card is open on the canvas.
  final Set<String> _detailCards = <String>{};

  // ------------------------------------------------------------
  // COMPONENT MOVEMENT
  // ------------------------------------------------------------

  String? _movingComponentId;

  Offset? _moveStartGridPos;

  Offset _moveAccumulatedPixels = Offset.zero;

  String? _selectedWireId;

  // ------------------------------------------------------------
  // SIM: PARAM TRACKING
  //
  // The board notifies on every change (including drags), so we diff
  // each component's params against the last values we saw.
  // That catches dial/panel edits without touching the panel code:
  //   - live-adjustable value (R / V / I)  -> SetValueCmd, no reload
  //   - any other param or a label change  -> reload the circuit
  // ------------------------------------------------------------

  static const Map<String, String> _liveParamKey = {
    'resistor': 'ohms',
    'voltageSource': 'volts',
    'currentSource': 'amps',
    'capacitor': 'farads',
    'inductor': 'henries',
  };

  final Map<String, Map<String, Object?>> _lastParams = {};
  final Map<String, String> _lastLabels = {};

  /// Limits / thresholds are read by the UI only, so editing them must not
  /// reload the circuit. (`blown` does change the netlist, so it is kept.)
  Map<String, Object?> _trackedParams(PlacedComponent c) => {
    for (final e in c.params.entries)
      if (e.key == kBlownKey || !kLimitParamKeys.contains(e.key)) e.key: e.value,
  };

  void selectComponent(String id) {
    if (!widget.board.components.containsKey(id)) return;

    setState(() {
      _multi.clear();
      _multiNotes.clear();
      _selectedComponentId = id;
      _selectedWireId = null;
      _selectedWirePin = null;
    });

    widget.onSelectionChanged?.call(id);
  }

  void _seedParamTracking() {
    _lastParams.clear();
    _lastLabels.clear();
    for (final c in widget.board.components.values) {
      _lastParams[c.id] = _trackedParams(c);
      _lastLabels[c.id] = c.label;
    }
  }

  void _syncParamsToSim() {
    final board = widget.board;
    var needsRebuild = false;

    // Forget components that were removed.
    _lastParams.removeWhere((id, _) => !board.components.containsKey(id));
    _lastLabels.removeWhere((id, _) => !board.components.containsKey(id));

    for (final c in board.components.values) {
      final type = c.def.engineType;
      if (type == null) continue; // ground etc.

      final current = _trackedParams(c);
      final prev = _lastParams[c.id];
      final prevLabel = _lastLabels[c.id];
      _lastParams[c.id] = current;
      _lastLabels[c.id] = c.label;

      // First time we see this component: the topology rebuild that
      // accompanies adding it already used its current params.
      if (prev == null) continue;

      // The engine keys everything by label, so a rename needs a reload.
      final labelChanged = prevLabel != c.label;
      if (labelChanged) needsRebuild = true;

      final changedKeys = <String>{...prev.keys, ...current.keys};
      for (final key in changedKeys) {
        final existedBefore = prev.containsKey(key);
        final existsNow = current.containsKey(key);
        if (existedBefore == existsNow && prev[key] == current[key]) {
          continue;
        }

        final value = current[key];
        if (!labelChanged &&
            existsNow &&
            value is num &&
            (_liveParamKey[type] == key ||
                widget.sim.liveParamKey(type) == key)) {
          widget.sim.setValue(c.label, type, value.toDouble(), board);
        } else {
          // Boolean flags and parameter additions/removals require a full
          // rebuild just like any other non-live model parameter.
          needsRebuild = true;
        }
      }
    }

    if (needsRebuild) {
      if (_dial != null) {
        // Turning the dial fires many changes a second; reloading the
        // engine for each one freezes the simulation. Coalesce them.
        _dialRebuildTimer ??= Timer(const Duration(milliseconds: 250), () {
          _dialRebuildTimer = null;
          if (mounted) widget.sim.rebuild(widget.board);
        });
      } else {
        widget.sim.rebuild(board);
      }
    }
  }

  Timer? _dialRebuildTimer;

  // ------------------------------------------------------------
  // BOARD LISTENER
  // ------------------------------------------------------------

  @override
  void initState() {
    super.initState();

    _seedParamTracking(); // SIM:
    widget.board.addListener(_onBoardChanged);
    _transformationController.addListener(_reportZoom);
    if (widget.fitOnLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) fitToContent();
      });
    } else {
      // Open where the circuit is. With nothing on the board, open on the
      // middle of the canvas (where new parts are dropped).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        centerOnGrid(
          contentCenterGrid() ??
              Offset(CircuitBoard.gridExtent / 2, CircuitBoard.gridExtent / 2),
        );
      });
    }
  }

  @override
  void didUpdateWidget(covariant CircuitCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.board != widget.board) {
      oldWidget.board.removeListener(_onBoardChanged);

      _seedParamTracking(); // SIM:
      widget.board.addListener(_onBoardChanged);
    }
  }

  @override
  void dispose() {
    _dialRebuildTimer?.cancel();
    widget.board.removeListener(_onBoardChanged);
    _transformationController.removeListener(_reportZoom);
    _marquee.dispose();
    _transformationController.dispose();

    super.dispose();
  }

  void _onBoardChanged() {
    _wireRouteCache.clear(); // SIM: board changed -> routes may be stale
    if (_selectedComponentId != null &&
        !widget.board.components.containsKey(_selectedComponentId)) {
      _selectedComponentId = null;
      widget.onSelectionChanged?.call(null);
    }
    _detailCards.removeWhere((id) => !widget.board.components.containsKey(id));
    _multi.removeWhere((id) => !widget.board.components.containsKey(id));
    _multiNotes.removeWhere((id) => !widget.board.notes.containsKey(id));
    if (_selectedWireId != null &&
        !widget.board.wires.containsKey(_selectedWireId)) {
      _selectedWireId = null;
    }

    if (_selectedWirePin != null &&
        !widget.board.components.containsKey(_selectedWirePin!.componentId)) {
      _selectedWirePin = null;
    }
    _syncParamsToSim(); // SIM:

    final blowMessage = widget.sim.takeBlowMessage();
    if (blowMessage != null && mounted) {
      SoundService.instance.play(Sfx.blown);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(blowMessage),
            backgroundColor: const Color(0xFF8E1B24),
          ),
        );
    }

    if (_selectedWireId != null &&
        !widget.board.wires.containsKey(_selectedWireId)) {
      _selectedWireId = null;
    }
    if (mounted) {
      setState(() {});
    }
  }

  List<_Probe> _collectProbes(WirePainter wirePainter) {
    final probes = <_Probe>[];
    for (final trace in widget.sim.probeTraces) {
      Offset? at;
      if (trace.isWire) {
        at = wirePainter.wireMidpoint(trace.targetId);
      } else {
        final c = widget.board.components[trace.targetId];
        if (c == null) continue;
        if (trace.quantity.kind == ScopeQuantityKind.pinVoltage &&
            trace.quantity.pin < c.def.pins.length) {
          at = c.pinWorldPosition(trace.quantity.pin) * cellSize;
        } else {
          at =
              (c.gridPosition +
                  Offset(c.def.size.width / 2, c.def.size.height / 2)) *
              cellSize;
        }
      }
      if (at == null) continue;
      probes.add(
        _Probe(
          point: at,
          color: kScopeTraceColors[trace.colorSlot % kScopeTraceColors.length],
          slot: trace.colorSlot,
          text: 'CH${trace.colorSlot + 1} ${trace.unit}',
        ),
      );
    }
    return probes;
  }

  // ============================================================
  // TWO-TAP WIRING
  // ============================================================

  /// The painter of the latest build (it owns the routes taps snap to).
  WirePainter? wirePainterForTaps;

  /// Finishes the wire being drawn on the middle of [wireId]: the wire is
  /// split by a junction at the grid point nearest the tap. A tap right at
  /// one end of the wire joins that end's pin instead.
  void _connectPendingToWire(String wireId, Offset tap) {
    final pending = _selectedWirePin;
    final wire = widget.board.wires[wireId];
    if (pending == null || wire == null) return;
    final point = wirePainterForTaps?.snapToWire(wireId, tap);
    if (point == null) {
      final a = widget.board.pinWorldPosition(wire.fromRef) * cellSize;
      final b = widget.board.pinWorldPosition(wire.toRef) * cellSize;
      _onPinTap((tap - a).distance <= (tap - b).distance
          ? wire.fromRef
          : wire.toRef);
      return;
    }
    if (!widget.board.connectPinToWire(pending, wireId, point)) return;
    widget.onTopologyChanged?.call();
    setState(() {
      _selectedWirePin = null;
    });
  }

  void _onPinTap(PinRef pin) {
    // FIRST TAP
    if (_selectedWirePin == null) {
      setState(() {
        _selectedWirePin = pin;
      });

      return;
    }

    final firstPin = _selectedWirePin!;

    // SAME PIN = CANCEL
    if (firstPin == pin) {
      setState(() {
        _selectedWirePin = null;
      });

      return;
    }

    // SECOND TAP = CREATE WIRE
    widget.board.addWire(firstPin, pin);
    widget.onTopologyChanged?.call(); // SIM:

    // Ready for another wire.
    setState(() {
      _selectedWirePin = null;
    });
  }

  // ============================================================
  // COMPONENT SELECTION
  // ============================================================

  // Switch types that get an on-canvas flip button next to the symbol.
  static const Set<String> _flippableSwitchTypes = {
    'spstSwitch',
    'spdtSwitch',
    'dpdtSwitch',
    'analogSwitch',
    'voltageControlledSwitch',
    'currentControlledSwitch',
    'circuitBreaker',
  };

  void _flipSwitch(String id) {
    final component = widget.board.components[id];
    if (component == null) return;
    final type = component.def.engineType;
    if (type == 'spdtSwitch' || type == 'dpdtSwitch') {
      final current =
          ((component.params['position'] as num?)?.toDouble() ?? 0.0) >= 0.5
          ? 1
          : 0;
      widget.board.setComponentParamValue(id, 'position', 1 - current);
    } else {
      widget.board.setComponentParamValue(
        id,
        'closed',
        !(component.params['closed'] == true),
      );
    }
  }

  // Holding a part or wire for [_holdToPlot] sends it to the scope.
  // Double-tapping does nothing special (it just selects, like a tap).
  static const Duration _holdToPlot = Duration(seconds: 1);
  String? _panelFor; // 'c:<id>' or 'w:<id>' while its panel is open
  // Set when a hold fired; the tap that follows the release is ignored.
  bool _holdFired = false;

  /// The parameter being turned with the on-canvas dial, if any.
  ({String id, String key, String unit, double start})? _dial;
  bool _dialUndoRecorded = false;
  bool _dialLocked = false; // locked dial stays open while selecting others
  Offset _dialShift = Offset.zero; // drag offset of the floating dial

  void _openDial(String key, String unit) {
    final id = _selectedComponentId;
    final c = id == null ? null : widget.board.components[id];
    final v = c?.params[key];
    if (c == null || v is! num) return;
    setState(() {
      _panelFor = null; // hide the panel; the part stays selected
      _dial = (id: c.id, key: key, unit: unit, start: v.toDouble());
      _dialUndoRecorded = false;
      _dialShift = Offset.zero;
      _dialLocked = false;
    });
  }

  void _closeDial() {
    if (_dialRebuildTimer != null) {
      _dialRebuildTimer!.cancel();
      _dialRebuildTimer = null;
      widget.sim.rebuild(widget.board);
    }
    setState(() {
      _dial = null;
      _dialLocked = false;
    });
  }

  void _selectComponent(String id) {
    if (_dial != null && _dial!.id != id && !_dialLocked) _dial = null;
    if (_holdFired) {
      _holdFired = false;
      return;
    }
    setState(() {
      _multi.clear();
      _multiNotes.clear();
      _selectedComponentId = id;
      _selectedWireId = null;
      _panelFor = 'c:$id';
    });

    widget.onSelectionChanged?.call(id);
  }

  void _deselectComponent() {
    setState(() {
      if (!_dialLocked) _dial = null;
      _panelFor = null;
      _selectedComponentId = null;
    });

    widget.onSelectionChanged?.call(null);
  }

  /// Tap targets over hand-operated digital inputs on a read-only board.
  List<Widget> _readOnlyInputTargets() {
    final sim = widget.sim;
    if (!sim.showsLogic) return const [];
    return [
      for (final c in widget.board.components.values)
        if (sim.floatingToggleLabel(c) != null)
          Builder(
            builder: (context) {
              final w = c.def.size.width * cellSize;
              final h = c.def.size.height * cellSize;
              final odd = ((c.rotationQuarterTurns % 4) + 4) % 2 == 1;
              final cx = c.gridPosition.dx * cellSize + w / 2;
              final cy = c.gridPosition.dy * cellSize + h / 2;
              final ew = odd ? h : w;
              final eh = odd ? w : h;
              return Positioned(
                left: cx - ew / 2,
                top: cy - eh / 2,
                width: ew,
                height: eh,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => sim.pressFloatingToggle(c, widget.board),
                ),
              );
            },
          ),
    ];
  }

  void _handleBackgroundTap() {
    setState(() {
      _multi.clear();
      _multiNotes.clear();
      widget.onSelectionChanged?.call(null);
      if (!_dialLocked) _dial = null;
      _panelFor = null;
      _selectedComponentId = null;
      _selectedWireId = null;
      _selectedWirePin = null;
    });

    widget.onBackgroundTap?.call();
  }

  void _deleteSelectedComponent() {
    final id = _selectedComponentId;
    if (id == null) return;
    widget.board.removeComponent(id);
    widget.onTopologyChanged?.call(); // SIM:
    setState(() {
      _selectedComponentId = null;
    });
  }

  void _rotateSelectedComponent() {
    final id = _selectedComponentId;
    if (id == null) return;
    widget.board.rotateComponent(id);
  }

  void _mirrorSelectedComponent() {
    final id = _selectedComponentId;
    if (id == null) return;
    widget.board.flipComponent(id);
  }

  // ============================================================
  // COMPONENT MOVEMENT
  // ============================================================

  void _startMove(String componentId) {
    final component = widget.board.components[componentId];

    if (component == null) {
      return;
    }

    // Dragging one part of a box selection moves the whole selection.
    if (_multi.contains(componentId) && _multi.length + _multiNotes.length > 1) {
      _groupStarts = {
        for (final id in _multi)
          if (widget.board.components[id] != null)
            id: widget.board.components[id]!.gridPosition,
      };
      _groupNoteStarts = {
        for (final id in _multiNotes)
          if (widget.board.notes[id] != null)
            id: widget.board.notes[id]!.position,
      };
      widget.board.beginComponentDrag();
      _moveAccumulatedPixels = Offset.zero;
      return;
    }
    if (_multi.isNotEmpty || _multiNotes.isNotEmpty) {
      setState(() {
        _multi.clear();
        _multiNotes.clear();
      });
    }

    _movingComponentId = componentId;
    widget.board.beginComponentDrag();

    _moveStartGridPos = component.gridPosition;

    _moveAccumulatedPixels = Offset.zero;
  }

  void _updateMove(Offset pixelDelta) {
    final gs = _groupStarts;
    if (gs != null) {
      _moveAccumulatedPixels += pixelDelta;
      widget.board.previewGroupDrag(
        gs,
        _groupNoteStarts ?? const {},
        _moveAccumulatedPixels / cellSize,
      );
      return;
    }
    final id = _movingComponentId;

    final start = _moveStartGridPos;

    if (id == null || start == null) {
      return;
    }

    _moveAccumulatedPixels += pixelDelta;

    final newGridPosition = start + (_moveAccumulatedPixels / cellSize);

    widget.board.previewComponentDrag(id, newGridPosition);
  }

  void _endMove() {
    final gs = _groupStarts;
    if (gs != null) {
      final ok = widget.board.finishGroupDrag(gs, _groupNoteStarts ?? const {});
      _groupStarts = null;
      _groupNoteStarts = null;
      _moveAccumulatedPixels = Offset.zero;
      if (!ok && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('No room there, the parts went back.'),
              duration: Duration(milliseconds: 1600),
            ),
          );
      }
      return;
    }
    final id = _movingComponentId;

    if (id != null) {
      widget.board.finishComponentDrag(id, snapToGrid: widget.snapToGrid);
    }

    _movingComponentId = null;

    _moveStartGridPos = null;

    _moveAccumulatedPixels = Offset.zero;
  }

  // ============================================================
  // BOX SELECTION (drag a box on empty canvas, like cropping)
  //
  //   * Desktop mouse: drag on empty space = box. Middle button, or Space +
  //     drag, pans. Wheel pans, Ctrl/Cmd + wheel zooms. Right click opens a
  //     menu.
  //   * Phone / tablet: the "Select" button turns the next drag on empty
  //     space into a box (one finger still pans otherwise).
  //
  // Selected parts move together when one of them is dragged.
  // ============================================================

  /// Wheel scrolls the canvas (Figma style). Set true to make the plain
  /// wheel zoom instead; Ctrl/Cmd + wheel then pans.
  static const bool _wheelZooms = false;

  static bool get _isDesktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;

  final Set<String> _multi = <String>{};
  final Set<String> _multiNotes = <String>{};

  /// The box being dragged, in canvas pixels.
  final ValueNotifier<Rect?> _marquee = ValueNotifier<Rect?>(null);
  Offset? _marqueeStart;
  int? _marqueePointer;
  int? _panPointer;
  bool _selectMode = false;
  double _trackpadScale = 1.0;
  Offset _lastPointerScene = Offset.zero;

  Map<String, Offset>? _groupStarts;
  Map<String, Offset>? _groupNoteStarts;

  CircuitClip? _clip;

  bool get hasMultiSelection => _multi.isNotEmpty || _multiNotes.isNotEmpty;

  bool get hasClipboard => _clip != null && !_clip!.isEmpty;

  /// True when something can be copied, duplicated or deleted.
  bool get hasSelection =>
      hasMultiSelection ||
      _selectedComponentId != null ||
      _selectedWireId != null;

  Set<String> _activeParts() => hasMultiSelection
      ? {..._multi}
      : (_selectedComponentId != null ? {_selectedComponentId!} : <String>{});

  bool get _manualView => _isDesktop && !widget.readOnly;

  // ---- view (pan / zoom done by hand on desktop) -----------------------

  void _reportZoom() => widget.info?.update(
    zoom: _transformationController.value.getMaxScaleOnAxis(),
  );

  void _reportSelection() {
    final info = widget.info;
    if (info == null) return;
    final n = hasMultiSelection
        ? _multi.length + _multiNotes.length
        : (_selectedComponentId != null || _selectedWireId != null ? 1 : 0);
    if (n != info.selection) {
      // Not during build: the status bar listens to this.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) info.update(selection: n);
      });
    }
  }

  void _applyView(Matrix4 m) {
    final box = _viewportKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      final s = m.getMaxScaleOnAxis();
      const keep = 160.0;
      final tx = m
          .getTranslation()
          .x
          .clamp(keep - canvasSize * s, box.size.width - keep)
          .toDouble();
      final ty = m
          .getTranslation()
          .y
          .clamp(keep - canvasSize * s, box.size.height - keep)
          .toDouble();
      m.setEntry(0, 3, tx);
      m.setEntry(1, 3, ty);
    }
    _transformationController.value = m;
  }

  void _panBy(Offset d) {
    final t = Matrix4.translationValues(d.dx, d.dy, 0);
    _applyView(t * _transformationController.value);
  }

  void _zoomAt(Offset focal, double factor) {
    final m = _transformationController.value;
    final cur = m.getMaxScaleOnAxis();
    final next = (cur * factor).clamp(0.2, 5.0).toDouble();
    final f = next / cur;
    if ((f - 1).abs() < 1e-6) return;
    final z =
        Matrix4.translationValues(focal.dx, focal.dy, 0) *
        Matrix4.diagonal3Values(f, f, 1) *
        Matrix4.translationValues(-focal.dx, -focal.dy, 0);
    _applyView(z * m);
  }

  /// Zoom buttons / keys: zoom about the middle of the view.
  void zoomBy(double factor) {
    final box = _viewportKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    _zoomAt(box.size.center(Offset.zero), factor);
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (!_manualView || e is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (ev) {
      final se = ev as PointerScrollEvent;
      final mod =
          HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      if (mod != _wheelZooms) {
        _zoomAt(se.localPosition, exp(-se.scrollDelta.dy / 300));
      } else if (HardwareKeyboard.instance.isShiftPressed) {
        _panBy(Offset(-(se.scrollDelta.dy + se.scrollDelta.dx), 0));
      } else {
        _panBy(Offset(-se.scrollDelta.dx, -se.scrollDelta.dy));
      }
    });
  }

  void _onPanZoomStart(PointerPanZoomStartEvent e) => _trackpadScale = 1.0;

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent e) {
    if (!_manualView) return;
    final factor = e.scale / _trackpadScale;
    _trackpadScale = e.scale;
    if ((factor - 1).abs() > 1e-4) _zoomAt(e.localPosition, factor);
    if (e.panDelta != Offset.zero) _panBy(e.panDelta);
  }

  // ---- pointer: box, pan, right click ---------------------------------

  /// True when no part, pin or wire is under [scene] (canvas pixels).
  bool _isEmptySpot(Offset scene) {
    final g = scene / cellSize;
    for (final c in widget.board.components.values) {
      final r = widget.board.componentRect(c.id);
      if (r == null) continue;
      final hit = c.def.isJunction
          ? (r.center - g).distance < 0.8
          : r.inflate(0.8).contains(g);
      if (hit) return false;
    }
    // A note (text box) is not empty space: dragging it must move the note,
    // not start a box selection or pan the view.
    for (final n in widget.board.notes.values) {
      if (noteRectFor(n, cellSize).inflate(4).contains(scene)) return false;
    }
    return wirePainterForTaps?.hitTestWire(scene) == null;
  }

  String? _partAt(Offset scene) {
    final g = scene / cellSize;
    String? found;
    for (final c in widget.board.components.values) {
      final r = widget.board.componentRect(c.id);
      if (r == null) continue;
      final hit = c.def.isJunction
          ? (r.center - g).distance < 0.8
          : r.inflate(0.4).contains(g);
      if (hit) found = c.id;
    }
    return found;
  }

  void _onPointerDown(PointerDownEvent e) {
    if (widget.readOnly) return;
    final scene = _transformationController.toScene(e.localPosition);
    _lastPointerScene = scene;
    if (e.kind == PointerDeviceKind.mouse) {
      if (e.buttons == kSecondaryMouseButton) {
        _showContextMenu(e.position, scene);
        return;
      }
      if (e.buttons == kMiddleMouseButton ||
          (e.buttons == kPrimaryMouseButton &&
              HardwareKeyboard.instance.isLogicalKeyPressed(
                LogicalKeyboardKey.space,
              ))) {
        _panPointer = e.pointer;
        return;
      }
      if (e.buttons == kPrimaryMouseButton && _isEmptySpot(scene)) {
        _marqueePointer = e.pointer;
        _marqueeStart = scene;
      }
      return;
    }
    // Finger or pen.
    if (_selectMode) {
      if (_marqueePointer == null && _isEmptySpot(scene)) {
        _marqueePointer = e.pointer;
        _marqueeStart = scene;
      }
    } else if (_isDesktop && _isEmptySpot(scene)) {
      _panPointer = e.pointer; // touch screen on a desktop
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (e.pointer == _panPointer) {
      _panBy(e.delta);
      return;
    }
    final start = _marqueeStart;
    if (e.pointer == _marqueePointer && start != null) {
      final now = _transformationController.toScene(e.localPosition);
      if (_marquee.value == null && (now - start).distance < 6) return;
      _marquee.value = Rect.fromPoints(start, now);
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    if (e.pointer == _panPointer) _panPointer = null;
    if (e.pointer == _marqueePointer) _finishMarquee();
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (e.pointer == _panPointer) _panPointer = null;
    if (e.pointer == _marqueePointer) {
      _marquee.value = null;
      _marqueeStart = null;
      _marqueePointer = null;
    }
  }

  void _finishMarquee() {
    final r = _marquee.value;
    _marquee.value = null;
    _marqueeStart = null;
    _marqueePointer = null;
    if (r == null) return;
    final hit = widget.board.itemsInRect(
      Rect.fromLTRB(
        r.left / cellSize,
        r.top / cellSize,
        r.right / cellSize,
        r.bottom / cellSize,
      ),
    );
    if (_selectMode) setState(() => _selectMode = false);
    _applyMultiSelection(hit.parts, hit.notes);
  }

  void _applyMultiSelection(Set<String> parts, Set<String> notes) {
    if (parts.length == 1 && notes.isEmpty) {
      _holdFired = false;
      _selectComponent(parts.first);
      return;
    }
    setState(() {
      _multi
        ..clear()
        ..addAll(parts);
      _multiNotes
        ..clear()
        ..addAll(notes);
      _selectedComponentId = null;
      _selectedWireId = null;
      _selectedWirePin = null;
      _panelFor = null;
      if (!_dialLocked) _dial = null;
    });
    widget.onSelectionChanged?.call(null);
  }

  // ---- actions (buttons, keys and the right-click menu) -----------------

  void selectAll() {
    if (widget.readOnly) return;
    _applyMultiSelection(
      widget.board.components.keys.toSet(),
      widget.board.notes.keys.toSet(),
    );
  }

  void clearSelection() {
    setState(() {
      _multi.clear();
      _multiNotes.clear();
      _selectMode = false;
      if (!_dialLocked) _dial = null;
      _panelFor = null;
      _selectedComponentId = null;
      _selectedWireId = null;
      _selectedWirePin = null;
    });
    widget.onSelectionChanged?.call(null);
  }

  void deleteSelection() {
    if (widget.readOnly) return;
    if (hasMultiSelection) {
      widget.board.removeItems(_multi, _multiNotes);
      setState(() {
        _multi.clear();
        _multiNotes.clear();
      });
      widget.onTopologyChanged?.call();
    } else if (_selectedComponentId != null) {
      _deleteSelectedComponent();
    } else if (_selectedWireId != null) {
      _deleteSelectedWire();
    }
  }

  bool copySelection() {
    final clip = widget.board.copyItems(_activeParts(), _multiNotes);
    if (clip == null) return false;
    _clip = clip;
    return true;
  }

  void cutSelection() {
    if (widget.readOnly || !copySelection()) return;
    deleteSelection();
  }

  /// Pastes at [at] (grid units, top-left of the group) or, with no spot,
  /// at the mouse (desktop) or the middle of the view (touch).
  void paste({Offset? at}) {
    final clip = _clip;
    if (widget.readOnly || clip == null || clip.isEmpty) return;
    at ??= _isDesktop
        ? _lastPointerScene / cellSize
        : visibleCanvasCenterGrid() - const Offset(2, 2);
    final res = widget.board.pasteClip(clip, at: at);
    if (res == null) {
      _toast('No room to paste here.');
      return;
    }
    widget.onTopologyChanged?.call();
    _applyMultiSelection(res.parts, res.notes);
  }

  void duplicateSelection() {
    if (widget.readOnly) return;
    final clip = widget.board.copyItems(_activeParts(), _multiNotes);
    if (clip == null) return;
    final res = widget.board.pasteClip(clip);
    if (res == null) {
      _toast('No room to duplicate here.');
      return;
    }
    widget.onTopologyChanged?.call();
    _applyMultiSelection(res.parts, res.notes);
  }

  /// Rotates the selected part (a single part only).
  void rotateSelection() {
    if (widget.readOnly || hasMultiSelection) return;
    _rotateSelectedComponent();
  }

  void mirrorSelection() {
    if (widget.readOnly || hasMultiSelection) return;
    final c = _selectedComponentId == null
        ? null
        : widget.board.components[_selectedComponentId];
    if (c != null && isTransistorPart(c)) _mirrorSelectedComponent();
  }

  /// Arrow keys: move the selection by whole grid cells.
  void nudge(int dx, int dy) {
    if (widget.readOnly) return;
    final parts = _activeParts();
    if (parts.isEmpty && _multiNotes.isEmpty) return;
    final starts = {
      for (final id in parts)
        if (widget.board.components[id] != null)
          id: widget.board.components[id]!.gridPosition,
    };
    final noteStarts = {
      for (final id in _multiNotes)
        if (widget.board.notes[id] != null) id: widget.board.notes[id]!.position,
    };
    widget.board.beginComponentDrag();
    widget.board.previewGroupDrag(
      starts,
      noteStarts,
      Offset(dx.toDouble(), dy.toDouble()),
    );
    widget.board.finishGroupDrag(starts, noteStarts);
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _showContextMenu(Offset global, Offset scene) async {
    final partId = _partAt(scene);
    final wireId = partId == null ? wirePainterForTaps?.hitTestWire(scene) : null;

    // Right-clicking something that is not selected selects it first.
    if (partId != null && !_multi.contains(partId)) {
      _holdFired = false;
      _selectComponent(partId);
    } else if (wireId != null) {
      _holdFired = false;
      _selectWire(wireId);
    }

    final mod = defaultTargetPlatform == TargetPlatform.macOS ? '⌘' : 'Ctrl+';
    PopupMenuEntry<String> item(String value, String label, [String? keys]) {
      return PopupMenuItem<String>(
        value: value,
        height: 38,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 200),
          child: Row(
            children: [
              Expanded(child: Text(label)),
              if (keys != null)
                Text(
                  keys,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF7C8798)),
                ),
            ],
          ),
        ),
      );
    }

    final board = widget.board;
    final single = _selectedComponentId == null
        ? null
        : board.components[_selectedComponentId];
    final entries = <PopupMenuEntry<String>>[];
    if (hasMultiSelection) {
      entries.addAll([
        item('copy', 'Copy', '${mod}C'),
        item('cut', 'Cut', '${mod}X'),
        item('dup', 'Duplicate', '${mod}D'),
        const PopupMenuDivider(),
        item('delete', 'Delete', 'Del'),
      ]);
    } else if (single != null && partId != null) {
      entries.addAll([
        item('rotate', 'Rotate', 'R'),
        if (isTransistorPart(single)) item('mirror', 'Flip', 'H'),
        const PopupMenuDivider(),
        item('copy', 'Copy', '${mod}C'),
        item('cut', 'Cut', '${mod}X'),
        item('dup', 'Duplicate', '${mod}D'),
        const PopupMenuDivider(),
        if (widget.onInspect != null) item('scope', 'Show on scope'),
        item('delete', 'Delete', 'Del'),
      ]);
    } else if (_selectedWireId != null && wireId != null) {
      entries.addAll([
        if (widget.onInspect != null) item('scope', 'Show on scope'),
        item('delete', 'Delete wire', 'Del'),
      ]);
    } else {
      entries.addAll([
        item('paste', 'Paste', '${mod}V'),
        item('all', 'Select all', '${mod}A'),
        const PopupMenuDivider(),
        item('label', 'Add text label'),
        item('fit', 'Fit circuit to view'),
      ]);
    }

    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(global.dx, global.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: entries,
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'copy':
        copySelection();
      case 'cut':
        cutSelection();
      case 'dup':
        duplicateSelection();
      case 'delete':
        deleteSelection();
      case 'rotate':
        rotateSelection();
      case 'mirror':
        mirrorSelection();
      case 'paste':
        paste(at: scene / cellSize);
      case 'all':
        selectAll();
      case 'label':
        board.addNote(scene / cellSize);
        setState(() {});
      case 'fit':
        fitToContent();
      case 'scope':
        widget.onInspect?.call(
          componentId: single != null && partId != null ? single.id : null,
          wireId: wireId,
        );
    }
  }

  void _selectWire(String id) {
    if (_holdFired) {
      _holdFired = false;
      return;
    }
    setState(() {
      widget.onSelectionChanged?.call(null);
      _panelFor = 'w:$id';
      _multi.clear();
      _multiNotes.clear();
      _selectedWireId = id;
      _selectedComponentId = null;
      _selectedWirePin = null;
    });
  }

  void _deleteSelectedWire() {
    final id = _selectedWireId;
    if (id == null) return;

    widget.board.removeWire(id);
    widget.onTopologyChanged?.call();

    setState(() {
      _selectedWireId = null;
      _selectedWirePin = null;
    });
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    _reportSelection();
    final wirePainter = WirePainter(
      board: widget.board,
      cellSize: cellSize,
      sim: widget.sim,
      routeCache: _wireRouteCache,
      selectedWireId: _selectedWireId,
      options: widget.displayOptions,
    );
    wirePainterForTaps = wirePainter;

    final selectedComponent = _selectedComponentId == null
        ? null
        : widget.board.components[_selectedComponentId];

    final selectedWire = _selectedWireId == null
        ? null
        : widget.board.wires[_selectedWireId];
    final panelComponent =
        !widget.readOnly &&
            selectedComponent != null &&
            _panelFor == 'c:${selectedComponent.id}'
        ? selectedComponent
        : null;
    final panelWire =
        !widget.readOnly &&
            selectedWire != null &&
            _panelFor == 'w:${selectedWire.id}'
        ? selectedWire
        : null;

    final dial = _dial;
    final dialComponent = dial == null
        ? null
        : widget.board.components[dial.id];
    if (dial != null && dialComponent == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _dial = null;
            _dialLocked = false;
          });
        }
      });
    }

    return Stack(
      children: [
        ColoredBox(
          color: const Color(0xFF0B0E13),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerHover: (e) => widget.info?.update(
              hover: _transformationController.toScene(e.localPosition) / cellSize,
            ),
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            onPointerSignal: _onPointerSignal,
            onPointerPanZoomStart: _onPanZoomStart,
            onPointerPanZoomUpdate: _onPanZoomUpdate,
            child: InteractiveViewer(
            key: _viewportKey,
            transformationController: _transformationController,
            // Desktop: the mouse draws the selection box, so panning and
            // zooming are done by _onPointer* above. Select mode (touch)
            // keeps pinch zoom but no one-finger pan.
            panEnabled: !_manualView && !_selectMode,
            scaleEnabled: !_manualView,
            minScale: 0.2,
            maxScale: 5.0,
            constrained: false,
            boundaryMargin: const EdgeInsets.all(500),
            child: SizedBox(
              width: canvasSize,
              height: canvasSize,
              child: Stack(
                children: [
                  IgnorePointer(
              ignoring: widget.readOnly,
              child: SizedBox(
              width: canvasSize,
              height: canvasSize,
              child: Stack(
                children: [
                  // GRID
                  CustomPaint(
                    size: const Size(canvasSize, canvasSize),
                    painter: CircuitGrid(gridType: widget.gridType),
                  ),

                  // WIRES
                  IgnorePointer(
                    child: CustomPaint(
                      size: const Size(canvasSize, canvasSize),
                      painter: wirePainter,
                    ),
                  ),

                  // WIRE SELECTION + BACKGROUND DESELECTION
                  _HoldDetector(
                    duration: _holdToPlot,
                    onPress: () => _holdFired = false,
                    canStart: (p) => wirePainter.hitTestWire(p) != null,
                    onHold: (p) {
                      final wireId = wirePainter.hitTestWire(p);
                      if (wireId != null) {
                        _holdFired = true;
                        widget.onInspect?.call(wireId: wireId);
                      }
                    },
                    child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: (details) {
                      final wireId = wirePainter.hitTestWire(
                        details.localPosition,
                      );

                      if (wireId != null) {
                        if (_selectedWirePin != null) {
                          // A wire is being drawn from a pin: finish it on
                          // this wire.
                          _connectPendingToWire(wireId, details.localPosition);
                        } else {
                          _selectWire(wireId);
                        }
                      } else {
                        _handleBackgroundTap();
                      }
                    },
                    child: const SizedBox(
                      width: canvasSize,
                      height: canvasSize,
                    ),
                  ),
                  ),

                  // COMPONENTS
                  for (final component in [
                    ...widget.board.components.values.where(
                      (c) => c.id != _movingComponentId,
                    ),
                    ...widget.board.components.values.where(
                      (c) => c.id == _movingComponentId,
                    ),
                  ])
                    _PlacedComponentWidget(
                      key: ValueKey(component.id),
                      component: component,
                      sim: widget.sim,
                      cellSize: cellSize,
                      selectedWirePin: _selectedWirePin,
                      isSelected:
                          component.id == _selectedComponentId ||
                          _multi.contains(component.id),
                      isCollisionTarget:
                          _movingComponentId != null &&
                          widget.board
                              .collidingComponentIds(_movingComponentId!)
                              .contains(component.id),
                      onTap: () {
                        _selectComponent(component.id);
                        // Digital inputs (toggle switch, 4-bit input) are
                        // operated by tapping the part itself.
                        if (widget.sim.floatingToggleLabel(component) != null) {
                          widget.sim.pressFloatingToggle(
                            component,
                            widget.board,
                          );
                        }
                      },
                      onPress: () => _holdFired = false,
                      onHold: () {
                        _holdFired = true;
                        widget.onInspect?.call(componentId: component.id);
                      },
                      holdDuration: _holdToPlot,
                      onFlip:
                          _flippableSwitchTypes.contains(
                            component.def.engineType,
                          )
                          ? () => _flipSwitch(component.id)
                          : null,
                      onPinTap: (pinIndex) {
                        _onPinTap(PinRef(component.id, pinIndex));
                      },
                      onMoveStart: () {
                        _startMove(component.id);
                      },
                      onMoveUpdate: _updateMove,
                      onMoveEnd: _endMove,
                    ),

                  // NAME / VALUE LABELS: placed together so no two labels (or a
                  // label and a note / another part) ever overlap.
                  _LabelLayer(
                    board: widget.board,
                    sim: widget.sim,
                    cellSize: cellSize,
                    selectedId: _selectedComponentId,
                    collidingIds: _movingComponentId == null
                        ? const <String>{}
                        : widget.board
                              .collidingComponentIds(_movingComponentId!)
                              .toSet(),
                  ),

                  // DIGITAL INPUT SWITCHES: flip toggles right on the canvas.
                  _InputSwitches(
                    board: widget.board,
                    sim: widget.sim,
                    cellSize: cellSize,
                  ),

                  // KEYPAD: click the keys with the mouse while running.
                  _KeypadPads(
                    board: widget.board,
                    sim: widget.sim,
                    cellSize: cellSize,
                  ),

                  // TEXT LABELS: free notes describing the circuit
                  for (final note in widget.board.notes.values)
                    _NoteWidget(
                      key: ValueKey('note-${note.id}'),
                      note: note,
                      board: widget.board,
                      cellSize: cellSize,
                      readOnly: widget.readOnly,
                    ),

                  // TRANSISTOR DETAIL CARDS: live operating point, drawn on the
                  // canvas beside the part (opened from its properties panel).
                  for (final id in _detailCards)
                    if (widget.board.components[id] != null)
                      _TransistorCard(
                        key: ValueKey('tcard-$id'),
                        component: widget.board.components[id]!,
                        sim: widget.sim,
                        board: widget.board,
                        cellSize: cellSize,
                        onClose: () => setState(() => _detailCards.remove(id)),
                      ),

                  // OSCILLOSCOPE PROBES: mark every wire / part that is
                  // being plotted, in the colour of its scope channel.
                  IgnorePointer(
                    child: ListenableBuilder(
                      listenable: Listenable.merge([widget.sim, widget.board]),
                      builder: (context, _) => CustomPaint(
                        size: const Size(canvasSize, canvasSize),
                        painter: _ProbePainter(_collectProbes(wirePainter)),
                      ),
                    ),
                  ),

                  // BOX SELECTION: outline of the chosen group, and the box
                  // being dragged.
                  if (hasMultiSelection)
                    IgnorePointer(
                      child: CustomPaint(
                        size: const Size(canvasSize, canvasSize),
                        painter: _GroupSelectionPainter(
                          board: widget.board,
                          parts: _multi,
                          notes: _multiNotes,
                          cell: cellSize,
                        ),
                      ),
                    ),
                  IgnorePointer(
                    child: ValueListenableBuilder<Rect?>(
                      valueListenable: _marquee,
                      builder: (context, r, _) => r == null
                          ? const SizedBox.shrink()
                          : CustomPaint(
                              size: const Size(canvasSize, canvasSize),
                              painter: _MarqueePainter(r),
                            ),
                    ),
                  ),
                ],
              ),
            ),
            ),
                  // A read-only board (lesson window) still lets the learner
                  // flip digital inputs; only those parts take touches.
                  if (widget.readOnly) ..._readOnlyInputTargets(),
                ],
              ),
            ),
          ),
          ),
        ),

        // BOX SELECTION: actions for the chosen group.
        if (!widget.readOnly && hasMultiSelection)
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Center(
              child: _SelectionBar(
                count: _multi.length + _multiNotes.length,
                onCopy: copySelection,
                onDuplicate: duplicateSelection,
                onDelete: deleteSelection,
                onClose: clearSelection,
              ),
            ),
          ),

        // Touch: turn the next drag on empty space into a selection box.
        if (!widget.readOnly && !_isDesktop)
          Positioned(
            left: 12,
            bottom: 12,
            child: Tooltip(
              message: 'Select several parts',
              child: Material(
                color: _selectMode
                    ? const Color(0xFF5B93FF)
                    : const Color(0xE61A1F29),
                shape: const CircleBorder(),
                elevation: 3,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () {
                    setState(() => _selectMode = !_selectMode);
                    if (_selectMode) {
                      _toast('Drag on empty space to select parts.');
                    }
                  },
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      Icons.highlight_alt,
                      size: 22,
                      color: _selectMode
                          ? const Color(0xFF06142E)
                          : const Color(0xFFE7ECF2),
                    ),
                  ),
                ),
              ),
            ),
          ),

        // DOWNWARD SELECTION PANEL
        AnimatedPositioned(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          left: widget.dockedPanel ? null : 0,
          right: widget.dockedPanel
              ? (panelComponent != null || panelWire != null ? 0 : -320)
              : 0,
          // Docked: starts below the round AI button in the corner.
          top: widget.dockedPanel ? widget.dockedPanelTop : null,
          bottom: widget.dockedPanel
              ? 0
              : (panelComponent != null || panelWire != null ? 0 : -260),
          width: widget.dockedPanel ? 320 : null,
          child: panelComponent != null
              ? _SlideHost(
                  key: ValueKey('slide-${panelComponent.id}'),
                  builder: (onSlide) => ComponentPropertiesPanel(
                  key: ValueKey(panelComponent.id),
                  onSlide: widget.dockedPanel ? null : onSlide,
                  docked: widget.dockedPanel,
                  board: widget.board,
                  component: panelComponent,
                  sim: widget.sim,
                  onClose: _deselectComponent,
                  onDelete: _deleteSelectedComponent,
                  onRotate: _rotateSelectedComponent,
                  onMirror: isTransistorPart(panelComponent)
                      ? _mirrorSelectedComponent
                      : null,
                  onDial: _openDial,
                  detailsShown: _detailCards.contains(panelComponent.id),
                  onToggleDetails: isTransistorPart(panelComponent)
                      ? () => setState(() {
                          final id = panelComponent.id;
                          if (!_detailCards.remove(id)) _detailCards.add(id);
                        })
                      : null,
                  ),
                )
              : panelWire != null
              ? _SlideHost(
                  key: ValueKey('slide-${panelWire.id}'),
                  builder: (onSlide) => ComponentPropertiesPanel(
                  key: ValueKey(panelWire.id),
                  onSlide: widget.dockedPanel ? null : onSlide,
                  docked: widget.dockedPanel,
                  board: widget.board,
                  wire: panelWire,
                  sim: widget.sim,
                  onClose: () {
                    setState(() {
                      _panelFor = null;
                      _selectedWireId = null;
                    });
                  },
                  onDelete: _deleteSelectedWire,
                  onRotate: _rotateSelectedComponent,
                  ),
                )
              : const SizedBox.shrink(),
        ),

        // Circular slider for live value changes (panel hidden meanwhile).
        if (dial != null && dialComponent != null)
          Positioned(
            // Moved by really repositioning the box (not Transform), so the
            // lock, check and knob stay tappable wherever the dial is put.
            left: _dialShift.dx,
            right: -_dialShift.dx,
            bottom: max(0.0, 16 - _dialShift.dy),
            child: Center(
              child: Padding(
                padding: EdgeInsets.zero,
                child: ParamDial(
                key: ValueKey('dial:${dial.id}:${dial.key}'),
                onMove: (d) => setState(() {
                  final n = _dialShift + d;
                  _dialShift = Offset(n.dx, min(n.dy, 16.0));
                }),
                initialLocked: _dialLocked,
                onLockChanged: (v) => setState(() => _dialLocked = v),
                title: dialComponent.label,
                paramName: dial.key,
                unit: dial.unit,
                value: dial.start,
                linear: const {
                  'position',
                  'coupling',
                  'dutyCycle',
                }.contains(dial.key),
                onDragStart: () {},
                onChanged: (v) {
                  widget.board.setComponentParamLive(
                    dial.id,
                    dial.key,
                    v,
                    recordUndo: !_dialUndoRecorded,
                  );
                  _dialUndoRecorded = true;
                },
                onDone: _closeDial,
              ),
              ),
            ),
          ),
      ],
    );
  }
}

// ==================================================================
// PLACED COMPONENT  (unchanged)
// ==================================================================

class _AnimatedComponentSymbol extends StatefulWidget {
  const _AnimatedComponentSymbol({
    required this.component,
    required this.sim,
    required this.size,
    required this.strokeColor,
  });

  final PlacedComponent component;
  final SimView sim;
  final Size size;
  final Color strokeColor;

  @override
  State<_AnimatedComponentSymbol> createState() =>
      _AnimatedComponentSymbolState();
}

class _AnimatedComponentSymbolState extends State<_AnimatedComponentSymbol>
    with TickerProviderStateMixin {
  AnimationController? _rotor;
  AnimationController? _ledPulse;

  static const _ledColors = <Color>[
    Color(0xFFFF3B30),
    Color(0xFFFF9500),
    Color(0xFFFFCC00),
    Color(0xFF34C759),
    Color(0xFF007AFF),
    Color(0xFFFFFFFF),
  ];

  bool get _isMotor =>
      widget.component.def.engineType == 'dcMotor' ||
      widget.component.def.engineType == 'acMotor';
  bool get _isLed => widget.component.def.engineType == 'led';
  bool get _isLogic => widget.sim.isLogicPart(widget.component);
  bool get _needsSimulationUpdates =>
      _isMotor || _isLed || _isLogic;

  /// Last pin levels drawn (digital parts), to repaint only on change.
  List<int>? _lastLevels;

  static bool _sameLevels(List<int>? a, List<int>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // LED conventional current is positive from anode to cathode. Reverse
  // leakage must not illuminate the LED.
  double get _current =>
      widget.sim.currentThroughComponent(widget.component) ?? 0.0;

  /// Like a real 5 mm indicator LED: nothing visible below about half a
  /// milliamp, then brightness rises in step with the current up to the usual
  /// 20 mA rating.
  static const double kLedLightThreshold = 5e-4;
  static const double kLedFullBrightness = 0.008;

  double get _forwardLedCurrent {
    final c =
        widget.sim.displayCurrentThroughComponent(widget.component) ?? 0.0;
    return c > kLedLightThreshold ? c : 0.0;
  }

  /// +1 / -1: direction of the rotor animation (sign of the real speed).
  double _spinDir = 1.0;

  void _syncAnimation() {
    final rotor = _rotor;
    if (_isMotor && rotor != null) {
      final omega = widget.sim.motorSpeedRadPerSec(widget.component);
      double rps;
      if (omega != null) {
        rps = widget.sim.running ? omega.abs() / (2 * pi) : 0.0;
        if (omega.abs() > 1e-3) _spinDir = omega < 0 ? -1.0 : 1.0;
      } else {
        final i = _current;
        rps = (widget.sim.running &&
                i.abs() > minimumOf(widget.component, 'minCurrent', 0.005))
            ? 1.0 + i.abs() * 2.0
            : 0.0;
        if (i.abs() > 1e-6) _spinDir = i < 0 ? -1.0 : 1.0;
      }
      if (rps > 0.05) {
        // Real speed can be thousands of rpm, which a 60 fps animation
        // cannot show without aliasing, so the on-screen spin is compressed
        // (log scale, capped at 4 rev/s). The rpm label shows the true value.
        final visual = (0.5 + 0.9 * log(1.0 + rps)).clamp(0.5, 4.0);
        rotor.duration = Duration(milliseconds: (1000.0 / visual).round());
        if (!rotor.isAnimating) rotor.repeat();
      } else if (rotor.isAnimating) {
        rotor.stop();
      }
    }

    final pulse = _ledPulse;
    if (_isLed &&
        pulse != null &&
        widget.sim.running &&
        _forwardLedCurrent > 0) {
      if (!pulse.isAnimating) pulse.repeat(reverse: true);
    } else if (pulse != null && pulse.isAnimating) {
      pulse.stop();
      pulse.value = 1.0;
    }
  }

  @override
  void initState() {
    super.initState();
    if (_isMotor) {
      _rotor = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 700),
      );
    }
    if (_isLed) {
      _ledPulse = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 520),
        value: 1.0,
      );
    }
    if (_needsSimulationUpdates) widget.sim.addListener(_onSimulationChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncAnimation();
    });
  }

  void _onSimulationChanged() {
    _syncAnimation();
    if (!mounted) return;
    if (_isLed) {
      setState(() {});
      return;
    }
    if (_isLogic) {
      final levels = widget.sim.pinLevelsFor(widget.component);
      if (!_sameLevels(levels, _lastLevels)) {
        _lastLevels = levels;
        setState(() {});
      }
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedComponentSymbol oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldType = oldWidget.component.def.engineType;
    final newType = widget.component.def.engineType;
    if (oldWidget.sim != widget.sim || oldType != newType) {
      if (oldType == 'led' ||
          oldType == 'dcMotor' ||
          oldType == 'acMotor' ||
          oldWidget.sim.isLogicPart(oldWidget.component)) {
        oldWidget.sim.removeListener(_onSimulationChanged);
      }
      if (_needsSimulationUpdates) widget.sim.addListener(_onSimulationChanged);
    }
    if (oldType != newType) {
      if (_ledPulse != null && !_isLed) {
        _ledPulse!.dispose();
        _ledPulse = null;
      } else if (_ledPulse == null && _isLed) {
        _ledPulse = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 520),
          value: 1.0,
        );
      }
      if (_rotor != null && !_isMotor) {
        _rotor!.dispose();
        _rotor = null;
      } else if (_rotor == null && _isMotor) {
        _rotor = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 700),
        );
      }
    }
    _syncAnimation();
  }

  @override
  void dispose() {
    if (_needsSimulationUpdates)
      widget.sim.removeListener(_onSimulationChanged);
    _rotor?.dispose();
    _ledPulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final def = widget.component.def;
    final colorIndex =
        (widget.component.params['colorIndex'] as num?)?.toInt() ?? 0;
    final ledColor =
        _ledColors[colorIndex.clamp(0, _ledColors.length - 1).toInt()];
    // Perceived brightness is roughly a square root of the current, so even
    // a few milliamps give a clearly lit LED; full glow from 8 mA.
    final baseLedIntensity = def.engineType == 'led'
        ? sqrt(
            ((_forwardLedCurrent - kLedLightThreshold) /
                    (kLedFullBrightness - kLedLightThreshold))
                .clamp(0.0, 1.0),
          )
        : 0.0;
    final pulse = _ledPulse;
    final pulseFactor = pulse == null ? 1.0 : 0.82 + pulse.value * 0.18;
    final ledIntensity = baseLedIntensity * pulseFactor;
    final pinLevels = _isLogic
        ? widget.sim.pinLevelsFor(widget.component)
        : null;
    _lastLevels = pinLevels;
    Widget buildSymbol() => CustomPaint(
      size: widget.size,
      painter: CircuitSymbolPainter(
        definition: def,
        strokeColor: widget.strokeColor,
        ledColor: ledColor,
        ledIntensity: ledIntensity,
        rotorPhase: (_rotor?.value ?? 0.0) * _spinDir,
        switchClosed: widget.component.params['closed'] == true,
        switchPosition:
            ((widget.component.params['position'] as num?)?.toDouble() ?? 0.0) >=
                0.5
            ? 1
            : 0,
        wiperPosition:
            (widget.component.params['position'] as num?)?.toDouble() ?? 0.5,
        pinLevels: pinLevels,
        rotationQuarterTurns: widget.component.rotationQuarterTurns,
        flipped: widget.component.flipped,
      ),
    );
    final rotor = _rotor;
    final animation = rotor ?? _ledPulse;
    if (animation == null) return buildSymbol();
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) => buildSymbol(),
    );
  }
}

class _PlacedComponentWidget extends StatelessWidget {
  const _PlacedComponentWidget({
    super.key,
    required this.component,
    required this.sim,
    required this.cellSize,
    required this.selectedWirePin,
    required this.isSelected,
    required this.isCollisionTarget,
    required this.onTap,
    required this.onPinTap,
    required this.onMoveStart,
    required this.onMoveUpdate,
    required this.onMoveEnd,
    this.onFlip,
    this.onHold,
    this.onPress,
    this.holdDuration = const Duration(seconds: 1),
  });

  /// Fired when the part is held (not dragged) for [holdDuration].
  final VoidCallback? onHold;
  final VoidCallback? onPress;
  final Duration holdDuration;

  /// Non-null for switches: draws a flip button beside the symbol.
  final VoidCallback? onFlip;

  final PlacedComponent component;
  final SimView sim;
  final double cellSize;
  final PinRef? selectedWirePin;
  final bool isSelected;
  final bool isCollisionTarget;
  final VoidCallback onTap;
  final void Function(int pinIndex) onPinTap;
  final VoidCallback onMoveStart;
  final void Function(Offset delta) onMoveUpdate;
  final VoidCallback onMoveEnd;

  @override
  Widget build(BuildContext context) {
    final def = component.def;

    if (def.isJunction) {
      // Only a pin to wire to: no body, no label, not draggable.
      const hit = 32.0;
      final cx = (component.gridPosition.dx + def.size.width / 2) * cellSize;
      final cy = (component.gridPosition.dy + def.size.height / 2) * cellSize;
      return Positioned(
        left: cx - hit / 2,
        top: cy - hit / 2,
        width: hit,
        height: hit,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onPinTap(0),
          child: Center(
            // The dot itself is drawn by the wire layer.
            child: selectedWirePin == PinRef(component.id, 0)
                ? const _PinIndicator(selected: true)
                : const SizedBox.shrink(),
          ),
        ),
      );
    }

    final width = def.size.width * cellSize;
    final height = def.size.height * cellSize;

    final turns = ((component.rotationQuarterTurns % 4) + 4) % 4;

    final left = component.gridPosition.dx * cellSize;
    final top = component.gridPosition.dy * cellSize;

    // Independent pin hit areas: 32 x 32, or smaller for dense parts whose
    // pins are only one cell apart (so neighbouring hit areas never overlap).
    final pinHitRadius = _pinHitRadiusFor(def);

    // Square hit area accommodates all component rotations.
    final baseWidth = max(width, height);
    final baseHeight = max(width, height);

    // Switches reserve extra transparent margin so the flip button sits
    // inside this widget's bounds (and therefore receives taps) while still
    // moving with the component.
    final pad = pinHitRadius + (onFlip != null ? 44.0 : 0.0);

    final hitWidth = baseWidth + pad * 2;
    final hitHeight = baseHeight + pad * 2;

    final symbolLeft = pad + (baseWidth - width) / 2;
    final symbolTop = pad + (baseHeight - height) / 2;

    // Calculate pin positions after rotation.
    Offset rotatedPinPosition(Offset pin) {
      final x =
          (component.flipped ? def.size.width - pin.dx : pin.dx) * cellSize;
      final y = pin.dy * cellSize;

      final dx = x - width / 2;
      final dy = y - height / 2;

      switch (turns) {
        case 1:
          return Offset(width / 2 - dy, height / 2 + dx);
        case 2:
          return Offset(width / 2 - dx, height / 2 - dy);
        case 3:
          return Offset(width / 2 + dy, height / 2 - dx);
        default:
          return Offset(x, y);
      }
    }

    return Positioned(
      left: left - (baseWidth - width) / 2 - pad,
      top: top - (baseHeight - height) / 2 - pad,
      width: hitWidth,
      height: hitHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // COMPONENT SYMBOL AND LABEL
          //
          // GestureDetector is deliberately OUTSIDE Transform.rotate.
          // This preserves the original drag coordinate behaviour.
          Positioned(
            left: pad,
            top: pad,
            width: baseWidth,
            height: baseHeight,
            child: _HoldDetector(
              duration: holdDuration,
              onPress: onPress,
              onHold: (_) => onHold?.call(),
              child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              onPanStart: (_) => onMoveStart(),
              onPanUpdate: (details) {
                onMoveUpdate(details.delta);
              },
              onPanEnd: (_) => onMoveEnd(),
              child: Center(
                child: Transform.rotate(
                  angle: turns * pi / 2,
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // COMPONENT SYMBOL
                        Transform.flip(
                          flipX: component.flipped,
                          child: SizedBox(
                          width: width,
                          height: height,
                          child: _AnimatedComponentSymbol(
                            component: component,
                            sim: sim,
                            size: Size(width, height),
                            strokeColor: isCollisionTarget || isBlown(component)
                                ? const Color(0xFFFF3B45)
                                : isSelected
                                ? const Color(0xFF5B93FF)
                                : const Color(0xFFB8C4D0),
                          ),
                        ),
                        ),

                        // Destroyed part: big red cross over the symbol.
                        if (isBlown(component))
                          const Positioned.fill(
                            child: IgnorePointer(
                              child: Center(
                                child: Icon(
                                  Icons.close_rounded,
                                  color: Color(0xFFFF3B45),
                                  size: 34,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ),
          ),

          // INDEPENDENT PIN HIT AREAS
          //
          // These are siblings of the component GestureDetector,
          // so pin taps take priority over component dragging.
          for (var i = 0; i < def.pins.length; i++)
            Positioned(
              left:
                  symbolLeft +
                  rotatedPinPosition(def.pins[i]).dx -
                  pinHitRadius,
              top:
                  symbolTop + rotatedPinPosition(def.pins[i]).dy - pinHitRadius,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onPinTap(i),
                child: SizedBox(
                  width: pinHitRadius * 2,
                  height: pinHitRadius * 2,
                  child: Center(
                    child: _PinIndicator(
                      selected: selectedWirePin == PinRef(component.id, i),
                    ),
                  ),
                ),
              ),
            ),

          // FLIP BUTTON (switches only). Placed on whichever side of the
          // part is farthest from every pin so it never covers a terminal.
          if (onFlip != null)
            Builder(
              builder: (context) {
                const buttonRadius = 14.0;
                final center = Offset(pad + baseWidth / 2, pad + baseHeight / 2);
                final oddTurns = turns.isOdd;
                final ex = oddTurns ? height : width;
                final ey = oddTurns ? width : height;

                final candidates = <Offset>[
                  Offset(0, -(ey / 2 + 24)), // above
                  Offset(ex / 2 + 18, -(ey / 2 + 18)), // above-right
                  Offset(-(ex / 2 + 18), -(ey / 2 + 18)), // above-left
                  Offset(ex / 2 + 26, 0), // right
                  Offset(-(ex / 2 + 26), 0), // left
                  Offset(0, ey / 2 + 26), // below
                  Offset(ex / 2 + 30, -(ey / 2 + 8)), // far above-right
                  Offset(-(ex / 2 + 30), -(ey / 2 + 8)), // far above-left
                ];

                final pinCenters = <Offset>[
                  for (final pin in def.pins)
                    Offset(
                      symbolLeft + rotatedPinPosition(pin).dx,
                      symbolTop + rotatedPinPosition(pin).dy,
                    ),
                ];

                // Where the (always upright) label really sits on screen: it
                // hangs below the symbol in the part's own frame, so rotate
                // that offset with the part.
                final labelLocal = Offset(0, height / 2 + 11);
                final labelOffset = switch (turns) {
                  1 => Offset(-labelLocal.dy, labelLocal.dx),
                  2 => Offset(-labelLocal.dx, -labelLocal.dy),
                  3 => Offset(labelLocal.dy, -labelLocal.dx),
                  _ => labelLocal,
                };
                final labelRect = Rect.fromCenter(
                  center: center + labelOffset,
                  width: component.label.length * 5.6 + 18,
                  height: 18,
                );

                double distanceToLabel(Offset point) {
                  final dx = max(
                    max(labelRect.left - point.dx, 0.0),
                    point.dx - labelRect.right,
                  );
                  final dy = max(
                    max(labelRect.top - point.dy, 0.0),
                    point.dy - labelRect.bottom,
                  );
                  return sqrt(dx * dx + dy * dy);
                }

                final pinNeed = pinHitRadius + buttonRadius + 4;
                const labelNeed = buttonRadius + 6;

                var chosen = candidates.first;
                var bestScore = -double.infinity;
                for (final candidate in candidates) {
                  final spot = center + candidate;
                  var pinClearance = double.infinity;
                  for (final pinCenter in pinCenters) {
                    pinClearance = min(
                      pinClearance,
                      (spot - pinCenter).distance,
                    );
                  }
                  final score = min(
                    pinClearance - pinNeed,
                    distanceToLabel(spot) - labelNeed,
                  );
                  if (score >= 0) {
                    chosen = candidate;
                    break; // first candidate clear of pins AND label
                  }
                  if (score > bestScore) {
                    bestScore = score;
                    chosen = candidate;
                  }
                }

                final spot = center + chosen;
                final type = component.def.engineType;
                final isThrow = type == 'spdtSwitch' || type == 'dpdtSwitch';
                final closed = component.params['closed'] == true;

                return Positioned(
                  left: spot.dx - buttonRadius,
                  top: spot.dy - buttonRadius,
                  width: buttonRadius * 2,
                  height: buttonRadius * 2,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onFlip,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF26313D),
                        border: Border.all(
                          color: (isThrow || closed)
                              ? const Color(0xFF46F0A0)
                              : const Color(0xFF7C8798),
                          width: 1.5,
                        ),
                      ),
                      child: Icon(
                        isThrow
                            ? Icons.swap_vert
                            : (closed ? Icons.toggle_on : Icons.toggle_off),
                        size: 18,
                        color: (isThrow || closed)
                            ? const Color(0xFF46F0A0)
                            : const Color(0xFFB8C4D0),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

// ==================================================================
// PIN INDICATOR  (unchanged)
// ==================================================================

class _PinIndicator extends StatelessWidget {
  const _PinIndicator({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 14,
      height: 14,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (selected)
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0x6646F0A0), width: 2),
              ),
            ),
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFF46F0A0),
            ),
          ),
        ],
      ),
    );
  }
}


/// Fires [onHold] when a pointer stays down (within a small slop) for
/// [duration]. It only listens, so taps, drags and double-taps underneath
/// behave exactly as before.
/// A free text label on the canvas: drag to move, tap to edit.
class _NoteWidget extends StatefulWidget {
  const _NoteWidget({
    super.key,
    required this.note,
    required this.board,
    required this.cellSize,
    required this.readOnly,
  });

  final CircuitNote note;
  final CircuitBoard board;
  final double cellSize;
  final bool readOnly;

  @override
  State<_NoteWidget> createState() => _NoteWidgetState();
}

class _NoteWidgetState extends State<_NoteWidget> {
  Offset _start = Offset.zero;
  Offset _pixels = Offset.zero;

  Future<void> _edit() async {
    final result = await showDialog<_NoteEdit>(
      context: context,
      builder: (_) => _NoteEditDialog(note: widget.note),
    );
    if (result == null) return;
    if (result.delete) {
      widget.board.removeNote(widget.note.id);
    } else {
      widget.board.updateNote(
        widget.note.id,
        text: result.text,
        size: result.size,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.note;
    return Positioned(
      left: n.position.dx * widget.cellSize,
      top: n.position.dy * widget.cellSize,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.readOnly ? null : _edit,
        onPanStart: widget.readOnly
            ? null
            : (_) {
                widget.board.beginHistoryTransaction();
                _start = n.position;
                _pixels = Offset.zero;
              },
        onPanUpdate: widget.readOnly
            ? null
            : (d) {
                _pixels += d.delta;
                widget.board.moveNote(n.id, _start + _pixels / widget.cellSize);
              },
        onPanEnd: widget.readOnly
            ? null
            : (_) => widget.board.endHistoryTransaction(),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0x66202936),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0x5546F0A0)),
          ),
          child: Text(
            n.text.isEmpty ? 'Tap to edit' : n.text,
            style: TextStyle(
              color: const Color(0xFFE7ECF2),
              fontSize: CircuitNote.fontFor(n.size),
              height: 1.25,
            ),
          ),
        ),
      ),
    );
  }
}

class _NoteEdit {
  const _NoteEdit({this.text, this.size, this.delete = false});
  final String? text;
  final int? size;
  final bool delete;
}

class _NoteEditDialog extends StatefulWidget {
  const _NoteEditDialog({required this.note});
  final CircuitNote note;

  @override
  State<_NoteEditDialog> createState() => _NoteEditDialogState();
}

class _NoteEditDialogState extends State<_NoteEditDialog> {
  late final TextEditingController _c = TextEditingController(
    text: widget.note.text,
  );
  late int _size = widget.note.size;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF232A35),
      title: const Text(
        'Text label',
        style: TextStyle(color: Color(0xFFE7ECF2)),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _c,
            autofocus: true,
            minLines: 2,
            maxLines: 6,
            maxLength: CircuitNote.maxLength,
            style: const TextStyle(color: Color(0xFFE7ECF2)),
            decoration: const InputDecoration(
              hintText: 'Describe the circuit or how to use it',
              hintStyle: TextStyle(color: Color(0xFF7C8798)),
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('Small')),
              ButtonSegment(value: 1, label: Text('Medium')),
              ButtonSegment(value: 2, label: Text('Large')),
            ],
            selected: {_size},
            onSelectionChanged: (s) => setState(() => _size = s.first),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, const _NoteEdit(delete: true)),
          child: const Text('Delete', style: TextStyle(color: Color(0xFFFF6B6B))),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, _NoteEdit(text: _c.text, size: _size)),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _HoldDetector extends StatefulWidget {
  const _HoldDetector({
    required this.child,
    required this.onHold,
    this.onPress,
    this.duration = const Duration(seconds: 1),
    this.canStart,
  });

  /// Called on every pointer-down, before any hold timing starts.
  final VoidCallback? onPress;

  final Widget child;
  final void Function(Offset localPosition) onHold;
  final Duration duration;

  /// Optional filter on the press position (e.g. "is there a wire here?").
  final bool Function(Offset localPosition)? canStart;

  @override
  State<_HoldDetector> createState() => _HoldDetectorState();
}

class _HoldDetectorState extends State<_HoldDetector> {
  static const double _slop = 10.0;

  Timer? _timer;
  Offset? _downAt;
  int? _pointer;

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _downAt = null;
    _pointer = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _cancel();
        widget.onPress?.call();
        final local = event.localPosition;
        if (widget.canStart != null && !widget.canStart!(local)) return;
        _pointer = event.pointer;
        _downAt = event.position;
        _timer = Timer(widget.duration, () {
          _timer = null;
          widget.onHold(local);
        });
      },
      onPointerMove: (event) {
        final down = _downAt;
        if (event.pointer != _pointer || down == null) return;
        if ((event.position - down).distance > _slop) _cancel();
      },
      onPointerUp: (event) {
        if (event.pointer == _pointer) _cancel();
      },
      onPointerCancel: (event) {
        if (event.pointer == _pointer) _cancel();
      },
      child: widget.child,
    );
  }
}

/// The headline value (4.7 kΩ, 9 V, 1200 rpm ...) drawn opposite the name.
/// Motors listen to the simulation so their speed stays live.
// ==================================================================
// COMPONENT LABELS: collision-free layout
// ==================================================================

class _LabelItem {
  _LabelItem(this.componentId, this.isValue, this.size);
  final String componentId;
  final bool isValue;
  final Size size;
  Rect? rect;
}

/// Draws every part's value label and name label, choosing positions so that
/// no label overlaps another label, a text note, or another part's body.
/// Each label starts at its usual spot (value above the part, name below)
/// and only moves, step by step, when that spot is taken.
class _LabelLayer extends StatelessWidget {
  const _LabelLayer({
    required this.board,
    required this.sim,
    required this.cellSize,
    required this.selectedId,
    required this.collidingIds,
  });

  final CircuitBoard board;
  final SimView sim;
  final double cellSize;
  final String? selectedId;
  final Set<String> collidingIds;

  static const double _gap = 4;

  static Rect _bodyRect(PlacedComponent c, double cellSize) {
    final turns = ((c.rotationQuarterTurns % 4) + 4) % 4;
    final w = c.def.size.width * cellSize;
    final h = c.def.size.height * cellSize;
    final ex = turns.isOdd ? h : w;
    final ey = turns.isOdd ? w : h;
    final cx = (c.gridPosition.dx + c.def.size.width / 2) * cellSize;
    final cy = (c.gridPosition.dy + c.def.size.height / 2) * cellSize;
    return Rect.fromCenter(center: Offset(cx, cy), width: ex, height: ey);
  }

  Rect _noteRect(CircuitNote n) {
    final painter = TextPainter(
      text: TextSpan(
        text: n.text.isEmpty ? 'Tap to edit' : n.text,
        style: TextStyle(fontSize: CircuitNote.fontFor(n.size), height: 1.25),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 404);
    return Rect.fromLTWH(
      n.position.dx * cellSize,
      n.position.dy * cellSize,
      painter.width + 16,
      painter.height + 8,
    );
  }

  String _nameOf(PlacedComponent c) => isTransistorPart(c)
      ? '${c.label} · ${transistorTypeTag(c)}'
      : c.label;

  Map<String, Rect> _layout(List<PlacedComponent> parts, List<_LabelItem> items) {
    final bodies = {for (final c in parts) c.id: _bodyRect(c, cellSize)};
    final fixed = <Rect>[
      for (final n in board.notes.values) _noteRect(n).inflate(2),
      for (final c in parts)
        if (sim.floatingToggleLabel(c) != null)
          _InputSwitches.rectFor(c, cellSize).inflate(2),
    ];
    final placed = <Rect>[];

    bool free(Rect r, String ownId) {
      for (final f in fixed) {
        if (f.overlaps(r)) return false;
      }
      for (final p in placed) {
        if (p.inflate(1).overlaps(r)) return false;
      }
      for (final e in bodies.entries) {
        if (e.key == ownId) continue;
        if (e.value.inflate(2).overlaps(r)) return false;
      }
      return true;
    }

    // Names first (they are always shown), then values.
    items.sort((a, b) {
      if (a.isValue != b.isValue) return a.isValue ? 1 : -1;
      return a.componentId.compareTo(b.componentId);
    });

    for (final item in items) {
      final body = bodies[item.componentId]!;
      final w = item.size.width;
      final h = item.size.height;
      final step = h + 2;
      final cx = body.center.dx;
      final cy = body.center.dy;

      Rect above(int k) =>
          Rect.fromLTWH(cx - w / 2, body.top - _gap - h - k * step, w, h);
      Rect below(int k) =>
          Rect.fromLTWH(cx - w / 2, body.bottom + _gap + k * step, w, h);
      Rect right(int k) {
        final off = ((k + 1) ~/ 2) * step * (k.isOdd ? -1 : 1);
        return Rect.fromLTWH(body.right + 6, cy - h / 2 + off, w, h);
      }

      Rect left(int k) {
        final off = ((k + 1) ~/ 2) * step * (k.isOdd ? -1 : 1);
        return Rect.fromLTWH(body.left - 6 - w, cy - h / 2 + off, w, h);
      }

      final primary = item.isValue ? above : below;
      final secondary = item.isValue ? below : above;
      final candidates = <Rect>[
        for (var k = 0; k < 4; k++) primary(k),
        for (var k = 0; k < 4; k++) secondary(k),
        for (var k = 0; k < 5; k++) right(k),
        for (var k = 0; k < 5; k++) left(k),
        for (var k = 4; k < 14; k++) primary(k),
        for (var k = 4; k < 14; k++) secondary(k),
      ];
      Rect chosen = primary(0);
      for (final r in candidates) {
        if (free(r, item.componentId)) {
          chosen = r;
          break;
        }
      }
      item.rect = chosen;
      placed.add(chosen);
    }
    return {
      for (final i in items) '${i.componentId}|${i.isValue}': i.rect!,
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: board,
      builder: (context, _) {
        final parts = board.components.values
            .where((c) => !c.def.isJunction)
            .toList();
        final items = <_LabelItem>[];
        final valueText = <String, String>{};
        for (final c in parts) {
          final name = _nameOf(c);
          final t = isTransistorPart(c);
          items.add(
            _LabelItem(c.id, false, Size(name.length * (t ? 6.0 : 5.5) + 16, 18)),
          );
          final v = componentValueLabel(
            c,
            motorCurrent: 0.0,
            motorOmega: 0.0,
            running: false,
          );
          if (v != null) {
            // Motors show a live reading; reserve a generous width for it.
            final len = isMotorPart(c) ? max(v.length, 12) : v.length;
            valueText[c.id] = v;
            items.add(_LabelItem(c.id, true, Size(len * 5.6 + 16, 18)));
          }
        }
        final rects = _layout(parts, items);
        final byId = {for (final c in parts) c.id: c};
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final c in parts) ...[
              if (rects['${c.id}|true'] case final r?)
                _slot(
                  r,
                  _ComponentValueLabel(component: byId[c.id]!, sim: sim),
                ),
              _slot(
                rects['${c.id}|false']!,
                _NameChip(
                  name: _nameOf(c),
                  transistor: isTransistorPart(c),
                  colliding: collidingIds.contains(c.id),
                  selected: c.id == selectedId,
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _slot(Rect r, Widget child) => Positioned(
    left: r.center.dx - 110,
    width: 220,
    top: r.top,
    child: IgnorePointer(child: Center(child: child)),
  );
}

class _NameChip extends StatelessWidget {
  const _NameChip({
    required this.name,
    required this.transistor,
    required this.colliding,
    required this.selected,
  });

  final String name;
  final bool transistor;
  final bool colliding;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colliding
            ? const Color(0xFFB4232C)
            : selected
            ? const Color(0xFF5B93FF)
            : transistor
            ? const Color(0xFF2B3A55)
            : const Color(0xFF26313D),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        name,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white,
          fontSize: transistor ? 10 : 9,
          fontFamily: 'monospace',
          fontWeight: transistor ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }
}


// ==================================================================
// DIGITAL INPUT SWITCHES (on the canvas)
// ==================================================================

/// A little slide switch above each digital input part: one for a toggle,
/// four (D3..D0) for a 4-bit input. Tap a switch to flip that bit.
class _InputSwitches extends StatelessWidget {
  const _InputSwitches({
    required this.board,
    required this.sim,
    required this.cellSize,
  });

  final CircuitBoard board;
  final SimView sim;
  final double cellSize;

  static const double _w = 24, _h = 13, _gap = 5;

  static int _bits(PlacedComponent c) =>
      c.def.engineType == 'dgInput4' ? 4 : 1;

  /// The row of switches, in canvas pixels.
  static Rect rectFor(PlacedComponent c, double cellSize) {
    final body = _LabelLayer._bodyRect(c, cellSize);
    final n = _bits(c);
    final width = n * _w + (n - 1) * _gap;
    return Rect.fromLTWH(
      body.center.dx - width / 2,
      body.top - 4 - _h,
      width,
      _h,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: board,
      builder: (context, _) {
        final children = <Widget>[];
        for (final c in board.components.values) {
          if (sim.floatingToggleLabel(c) == null) continue;
          final raw = c.params['value'];
          final value = raw is num ? raw.round() : 0;
          final row = rectFor(c, cellSize);
          final n = _bits(c);
          for (var i = 0; i < n; i++) {
            final bit = n - 1 - i; // most significant bit on the left
            final on = (value >> bit) & 1 == 1;
            children.add(
              Positioned(
                left: row.left + i * (_w + _gap) - 4,
                top: row.top - 4,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    final next = on ? (value & ~(1 << bit)) : (value | (1 << bit));
                    board.setComponentParamValue(c.id, 'value', next);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: _SlideSwitch(on: on),
                  ),
                ),
              ),
            );
          }
        }
        return Stack(clipBehavior: Clip.none, children: children);
      },
    );
  }
}

/// Click targets over each running keypad's 16 keys. Pressing a key holds
/// it down (the part's rows follow) and releasing lets go, like a real
/// button; the computer keyboard still works too.
class _KeypadPads extends StatefulWidget {
  const _KeypadPads({
    required this.board,
    required this.sim,
    required this.cellSize,
  });

  final CircuitBoard board;
  final SimView sim;
  final double cellSize;

  @override
  State<_KeypadPads> createState() => _KeypadPadsState();
}

class _KeypadPadsState extends State<_KeypadPads> {
  static const String _keys = '123A456B789C*0#D';
  final Set<String> _held = <String>{};

  void _press(String k) {
    if (_held.add(k)) widget.sim.handleKeypadKey(k, true);
  }

  void _release(String k) {
    if (_held.remove(k)) widget.sim.handleKeypadKey(k, false);
  }

  @override
  void dispose() {
    for (final k in _held.toList()) {
      widget.sim.handleKeypadKey(k, false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.board, widget.sim]),
      builder: (context, _) {
        if (!widget.sim.running) {
          // Stopped: release anything still held.
          for (final k in _held.toList()) {
            _held.remove(k);
            widget.sim.handleKeypadKey(k, false);
          }
          return const SizedBox.shrink();
        }
        final cell = widget.cellSize;
        final children = <Widget>[];
        for (final c in widget.board.components.values) {
          if (c.def.engineType != 'dgKeypad') continue;
          final w = c.def.size.width;
          final h = c.def.size.height;
          for (var r = 0; r < 4; r++) {
            for (var col = 0; col < 4; col++) {
              final key = _keys[r * 4 + col];
              // Key centre in the part's own cells (matches the symbol).
              var local = Offset(1.55 + col * 2.35 + 1.05, 1.2 + r * 2.4 + 1.05);
              if (c.flipped) local = Offset(w - local.dx, local.dy);
              var p = local - Offset(w / 2, h / 2);
              for (var i = 0; i < c.rotationQuarterTurns; i++) {
                p = Offset(-p.dy, p.dx);
              }
              final centre = (c.gridPosition + Offset(w / 2, h / 2) + p) * cell;
              final size = 2.1 * cell;
              children.add(
                Positioned(
                  left: centre.dx - size / 2,
                  top: centre.dy - size / 2,
                  width: size,
                  height: size,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (_) => _press(key),
                      onPointerUp: (_) => _release(key),
                      onPointerCancel: (_) => _release(key),
                    ),
                  ),
                ),
              );
            }
          }
        }
        return Stack(clipBehavior: Clip.none, children: children);
      },
    );
  }
}

class _SlideSwitch extends StatelessWidget {
  const _SlideSwitch({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: _InputSwitches._w,
      height: _InputSwitches._h,
      alignment: on ? Alignment.centerRight : Alignment.centerLeft,
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        color: on ? const Color(0xFF2FD07F) : const Color(0xFF3A4757),
        borderRadius: BorderRadius.circular(_InputSwitches._h / 2),
      ),
      child: Container(
        width: _InputSwitches._h - 3,
        height: _InputSwitches._h - 3,
        decoration: const BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}


class _ComponentValueLabel extends StatelessWidget {
  const _ComponentValueLabel({required this.component, required this.sim});

  final PlacedComponent component;
  final SimView sim;

  @override
  Widget build(BuildContext context) {
    if (!isMotorPart(component)) return _build();
    return ListenableBuilder(listenable: sim, builder: (_, __) => _build());
  }

  Widget _build() {
    final text = componentValueLabel(
      component,
      motorCurrent: sim.currentThroughComponent(component) ?? 0.0,
      motorOmega: sim.motorSpeedRadPerSec(component),
      running: sim.running,
    );
    if (text == null) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFF14202B),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: const Color(0xFF2E4A44), width: 0.8),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: text == 'BLOWN'
              ? const Color(0xFFFF5C66)
              : const Color(0xFF7DF0C0),
          fontSize: 9,
          fontFamily: 'monospace',
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}


// ==================================================================
// OSCILLOSCOPE PROBE MARKERS
// ==================================================================

class _Probe {
  const _Probe({
    required this.point,
    required this.color,
    required this.slot,
    required this.text,
  });
  final Offset point;
  final Color color;
  final int slot;
  final String text;
}

/// A drawn test probe: a needle tip on the probed point, a collar, a
/// tapered grip in the channel's colour, a strain relief and a short cord
/// that ends in a cut, frayed end. A small "CH1 V" tag sits at the cord end.
class _ProbePainter extends CustomPainter {
  _ProbePainter(this.probes);
  final List<_Probe> probes;

  // Direction the probe leans away from its tip, per channel, so probes on
  // the same part do not sit on top of each other.
  static const List<Offset> _dirs = [
    Offset(1, -1),
    Offset(-1, -1),
    Offset(1, 1),
    Offset(-1, 1),
    Offset(0, -1.5),
  ];

  static Color _shade(Color c, double f) => Color.fromARGB(
    (c.a * 255).round(),
    (c.r * 255 * f).round().clamp(0, 255),
    (c.g * 255 * f).round().clamp(0, 255),
    (c.b * 255 * f).round().clamp(0, 255),
  );

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in probes) {
      final dir = _dirs[p.slot % _dirs.length];
      final unit = dir / dir.distance;
      final tip = p.point;
      final angle = atan2(unit.dy, unit.dx);

      // Contact glow so the probed point is easy to find.
      canvas.drawCircle(
        tip,
        7,
        Paint()
          ..color = p.color.withValues(alpha: 0.4)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );

      canvas.save();
      canvas.translate(tip.dx, tip.dy);
      canvas.rotate(angle);

      // Needle tip (silver, pointed).
      final needle = Path()
        ..moveTo(0, 0)
        ..lineTo(9, -1.4)
        ..lineTo(9, 1.4)
        ..close();
      canvas.drawPath(needle, Paint()..color = const Color(0xFFD5DBE3));

      // Collar.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(9, -3.2, 14, 3.2),
          const Radius.circular(1.5),
        ),
        Paint()..color = const Color(0xFF4A5362),
      );

      // Tapered grip in the channel colour.
      final grip = Path()
        ..moveTo(14, -3.4)
        ..lineTo(36, -5.2)
        ..quadraticBezierTo(39, -5.2, 39, -3)
        ..lineTo(39, 3)
        ..quadraticBezierTo(39, 5.2, 36, 5.2)
        ..lineTo(14, 3.4)
        ..close();
      canvas.drawPath(grip, Paint()..color = p.color);
      canvas.drawPath(
        grip,
        Paint()
          ..color = _shade(p.color, 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      // Highlight and grip rings.
      canvas.drawLine(
        const Offset(17, -2),
        const Offset(35, -3.3),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.45)
          ..strokeWidth = 1.2
          ..strokeCap = StrokeCap.round,
      );
      for (final x in [26.0, 30.0, 34.0]) {
        canvas.drawLine(
          Offset(x, -4.2),
          Offset(x, 4.2),
          Paint()
            ..color = _shade(p.color, 0.6)
            ..strokeWidth = 0.9,
        );
      }

      // Strain relief.
      final relief = Path()
        ..moveTo(39, -3)
        ..lineTo(46, -1.8)
        ..lineTo(46, 1.8)
        ..lineTo(39, 3)
        ..close();
      canvas.drawPath(relief, Paint()..color = const Color(0xFF2B313B));

      // Short cord: one soft S-bend, then cut off.
      final cord = Path()
        ..moveTo(46, 0)
        ..cubicTo(54, 0, 56, 9, 64, 8)
        ..cubicTo(68, 7.6, 69, 5, 72, 5.5);
      canvas.drawPath(
        cord,
        Paint()
          ..color = const Color(0xFF1C2028)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.butt,
      );
      canvas.drawPath(
        cord,
        Paint()
          ..color = _shade(p.color, 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.butt,
      );

      // The cut end: a flat face with copper strands poking out.
      canvas.save();
      canvas.translate(72, 5.5);
      canvas.rotate(0.12);
      canvas.drawLine(
        const Offset(0, -2.4),
        const Offset(0, 2.4),
        Paint()
          ..color = const Color(0xFF1C2028)
          ..strokeWidth = 1.2,
      );
      final strand = Paint()
        ..color = const Color(0xFFD9904F)
        ..strokeWidth = 0.9
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(0, -1.2), const Offset(3.6, -2.4), strand);
      canvas.drawLine(const Offset(0, 0), const Offset(4.2, 0.2), strand);
      canvas.drawLine(const Offset(0, 1.2), const Offset(3.4, 2.6), strand);
      canvas.restore();

      canvas.restore();

      // Channel tag beyond the cut end, always upright.
      final cs = cos(angle), sn = sin(angle);
      final end = tip + Offset(72 * cs - 5.5 * sn, 72 * sn + 5.5 * cs);
      final tp = TextPainter(
        text: TextSpan(
          text: p.text,
          style: const TextStyle(
            color: Color(0xFF0B0E13),
            fontSize: 9,
            fontWeight: FontWeight.w800,
            fontFamily: 'monospace',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      const padH = 4.0, padV = 1.5;
      final w = tp.width + padH * 2, h = tp.height + padV * 2;
      final anchor = end + unit * 7;
      final left = dir.dx >= 0 ? anchor.dx : anchor.dx - w;
      final top = dir.dy >= 0 ? anchor.dy : anchor.dy - h;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, w, h),
          const Radius.circular(4),
        ),
        Paint()..color = p.color,
      );
      tp.paint(canvas, Offset(left + padH, top + padV));
    }
  }

  @override
  bool shouldRepaint(_ProbePainter old) => true;
}


// ==================================================================
// TRANSISTOR DETAIL CARD
// ==================================================================

/// Operating-point card for one transistor, placed in the scene to the
/// right of the part (outside its rotated bounding box, so it never covers
/// the symbol). Opened from the transistor's properties panel.
class _TransistorCard extends StatelessWidget {
  const _TransistorCard({
    super.key,
    required this.component,
    required this.sim,
    required this.board,
    required this.cellSize,
    required this.onClose,
  });

  final PlacedComponent component;
  final SimView sim;
  final CircuitBoard board;
  final double cellSize;
  final VoidCallback onClose;

  static const double _cardW = 150;

  @override
  Widget build(BuildContext context) {
    final def = component.def;
    final turns = ((component.rotationQuarterTurns % 4) + 4) % 4;
    final w = def.size.width * cellSize;
    final h = def.size.height * cellSize;
    final ex = turns.isOdd ? h : w;
    final ey = turns.isOdd ? w : h;
    final cx = component.gridPosition.dx * cellSize + w / 2;
    final cy = component.gridPosition.dy * cellSize + h / 2;

    return Positioned(
      left: cx + ex / 2 + 22,
      top: cy - ey / 2 - 6,
      width: _cardW,
      child: ListenableBuilder(
        listenable: sim,
        builder: (context, _) {
          final s = sim;
          final readouts = s is SimController
              ? transistorReadouts(s, board, onlyId: component.id)
              : const <TransistorReadout>[];
          return Container(
            padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
            decoration: BoxDecoration(
              color: const Color(0xEE11151C),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF2E4A44), width: 0.8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${component.label} · ${transistorTypeTag(component)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF46F0A0),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: onClose,
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(
                          Icons.close,
                          size: 12,
                          color: Color(0xFF7C8798),
                        ),
                      ),
                    ),
                  ],
                ),
                if (readouts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 4, right: 4),
                    child: Text(
                      'Run the simulation to see the operating point.',
                      style: TextStyle(color: Color(0xFF7C8798), fontSize: 9),
                    ),
                  )
                else ...[
                  Text(
                    readouts.first.region,
                    style: const TextStyle(
                      color: Color(0xFF7C8798),
                      fontSize: 9,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                  const SizedBox(height: 3),
                  for (final v in readouts.first.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              v.name,
                              style: const TextStyle(
                                color: Color(0xFFE7ECF2),
                                fontSize: 9,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                          Text(
                            v.unit.isEmpty
                                ? v.value.toStringAsFixed(1)
                                : formatEngineering(v.value, v.unit),
                            style: const TextStyle(
                              color: Color(0xFFE7ECF2),
                              fontSize: 9,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}


/// Lets the bottom properties panel be pulled down by its handle so the
/// canvas behind it can be seen. Keeps the handle on screen.
class _SlideHost extends StatefulWidget {
  const _SlideHost({super.key, required this.builder});
  final Widget Function(ValueChanged<double> onSlide) builder;

  @override
  State<_SlideHost> createState() => _SlideHostState();
}

class _SlideHostState extends State<_SlideHost> {
  final GlobalKey _panelKey = GlobalKey();
  double _dy = 0;

  void _slide(double delta) {
    final h = _panelKey.currentContext?.size?.height ?? 200.0;
    final maxDy = (h - 44.0).clamp(0.0, double.infinity);
    final next = (_dy + delta).clamp(0.0, maxDy).toDouble();
    if (next != _dy) setState(() => _dy = next);
  }

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: Offset(0, _dy),
      child: KeyedSubtree(key: _panelKey, child: widget.builder(_slide)),
    );
  }
}

/// Outline around the parts and labels chosen with the selection box.
class _GroupSelectionPainter extends CustomPainter {
  _GroupSelectionPainter({
    required this.board,
    required this.parts,
    required this.notes,
    required this.cell,
  }) : super(repaint: board);

  final CircuitBoard board;
  final Set<String> parts;
  final Set<String> notes;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    Rect? union;
    for (final id in parts) {
      final r = board.componentRect(id);
      if (r != null) union = union == null ? r : union.expandToInclude(r);
    }
    for (final id in notes) {
      final r = board.noteRect(id);
      if (r != null) union = union == null ? r : union.expandToInclude(r);
    }
    if (union == null) return;
    final rect = Rect.fromLTRB(
      union.left * cell,
      union.top * cell,
      union.right * cell,
      union.bottom * cell,
    ).inflate(10);
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(rr, Paint()..color = const Color(0x145B93FF));
    canvas.drawRRect(
      rr,
      Paint()
        ..color = const Color(0xFF5B93FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _GroupSelectionPainter old) => true;
}

/// The box drawn while dragging on empty canvas.
class _MarqueePainter extends CustomPainter {
  _MarqueePainter(this.rect);
  final Rect rect;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(rect, Paint()..color = const Color(0x225B93FF));
    canvas.drawRect(
      rect,
      Paint()
        ..color = const Color(0xFF5B93FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _MarqueePainter old) => old.rect != rect;
}

/// Floating actions shown while several parts are selected.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.onCopy,
    required this.onDuplicate,
    required this.onDelete,
    required this.onClose,
  });

  final int count;
  final VoidCallback onCopy;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    Widget btn(IconData icon, String tip, VoidCallback onTap, {Color? color}) {
      return IconButton(
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        icon: Icon(icon, size: 20, color: color ?? const Color(0xFFE7ECF2)),
        onPressed: onTap,
      );
    }

    return Material(
      color: const Color(0xF21A1F29),
      elevation: 6,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$count selected',
              style: const TextStyle(
                color: Color(0xFFE7ECF2),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            btn(Icons.copy_rounded, 'Copy', onCopy),
            btn(Icons.control_point_duplicate, 'Duplicate', onDuplicate),
            btn(
              Icons.delete_outline_rounded,
              'Delete',
              onDelete,
              color: const Color(0xFFFF6B73),
            ),
            btn(Icons.close_rounded, 'Clear selection', onClose),
          ],
        ),
      ),
    );
  }
}


/// Where a note's text box sits on the canvas, in pixels.
Rect noteRectFor(CircuitNote n, double cellSize) {
  final painter = TextPainter(
    text: TextSpan(
      text: n.text.isEmpty ? 'Tap to edit' : n.text,
      style: TextStyle(fontSize: CircuitNote.fontFor(n.size), height: 1.25),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: 404);
  return Rect.fromLTWH(
    n.position.dx * cellSize,
    n.position.dy * cellSize,
    painter.width + 16,
    painter.height + 8,
  );
}
