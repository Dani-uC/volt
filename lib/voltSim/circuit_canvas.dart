import 'package:flutter/material.dart';
import 'circuit_symbols.dart';
import 'circuit_grid.dart';
import 'circuit_model.dart';
import 'component_properties_panel.dart';
import 'wire_router.dart';

/// Draws a palette component directly with CustomPainter so the symbol
/// stays vector-sharp while the whole canvas is zoomed by InteractiveViewer.
Widget _componentSymbol(ComponentDef def, Size boxSize, {int rotationQuarterTurns = 0}) {
  return CustomPaint(
    size: boxSize,
    painter: CircuitSymbolPainter(
      definition: def,
      rotationQuarterTurns: rotationQuarterTurns,
    ),
  );
}

class CircuitCanvas extends StatefulWidget {
  final bool gridType;
  final CircuitBoard board;
  final bool snapToGrid;

  /// Called (in addition to internally deselecting any selected
  /// component) whenever the user taps empty grid space — the
  /// canvas's own background-tap handler now wins Flutter's gesture
  /// arena over any GestureDetector a parent might wrap around this
  /// widget, so a parent that needs to react to a background tap
  /// (e.g. closing side drawers) must do so through this callback,
  /// not its own onTap.
  final VoidCallback? onBackgroundTap;

  const CircuitCanvas({
    super.key,
    this.gridType = true,
    required this.board,
    this.snapToGrid = true,
    this.onBackgroundTap,
  });

  @override
  State<CircuitCanvas> createState() => _CircuitCanvasState();
}

class _CircuitCanvasState extends State<CircuitCanvas> {
  // Must match CircuitGrid's gridSize.
  static const double cellSize = 20.0;

  static const double canvasSize = 4000.0;

  // ------------------------------------------------------------
  // WIRING STATE
  // ------------------------------------------------------------

  /// The first pin selected when creating a wire.
  PinRef? _selectedWirePin;

  // ------------------------------------------------------------
  // COMPONENT SELECTION (drives the properties panel)
  // ------------------------------------------------------------

  /// The component currently selected for editing. Independent of
  /// _selectedWirePin — selecting a component for editing and mid-wire
  /// pin selection don't conflict.
  String? _selectedComponentId;

  // ------------------------------------------------------------
  // COMPONENT MOVEMENT
  // ------------------------------------------------------------

  String? _movingComponentId;

  Offset? _moveStartGridPos;

  Offset _moveAccumulatedPixels = Offset.zero;

  // ------------------------------------------------------------
  // BOARD LISTENER
  // ------------------------------------------------------------

  @override
  void initState() {
    super.initState();

    widget.board.addListener(_onBoardChanged);
  }

