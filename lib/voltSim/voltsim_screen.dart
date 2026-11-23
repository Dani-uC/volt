import 'package:material_ui/material_ui.dart';
import 'package:google_nav_bar/google_nav_bar.dart';
import 'package:flutter/services.dart';

import 'circuit_canvas.dart';
import 'circuit_model.dart';
import 'parts_drawer.dart';
import 'settings_drawer.dart';
import 'voltsim_toolbar.dart';
import 'voltSim_Engine/sim_controller.dart';
import 'sim_output_panel.dart';

class VoltSimScreen extends StatefulWidget {
  const VoltSimScreen({super.key});

  @override
  State<VoltSimScreen> createState() => _VoltSimScreenState();
}

class _VoltSimScreenState extends State<VoltSimScreen> {
  final SimController sim = SimController();
  final board = CircuitBoard();

  final GlobalKey<CircuitCanvasState> _canvasKey =
      GlobalKey<CircuitCanvasState>();
  final GlobalKey<SimOutputPanelState> _outputKey =
      GlobalKey<SimOutputPanelState>();

  String? _selectedComponentId;

  // GNav selection
  int _selectedIndex = 1;

  // Drawer states
  bool _partsOpen = false;
  bool _settingsOpen = false;

  // Settings
  // Grid and snapping are always on (no longer user options).
  final bool _gridType = true;
  final bool _snapToGrid = true;

  @override
  void initState() {
    super.initState();
    // Spin up the engine isolate, then load whatever is on the board.
    sim.init().then((_) {
      if (mounted) sim.rebuild(board);
    });
  }

  @override
  void dispose() {
    sim.dispose(); // kills the isolate
    super.dispose();
  }

  void _closeDrawers() {
    setState(() {
      _partsOpen = false;
      _settingsOpen = false;
      _selectedIndex = 1; // Canvas
    });
  }

  void _onGNavTap(int index) {
    setState(() {
      switch (index) {
        case 0: // Parts
          if (_partsOpen) {
            _partsOpen = false;
            _selectedIndex = 1;
          } else {
            _partsOpen = true;
            _settingsOpen = false;
            _selectedIndex = 0;
          }
          break;

        case 1: // Canvas
          _partsOpen = false;
          _settingsOpen = false;
          _selectedIndex = 1;
          break;

        case 2: // Settings
          if (_settingsOpen) {
            _settingsOpen = false;
            _selectedIndex = 1;
          } else {
            _settingsOpen = true;
            _partsOpen = false;
            _selectedIndex = 2;
          }
          break;
      }
    });
  }

  void _onComponentSelectionChanged(String? id) {
    if (_selectedComponentId == id) return;

    setState(() {
      _selectedComponentId = id;
    });
  }

  void _undo() {
    if (!board.canUndo) return;
    sim.stop();
    if (board.undo()) sim.rebuild(board);
  }

  void _redo() {
    if (!board.canRedo) return;
    sim.stop();
    if (board.redo()) sim.rebuild(board);
  }

