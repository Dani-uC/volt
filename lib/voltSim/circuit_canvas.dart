import 'package:material_ui/material_ui.dart';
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
  });

  @override
  State<CircuitCanvas> createState() => CircuitCanvasState();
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

    if (needsRebuild) widget.sim.rebuild(board);
  }

  // ------------------------------------------------------------
  // BOARD LISTENER
  // ------------------------------------------------------------

  @override
  void initState() {
    super.initState();

    _seedParamTracking(); // SIM:
    widget.board.addListener(_onBoardChanged);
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
    widget.board.removeListener(_onBoardChanged);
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
    });
  }

  void _closeDial() => setState(() => _dial = null);

  void _selectComponent(String id) {
    if (_dial != null && _dial!.id != id) _dial = null;
    if (_holdFired) {
      _holdFired = false;
      return;
    }
    setState(() {
      _selectedComponentId = id;
      _selectedWireId = null;
      _panelFor = 'c:$id';
    });

    widget.onSelectionChanged?.call(id);
  }

  void _deselectComponent() {
    setState(() {
      _dial = null;
      _panelFor = null;
      _selectedComponentId = null;
    });

    widget.onSelectionChanged?.call(null);
  }

  void _handleBackgroundTap() {
    setState(() {
      widget.onSelectionChanged?.call(null);
      _dial = null;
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

    _movingComponentId = componentId;
    widget.board.beginComponentDrag();

    _moveStartGridPos = component.gridPosition;

    _moveAccumulatedPixels = Offset.zero;
  }

  void _updateMove(Offset pixelDelta) {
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
    final id = _movingComponentId;

    if (id != null) {
      widget.board.finishComponentDrag(id, snapToGrid: widget.snapToGrid);
    }

    _movingComponentId = null;

    _moveStartGridPos = null;

    _moveAccumulatedPixels = Offset.zero;
  }

  void _selectWire(String id) {
    if (_holdFired) {
      _holdFired = false;
      return;
    }
    setState(() {
      widget.onSelectionChanged?.call(null);
      _panelFor = 'w:$id';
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
    final wirePainter = WirePainter(
      board: widget.board,
      cellSize: cellSize,
      sim: widget.sim,
      routeCache: _wireRouteCache,
      selectedWireId: _selectedWireId,
      options: widget.displayOptions,
    );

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
        if (mounted) setState(() => _dial = null);
      });
    }

    return Stack(
      children: [
        ColoredBox(
          color: const Color(0xFF0B0E13),
          child: InteractiveViewer(
            key: _viewportKey,
            transformationController: _transformationController,
            minScale: 0.2,
            maxScale: 5.0,
            constrained: false,
            boundaryMargin: const EdgeInsets.all(500),
            child: IgnorePointer(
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
                        _selectWire(wireId);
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
                      isSelected: component.id == _selectedComponentId,
                      isCollisionTarget:
                          _movingComponentId != null &&
                          widget.board
                              .collidingComponentIds(_movingComponentId!)
                              .contains(component.id),
                      onTap: () {
                        _selectComponent(component.id);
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

                  // TEXT LABELS: free notes describing the circuit
                  for (final note in widget.board.notes.values)
                    _NoteWidget(
                      key: ValueKey('note-${note.id}'),
                      note: note,
                      board: widget.board,
                      cellSize: cellSize,
                      readOnly: widget.readOnly,
                    ),

                  // FLOATING INPUT BUTTONS (digital simulator)
                  //
                  // Hand-operated inputs (toggle switches, the 4-bit input)
                  // get a small button riding above the part, so they can be
                  // flipped without opening the properties panel. It is drawn
                  // after the components so it sits on top and receives the
                  // tap, and it lives inside the zoomable scene so it pans,
                  // zooms and moves with the part.
                  for (final component in widget.board.components.values)
                    if (widget.sim.floatingToggleLabel(component) != null)
                      _FloatingToggle(
                        key: ValueKey('toggle-${component.id}'),
                        component: component,
                        label: widget.sim.floatingToggleLabel(component)!,
                        on: widget.sim.floatingToggleOn(component),
                        cellSize: cellSize,
                        onPressed: () => widget.sim.pressFloatingToggle(
                          component,
                          widget.board,
                        ),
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
                ],
              ),
            ),
            ),
          ),
        ),

        // DOWNWARD SELECTION PANEL
        AnimatedPositioned(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          left: 0,
          right: 0,
          bottom: panelComponent != null || panelWire != null ? 0 : -260,
          child: panelComponent != null
              ? _SlideHost(
                  key: ValueKey('slide-${panelComponent.id}'),
                  builder: (onSlide) => ComponentPropertiesPanel(
                  key: ValueKey(panelComponent.id),
                  onSlide: onSlide,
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
                  onSlide: onSlide,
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
            left: 0,
            right: 0,
            bottom: 16,
            child: Center(
              child: Transform.translate(
                offset: _dialShift,
                child: ParamDial(
                key: ValueKey('dial:${dial.id}:${dial.key}'),
                onMove: (d) => setState(() => _dialShift += d),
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
  bool get _needsSimulationUpdates =>
      _isMotor || _isLed || widget.sim.isDigital;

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

  double get _forwardLedCurrent =>
      _current > minimumOf(widget.component, 'minCurrent', 2e-4)
      ? _current
      : 0.0;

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
    if (widget.sim.isDigital) {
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
          oldWidget.sim.isDigital) {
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
    final baseLedIntensity = def.engineType == 'led'
        ? (_forwardLedCurrent / 0.012).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final pulse = _ledPulse;
    final pulseFactor = pulse == null ? 1.0 : 0.82 + pulse.value * 0.18;
    final ledIntensity = baseLedIntensity * pulseFactor;
    final pinLevels = widget.sim.isDigital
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

    final width = def.size.width * cellSize;
    final height = def.size.height * cellSize;

    final turns = ((component.rotationQuarterTurns % 4) + 4) % 4;

    final left = component.gridPosition.dx * cellSize;
    final top = component.gridPosition.dy * cellSize;

    // Independent pin hit areas: 32 x 32.
    const pinHitRadius = 16.0;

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

          // NAME / VALUE LABELS (screen space)
          //
          // Laid out outside the ROTATED bounding box of the symbol, so a
          // label can never sit on top of the part (or its pins) however it
          // is turned. Value goes above, name (plus the transistor type)
          // below.
          Builder(
            builder: (context) {
              final odd = turns.isOdd;
              final ex = odd ? height : width;
              final ey = odd ? width : height;
              final cx = pad + baseWidth / 2;
              final cy = pad + baseHeight / 2;
              const labelW = 160.0;
              final isTransistor = isTransistorPart(component);
              final name = isTransistor
                  ? '${component.label} · ${transistorTypeTag(component)}'
                  : component.label;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: cx - labelW / 2,
                    width: labelW,
                    bottom: hitHeight - (cy - ey / 2 - 4),
                    child: IgnorePointer(
                      child: Center(
                        child: _ComponentValueLabel(
                          component: component,
                          sim: sim,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: cx - labelW / 2,
                    width: labelW,
                    top: cy + ey / 2 + 4,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isCollisionTarget
                                ? const Color(0xFFB4232C)
                                : isSelected
                                ? const Color(0xFF5B93FF)
                                : isTransistor
                                ? const Color(0xFF2B3A55)
                                : const Color(0xFF26313D),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            name,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: isTransistor ? 10 : 9,
                              fontFamily: 'monospace',
                              fontWeight: isTransistor
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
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

                const pinNeed = pinHitRadius + buttonRadius + 4;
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

// ==================================================================
// FLOATING INPUT BUTTON
// ==================================================================

/// A small pill centred above a hand-operated input, showing its value
/// (0/1, or a hex digit) and flipping it when tapped.
///
/// It is a sibling of the component in the scene stack rather than a child:
/// Flutter only delivers taps inside a parent's bounds, and the part's hit
/// box has no spare room above the symbol.
class _FloatingToggle extends StatelessWidget {
  const _FloatingToggle({
    super.key,
    required this.component,
    required this.label,
    required this.on,
    required this.cellSize,
    required this.onPressed,
  });

  final PlacedComponent component;
  final String label;
  final bool on;
  final double cellSize;
  final VoidCallback onPressed;

  static const double _buttonWidth = 40;
  static const double _buttonHeight = 22;
  static const double _gap = 6;

  @override
  Widget build(BuildContext context) {
    final def = component.def;
    final width = def.size.width * cellSize;
    final height = def.size.height * cellSize;
    final turns = ((component.rotationQuarterTurns % 4) + 4) % 4;

    // Components rotate about their centre, so the centre is unchanged and
    // only the vertical half-extent swaps for quarter turns of 1 and 3.
    final centerX = component.gridPosition.dx * cellSize + width / 2;
    final centerY = component.gridPosition.dy * cellSize + height / 2;
    final halfHeight = (turns.isOdd ? width : height) / 2;

    final accent = on ? const Color(0xFF46F0A0) : const Color(0xFF8A94A3);

    return Positioned(
      left: centerX - _buttonWidth / 2,
      top: centerY - halfHeight - _gap - _buttonHeight,
      width: _buttonWidth,
      height: _buttonHeight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF1A1F29),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: accent, width: 1.5),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: accent,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ),
    );
  }
}

/// The headline value (4.7 kΩ, 9 V, 1200 rpm ...) drawn opposite the name.
/// Motors listen to the simulation so their speed stays live.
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