  @override
  void didUpdateWidget(
    covariant CircuitCanvas oldWidget,
  ) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.board != widget.board) {
      oldWidget.board.removeListener(_onBoardChanged);

      widget.board.addListener(_onBoardChanged);
    }
  }

  @override
  void dispose() {
    widget.board.removeListener(_onBoardChanged);

    super.dispose();
  }

  void _onBoardChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  // ============================================================
  // TWO-TAP WIRING
  // ============================================================

  void _onPinTap(PinRef pin) {
    // ----------------------------------------------------------
    // FIRST TAP
    // ----------------------------------------------------------

    if (_selectedWirePin == null) {
      setState(() {
        _selectedWirePin = pin;
      });

      return;
    }

    final firstPin = _selectedWirePin!;

    // ----------------------------------------------------------
    // SAME PIN = CANCEL
    // ----------------------------------------------------------

    if (firstPin == pin) {
      setState(() {
        _selectedWirePin = null;
      });

      return;
    }

    // ----------------------------------------------------------
    // SECOND TAP = CREATE WIRE
    // ----------------------------------------------------------

    widget.board.addWire(
      firstPin,
      pin,
    );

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
    });
  }

  void _deselectComponent() {
    setState(() {
      _selectedComponentId = null;
    });
  }

  /// Handles a tap on empty grid space: deselects any selected
  /// component AND forwards to the parent's onBackgroundTap (e.g. to
  /// close side drawers) — both need to happen from this one handler
  /// since a parent's own GestureDetector wrapping CircuitCanvas would
  /// be silently swallowed by this one (nested taps resolve to the
  /// innermost detector, not both).
  void _handleBackgroundTap() {
    _deselectComponent();
    widget.onBackgroundTap?.call();
  }

  void _deleteSelectedComponent() {
    final id = _selectedComponentId;
    if (id == null) return;
    widget.board.removeComponent(id);
    setState(() {
      _selectedComponentId = null;
    });
  }

  // ============================================================
  // COMPONENT MOVEMENT
  // ============================================================

  void _startMove(String componentId) {
    final component =
        widget.board.components[componentId];

    if (component == null) {
      return;
    }

    _movingComponentId = componentId;

    _moveStartGridPos =
        component.gridPosition;

    _moveAccumulatedPixels =
        Offset.zero;
  }

  void _updateMove(Offset pixelDelta) {
    final id = _movingComponentId;

    final start = _moveStartGridPos;

    if (id == null || start == null) {
      return;
    }

    _moveAccumulatedPixels += pixelDelta;

    final newGridPosition =
        start +
        (_moveAccumulatedPixels / cellSize);

    widget.board.moveComponent(
      id,
      newGridPosition,
    );
  }

  void _endMove() {
    final id = _movingComponentId;

    if (id != null && widget.snapToGrid) {
      final component =
          widget.board.components[id];

      if (component != null) {
        final current =
            component.gridPosition;

        widget.board.moveComponent(
          id,
          Offset(
            current.dx.roundToDouble(),
            current.dy.roundToDouble(),
          ),
        );
      }
    }

    _movingComponentId = null;

    _moveStartGridPos = null;

    _moveAccumulatedPixels =
        Offset.zero;
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        ColoredBox(
          color: const Color(0xFF0B0E13),

          child: InteractiveViewer(
            minScale: 0.2,
            maxScale: 5.0,
            constrained: false,

            boundaryMargin:
                const EdgeInsets.all(500),

            child: SizedBox(
              width: canvasSize,
              height: canvasSize,

              child: Stack(
                children: [
                  // =================================================
                  // GRID
                  //
                  // Also the background deselect target: opaque so a
                  // tap that lands directly on a component (drawn on
                  // top, also opaque) is captured there and never
                  // reaches this layer — only taps on genuinely empty
                  // grid space deselect.
                  // =================================================

                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _handleBackgroundTap,
                    child: CustomPaint(
                      size: const Size(
                        canvasSize,
                        canvasSize,
                      ),

                      painter: CircuitGrid(
                        gridType: widget.gridType,
                      ),
                    ),
                  ),

                  // =================================================
                  // WIRES
                  // =================================================

                  IgnorePointer(
                    child: CustomPaint(
                      size: const Size(
                        canvasSize,
                        canvasSize,
                      ),

                      painter: WirePainter(
                        board: widget.board,
                        cellSize: cellSize,
                      ),
                    ),
                  ),

                  // =================================================
                  // COMPONENTS
                  // =================================================

                  for (final component
                      in widget.board.components.values)
                    _PlacedComponentWidget(
                      key: ValueKey(component.id),

                      component: component,

                      cellSize: cellSize,

                      selectedWirePin:
                          _selectedWirePin,

                      isSelected:
                          component.id == _selectedComponentId,

                      onTap: () {
                        _selectComponent(component.id);
                      },

                      onPinTap: (pinIndex) {
                        _onPinTap(
                          PinRef(
                            component.id,
                            pinIndex,
                          ),
                        );
                      },

                      onMoveStart: () {
                        _startMove(
                          component.id,
                        );
                      },

                      onMoveUpdate:
                          _updateMove,

                      onMoveEnd:
                          _endMove,
                    ),
                ],
              ),
            ),
          ),
        ),

        // =====================================================
        // PROPERTIES PANEL
        //
        // Fixed to the screen (outside InteractiveViewer, so it
        // doesn't pan/zoom with the canvas), sliding up from the
        // bottom when a component is selected.
        // =====================================================

        AnimatedPositioned(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          left: 0,
          right: 0,
          bottom: _selectedComponentId != null ? 0 : -260,
          child: _selectedComponentId != null &&
                  widget.board.components[_selectedComponentId] != null
              ? ComponentPropertiesPanel(
                  key: ValueKey(_selectedComponentId),
                  board: widget.board,
                  component: widget.board.components[_selectedComponentId]!,
                  onClose: _deselectComponent,
                  onDelete: _deleteSelectedComponent,
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

// ==================================================================
// PLACED COMPONENT
// ==================================================================

class _PlacedComponentWidget
    extends StatelessWidget {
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

  final void Function(int pinIndex)
      onPinTap;

  final VoidCallback onMoveStart;

  final void Function(Offset delta)
      onMoveUpdate;

  final VoidCallback onMoveEnd;

  @override
  Widget build(BuildContext context) {
    final def = component.def;

    final left =
        component.gridPosition.dx *
        cellSize;

    final top =
        component.gridPosition.dy *
        cellSize;

    final width =
        def.size.width *
        cellSize;

    final height =
        def.size.height *
        cellSize;

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,

      child: Stack(
        clipBehavior: Clip.none,

        children: [
          // ------------------------------------------------------
          // COMPONENT BODY
          // ------------------------------------------------------

          GestureDetector(
            behavior:
                HitTestBehavior.opaque,

            onTap: onTap,

            onPanStart: (_) {
              onMoveStart();
            },

            onPanUpdate: (details) {
              onMoveUpdate(
                details.delta,
              );
            },

            onPanEnd: (_) {
              onMoveEnd();
            },

            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                color: isSelected
                    ? const Color(0x1A5B93FF) // faint accent fill
                    : Colors.transparent,
                border: Border.all(
                  color: isSelected
                      ? const Color(0xFF5B93FF)
                      : Colors.transparent,
                  width: 1.5,
                ),
                boxShadow: isSelected
                    ? const [
                        BoxShadow(
                          color: Color(0x555B93FF),
                          blurRadius: 8,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: Center(
                child: _componentSymbol(
                  def,
                  Size(width, height),
                  rotationQuarterTurns: component.rotationQuarterTurns,
                ),
              ),
            ),
          ),
          // ------------------------------------------------------
          // COMPONENT LABEL
          // ------------------------------------------------------

          Positioned(
            left: -20,
            right: -20,
            top: height + 3,

            child: Text(
              component.label,

              textAlign:
                  TextAlign.center,

              style:
                  const TextStyle(
                color:
                    Colors.white70,

                fontSize: 9,

                fontFamily:
                    'monospace',
              ),
            ),
          ),

          // ------------------------------------------------------
          // PINS
          // ------------------------------------------------------

          for (var i = 0;
              i < def.pins.length;
              i++)
            Positioned(
              left:
                  def.pins[i].dx *
                      cellSize -
                  7,

              top:
                  def.pins[i].dy *
                      cellSize -
                  7,

              child:
                  GestureDetector(
                behavior:
                    HitTestBehavior
                        .opaque,

                onTap: () {
                  onPinTap(i);
                },

                child:
                    _PinIndicator(
                  selected:
                      selectedWirePin ==
                          PinRef(
                            component.id,
                            i,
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
// PIN INDICATOR
// ==================================================================

class _PinIndicator
    extends StatelessWidget {
  const _PinIndicator({
    required this.selected,
  });

  final bool selected;

  @override
  Widget build(
    BuildContext context,
  ) {
    return AnimatedContainer(
      duration:
          const Duration(
        milliseconds: 120,
      ),

      width: 14,
      height: 14,

      decoration: BoxDecoration(
        color: selected
            ? Colors.white
            : const Color(
                0xFF46F0A0,
              ),

        shape: BoxShape.circle,

        border: selected
            ? Border.all(
                color:
                    const Color(
                  0xFF46F0A0,
                ),
                width: 2,
              )
            : null,

        boxShadow: selected
            ? const [
                BoxShadow(
                  color:
                      Color(0x8846F0A0),

                  blurRadius: 8,

                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
    );
  }
}