  /// Hold (1 s) on a component or wire: plot it on the (enlarged) scope.
  void _inspectOnScope({String? componentId, String? wireId}) {
    final AddTraceResult result;
    if (componentId != null) {
      result = sim.addComponentTrace(componentId);
    } else if (wireId != null) {
      result = sim.addWireTrace(wireId);
    } else {
      return;
    }

    if (result == AddTraceResult.full) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'The scope is full (5 channels). Remove one to add another.',
            ),
            duration: Duration(seconds: 2),
          ),
        );
    }
    if (result != AddTraceResult.invalid) {
      _outputKey.currentState?.revealScope();
    }
  }

  void _duplicateSelectedComponent() {
    final id = _selectedComponentId;
    if (id == null) return;

    final newId = board.duplicateComponent(id);
    if (newId == null) return;

    sim.rebuild(board);

    // Select the newly created duplicate.
    _canvasKey.currentState?.selectComponent(newId);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
        const SingleActivator(
          LogicalKeyboardKey.keyZ,
          control: true,
          shift: true,
        ): _redo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redo,
      },
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: !_partsOpen && !_settingsOpen,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (_partsOpen || _settingsOpen) {
              _closeDrawers();
            }
          },
          child: Scaffold(
            backgroundColor: const Color(0xFF232A35),

            // --------------------------------------------------
            // TOOLBAR (Run / Pause / Reset wired to the sim)
            // --------------------------------------------------
            appBar: VoltSimToolbar(
              sim: sim,
              board: board,
              selectedComponentId: _selectedComponentId,
              onDuplicate: _duplicateSelectedComponent,
              onUndo: _undo,
              onRedo: _redo,
            ),

            // --------------------------------------------------
            // MAIN AREA
            // --------------------------------------------------
            body: Stack(
              children: [
                // ----------------------------------------------
                // CIRCUIT CANVAS
                //
                // NOTE: no wrapping GestureDetector here anymore: a
                // GestureDetector.onTap OUTSIDE CircuitCanvas and one
                // INSIDE it are nested, not siblings, and Flutter's
                // gesture arena resolves nested taps in favor of the
                // inner one. CircuitCanvas owns background taps itself
                // and exposes onBackgroundTap.
                //
                // onTopologyChanged fires when a wire or component is
                // added/deleted INSIDE the canvas (not on drags).
                // ----------------------------------------------
                Positioned.fill(
                  child: CircuitCanvas(
                    key: _canvasKey,
                    board: board,
                    sim: sim,
                    gridType: _gridType,
                    snapToGrid: _snapToGrid,
                    onSelectionChanged: _onComponentSelectionChanged,
                    onBackgroundTap: () {
                      if (_partsOpen || _settingsOpen) {
                        _closeDrawers();
                      }
                    },
                    onTopologyChanged: () => sim.rebuild(board),
                    onInspect: _inspectOnScope,
                  ),
                ),
                // Floating monitor. It positions itself (draggable) inside
                // the full-size area; empty space stays click-through.
                Positioned.fill(
                  child: SimOutputPanel(key: _outputKey, sim: sim),
                ),

                // ----------------------------------------------
                // PARTS DRAWER (slides from LEFT)
                // ----------------------------------------------
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  left: _partsOpen ? 0 : -300,
                  top: 0,
                  bottom: 0,
                  width: 300,
                  child: Material(
                    elevation: 12,
                    color: const Color(0xFF1A1F29),
                    child: PartsDrawer(
                      onSelect: (def) {
                        // Place immediately and leave the drawer open so
                        // the user can keep tapping parts in.
                        final visibleCenter =
                            _canvasKey.currentState?.visibleCanvasCenterGrid(
                              obscuredLeft: 300,
                            ) ??
                            Offset(
                              CircuitBoard.gridExtent / 2,
                              CircuitBoard.gridExtent / 2,
                            );
                        setState(() {
                          board.addComponentNear(def, visibleCenter);
                        });
                        sim.rebuild(board);
                      },
                    ),
                  ),
                ),

                // ----------------------------------------------
                // SETTINGS DRAWER (slides from RIGHT)
                // ----------------------------------------------
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  right: _settingsOpen ? 0 : -300,
                  top: 0,
                  bottom: 0,
                  width: 300,
                  child: Material(
                    elevation: 12,
                    color: const Color(0xFF1A1F29),
                    child: SettingsDrawer(
                      sim: sim,
                      board: board,
                      onCircuitLoaded: (center) {
                        sim.rebuild(board);
                        _closeDrawers();
                        if (center != null) {
                          // After the drawer has closed, bring the circuit
                          // into view.
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            _canvasKey.currentState?.centerOnGrid(center);
                          });
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),

            // --------------------------------------------------
            // BOTTOM NAVIGATION
            // --------------------------------------------------
            bottomNavigationBar: Container(
              color: const Color(0xFF1A1F29),
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
              child: SafeArea(
                child: GNav(
                  selectedIndex: _selectedIndex,
                  onTabChange: _onGNavTap,
                  backgroundColor: const Color(0xFF1A1F29),
                  color: Colors.white70,
                  activeColor: Colors.white,
                  tabBackgroundColor: const Color(0xFF3A4658),
                  gap: 8,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  tabs: const [
                    GButton(icon: Icons.add, text: 'Parts'),
                    GButton(icon: Icons.memory, text: 'Simulate'),
                    GButton(icon: Icons.settings, text: 'Settings'),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
