import 'package:material_ui/material_ui.dart';
import 'circuit_symbols.dart';
import 'circuit_grid.dart';
import 'circuit_model.dart';
import 'component_properties_panel.dart';
import 'wire_router.dart';
import 'voltSim_Engine/sim_controller.dart'; // SIM:
import 'dart:math';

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
  final SimController sim;

  // SIM: fired when connectivity changes (wire added, component deleted).
  // The screen responds with sim.rebuild(board). NOT fired on drags.
  final VoidCallback? onTopologyChanged;
  final ValueChanged<String?>? onSelectionChanged;

  /// Fired when a component or wire is double-tapped. The screen plots it on
  /// the oscilloscope.
  final void Function({String? componentId, String? wireId})? onInspect;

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

  Map<String, Object?> _trackedParams(PlacedComponent c) =>
      Map<String, Object?>.of(c.params);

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
            _liveParamKey[type] == key) {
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
    if (_selectedWireId != null &&
        !widget.board.wires.containsKey(_selectedWireId)) {
      _selectedWireId = null;
    }

    if (_selectedWirePin != null &&
        !widget.board.components.containsKey(_selectedWirePin!.componentId)) {
      _selectedWirePin = null;
    }
    _syncParamsToSim(); // SIM:

    if (_selectedWireId != null &&
        !widget.board.wires.containsKey(_selectedWireId)) {
      _selectedWireId = null;
    }
    if (mounted) {
      setState(() {});
    }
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

  // Double-tap detection is done by hand (two taps on the same target within
  // 350 ms) so a single tap still selects instantly instead of waiting for a
  // double-tap timeout.
  String? _lastTapKey;
  DateTime? _lastTapAt;

  bool _isDoubleTap(String key) {
    final now = DateTime.now();
    final last = _lastTapAt;
    final isDouble =
        _lastTapKey == key &&
        last != null &&
        now.difference(last) < const Duration(milliseconds: 350);
    if (isDouble) {
      _lastTapKey = null;
      _lastTapAt = null;
    } else {
      _lastTapKey = key;
      _lastTapAt = now;
    }
    return isDouble;
  }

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

  void _selectComponent(String id) {
    if (_isDoubleTap('c:$id')) {
      widget.onInspect?.call(componentId: id);
    }
    setState(() {
      _selectedComponentId = id;
      _selectedWireId = null;
    });

    widget.onSelectionChanged?.call(id);
  }

  void _deselectComponent() {
    setState(() {
      _selectedComponentId = null;
    });

    widget.onSelectionChanged?.call(null);
  }

  void _handleBackgroundTap() {
    setState(() {
      widget.onSelectionChanged?.call(null);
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
    setState(() {
      widget.onSelectionChanged?.call(null);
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
    );

    final selectedComponent = _selectedComponentId == null
        ? null
        : widget.board.components[_selectedComponentId];

    final selectedWire = _selectedWireId == null
        ? null
        : widget.board.wires[_selectedWireId];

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
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: (details) {
                      final wireId = wirePainter.hitTestWire(
                        details.localPosition,
                      );

                      if (wireId != null) {
                        if (_isDoubleTap('w:$wireId')) {
                          widget.onInspect?.call(wireId: wireId);
                        }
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
                ],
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
          bottom: selectedComponent != null || selectedWire != null ? 0 : -260,
          child: selectedComponent != null
              ? ComponentPropertiesPanel(
                  key: ValueKey(selectedComponent.id),
                  board: widget.board,
                  component: selectedComponent,
                  sim: widget.sim,
                  onClose: _deselectComponent,
                  onDelete: _deleteSelectedComponent,
                  onRotate: _rotateSelectedComponent,
                )
              : selectedWire != null
              ? ComponentPropertiesPanel(
                  key: ValueKey(selectedWire.id),
                  board: widget.board,
                  wire: selectedWire,
                  sim: widget.sim,
                  onClose: () {
                    setState(() {
                      _selectedWireId = null;
                    });
                  },
                  onDelete: _deleteSelectedWire,
                  onRotate: _rotateSelectedComponent,
                )
              : const SizedBox.shrink(),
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
  final SimController sim;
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
  bool get _needsSimulationUpdates => _isMotor || _isLed;

  // LED conventional current is positive from anode to cathode. Reverse
  // leakage must not illuminate the LED.
  double get _current =>
      widget.sim.currentThroughComponent(widget.component) ?? 0.0;

  double get _forwardLedCurrent => _current > 1e-7 ? _current : 0.0;

  void _syncAnimation() {
    final rotor = _rotor;
    if (_isMotor &&
        rotor != null &&
        widget.sim.running &&
        _current.abs() > 0.001) {
      final periodMs = (1000.0 / (1.0 + _current.abs() * 2.0))
          .clamp(180.0, 1000.0)
          .toInt();
      rotor.duration = Duration(milliseconds: periodMs);
      if (!rotor.isAnimating) rotor.repeat();
    } else if (rotor != null && rotor.isAnimating) {
      rotor.stop();
      rotor.value = 0;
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
    if (_isLed && mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant _AnimatedComponentSymbol oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldType = oldWidget.component.def.engineType;
    final newType = widget.component.def.engineType;
    if (oldWidget.sim != widget.sim || oldType != newType) {
      if (oldType == 'led' || oldType == 'dcMotor' || oldType == 'acMotor') {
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
    Widget buildSymbol() => CustomPaint(
      size: widget.size,
      painter: CircuitSymbolPainter(
        definition: def,
        strokeColor: widget.strokeColor,
        ledColor: ledColor,
        ledIntensity: ledIntensity,
        rotorPhase: _rotor?.value ?? 0.0,
        switchClosed: widget.component.params['closed'] == true,
        switchPosition:
            ((widget.component.params['position'] as num?)?.toDouble() ?? 0.0) >=
                0.5
            ? 1
            : 0,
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
  });

  /// Non-null for switches: draws a flip button beside the symbol.
  final VoidCallback? onFlip;

  final PlacedComponent component;
  final SimController sim;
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
      final x = pin.dx * cellSize;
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
                        SizedBox(
                          width: width,
                          height: height,
                          child: _AnimatedComponentSymbol(
                            component: component,
                            sim: sim,
                            size: Size(width, height),
                            strokeColor: isCollisionTarget
                                ? const Color(0xFFFF3B45)
                                : isSelected
                                ? const Color(0xFF5B93FF)
                                : const Color(0xFFB8C4D0),
                          ),
                        ),

                        // COMPONENT LABEL
                        Positioned(
                          left: -20,
                          right: -20,
                          top: height + 3,
                          child: Transform.rotate(
                            angle: -turns * pi / 2,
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
                                      : const Color(0xFF26313D),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  component.label,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 9,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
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
                ];

                final pinCenters = <Offset>[
                  for (final pin in def.pins)
                    Offset(
                      symbolLeft + rotatedPinPosition(pin).dx,
                      symbolTop + rotatedPinPosition(pin).dy,
                    ),
                ];

                var chosen = candidates.first;
                var bestClearance = -1.0;
                for (final candidate in candidates) {
                  final spot = center + candidate;
                  var clearance = double.infinity;
                  for (final pinCenter in pinCenters) {
                    clearance = min(clearance, (spot - pinCenter).distance);
                  }
                  if (clearance >= pinHitRadius + buttonRadius + 4) {
                    chosen = candidate;
                    bestClearance = clearance;
                    break;
                  }
                  if (clearance > bestClearance) {
                    bestClearance = clearance;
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
