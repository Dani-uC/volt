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
Widget _componentSymbol(ComponentDef def, Size boxSize, Color color) {
  return CustomPaint(
    size: boxSize,
    painter: CircuitSymbolPainter(definition: def, strokeColor: color),
  );
}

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

  const CircuitCanvas({
    super.key,
    this.gridType = true,
    required this.board,
    required this.sim, // SIM:
    this.snapToGrid = true,
    this.onBackgroundTap,
    this.onTopologyChanged, // SIM:
    this.onSelectionChanged,
  });

  @override
  State<CircuitCanvas> createState() => CircuitCanvasState();
}

class CircuitCanvasState extends State<CircuitCanvas> {
  // Must match CircuitGrid's gridSize.
  static const double cellSize = 20.0;

  static const double canvasSize = 4000.0;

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
  // each component's numeric params against the last values we saw.
  // That catches dial/panel edits without touching the panel code:
  //   - live-adjustable value (R / V / I)  -> SetValueCmd, no reload
  //   - any other param or a label change  -> reload the circuit
  // ------------------------------------------------------------

  static const Map<String, String> _liveParamKey = {
    'resistor': 'ohms',
    'voltageSource': 'volts',
    'currentSource': 'amps',
  };

  final Map<String, Map<String, double>> _lastParams = {};
  final Map<String, String> _lastLabels = {};

  Map<String, double> _numericParams(PlacedComponent c) => {
    for (final e in c.params.entries)
      if (e.value is num) e.key: (e.value as num).toDouble(),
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
      _lastParams[c.id] = _numericParams(c);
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

      final current = _numericParams(c);
      final prev = _lastParams[c.id];
      final prevLabel = _lastLabels[c.id];
      _lastParams[c.id] = current;
      _lastLabels[c.id] = c.label;

      // First time we see this component: the topology rebuild that
      // accompanies adding it already used its current params.
      if (prev == null) continue;

      // The engine keys everything by label, so a rename needs a reload.
      if (prevLabel != c.label) needsRebuild = true;

      for (final entry in current.entries) {
        if (prev[entry.key] == entry.value) continue;
        if (_liveParamKey[type] == entry.key) {
          widget.sim.setValue(c.label, type, entry.value, board);
        } else {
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

  void _selectComponent(String id) {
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

    widget.board.moveComponent(id, newGridPosition);
  }

  void _endMove() {
    final id = _movingComponentId;

    if (id != null && widget.snapToGrid) {
      final component = widget.board.components[id];

      if (component != null) {
        final current = component.gridPosition;

        widget.board.moveComponent(
          id,
          Offset(current.dx.roundToDouble(), current.dy.roundToDouble()),
        );
      }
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
                  for (final component in widget.board.components.values)
                    _PlacedComponentWidget(
                      key: ValueKey(component.id),
                      component: component,
                      cellSize: cellSize,
                      selectedWirePin: _selectedWirePin,
                      isSelected: component.id == _selectedComponentId,
                      onTap: () {
                        _selectComponent(component.id);
                      },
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
                  onClose: _deselectComponent,
                  onDelete: _deleteSelectedComponent,
                  onRotate: _rotateSelectedComponent,
                )
              : selectedWire != null
              ? ComponentPropertiesPanel(
                  key: ValueKey(selectedWire.id),
                  board: widget.board,
                  wire: selectedWire,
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

class _PlacedComponentWidget extends StatelessWidget {
  const _PlacedComponentWidget({
    super.key,
    required this.component,
    required this.cellSize,
    required this.selectedWirePin,
    required this.isSelected,
    required this.onTap,
    required this.onPinTap,
    required this.onMoveStart,
    required this.onMoveUpdate,
    required this.onMoveEnd,
  });

  final PlacedComponent component;
  final double cellSize;
  final PinRef? selectedWirePin;
  final bool isSelected;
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

    final hitWidth = baseWidth + pinHitRadius * 2;
    final hitHeight = baseHeight + pinHitRadius * 2;

    final symbolLeft = pinHitRadius + (baseWidth - width) / 2;
    final symbolTop = pinHitRadius + (baseHeight - height) / 2;

    // Calculate pin positions after rotation.
    Offset rotatedPinPosition(Offset pin) {
      final x = pin.dx * cellSize;
      final y = pin.dy * cellSize;

      final dx = x - width / 2;
      final dy = y - height / 2;

      switch (turns) {
        case 1:
          return Offset(width / 2 + dy, height / 2 - dx);
        case 2:
          return Offset(width / 2 - dx, height / 2 - dy);
        case 3:
          return Offset(width / 2 - dy, height / 2 + dx);
        default:
          return Offset(x, y);
      }
    }

    return Positioned(
      left: left - (baseWidth - width) / 2 - pinHitRadius,
      top: top - (baseHeight - height) / 2 - pinHitRadius,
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
            left: pinHitRadius,
            top: pinHitRadius,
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
                  angle: -turns * pi / 2,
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
                          child: _componentSymbol(
                            def,
                            Size(width, height),
                            isSelected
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
                            angle: turns * pi / 2,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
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
