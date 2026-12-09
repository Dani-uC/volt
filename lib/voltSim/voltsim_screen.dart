import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:google_nav_bar/google_nav_bar.dart';
import 'package:flutter/services.dart';

import 'canvas_capture.dart';
import 'circuit_canvas.dart';
import 'circuit_model.dart';
import 'parts_drawer.dart';
import 'settings_drawer.dart';
import 'circuit_file_section.dart'
    show circuitSourceOf, rememberCircuitSource;
import 'circuit_serializer.dart';
import 'sound_service.dart';
import '../digitalSim/digital_palette.dart' show kDigitalPalette;
import 'voltsim_toolbar.dart';
import 'voltSim_Engine/sim_controller.dart';
import 'sim_output_panel.dart';
import 'floating_speed_slider.dart';
import 'sim_view.dart';
import 'sim_display_options.dart';
import 'voltsim_prefs.dart';
import 'ai/ai_circuit_builder.dart';
import 'ai/ai_context.dart';
import 'ai/voltsim_assistant_sheet.dart';
import '../digitalSim/digital_palette.dart' show kDigitalCategories;
import '../digitalSim/digital_sim_controller.dart';
import '../digitalSim/logic_analyzer_panel.dart';

/// Which simulator a [VoltSimScreen] runs.
enum SimulatorMode { analog, digital }

/// One screen for both simulators: the same canvas, parts drawer, toolbar
/// and properties panel, driven by a [SimView] backend. The analog mode is
/// unchanged; digital mode swaps in the logic engine, its parts catalogue,
/// a logic analyzer and a speed control.
class VoltSimScreen extends StatefulWidget {
  const VoltSimScreen({
    super.key,
    this.mode = SimulatorMode.analog,
    this.isActive = true,
    this.onSwitchSimulator,
    this.initialCircuitJson,
    this.initialCloudId,
    this.initialCircuitName,
    this.initialCircuit,
    this.lessonTitle,
    this.lessonHint,
    this.onSaveToLesson,
    this.saveToLessonLabel = 'Save to lesson',
    this.autoRun = false,
    this.lessonSettings,
    this.onLessonSettingsChanged,
  });

  /// Circuit as a JSON map (see [circuitToJson]) to open instead of an empty
  /// board. Used when a lesson window is expanded to full VoltSim.
  final Map<String, dynamic>? initialCircuit;

  /// When set, a "Lesson · title" pill is shown over the canvas that returns
  /// to the lesson.
  final String? lessonTitle;
  final String? lessonHint;

  /// Author mode (admin): shows a "Save to lesson" button. It is called with
  /// the current circuit as JSON.
  final void Function(Map<String, dynamic> circuit)? onSaveToLesson;

  /// Text on the [onSaveToLesson] button ("Submit circuit" for learners).
  final String saveToLessonLabel;

  /// Start the simulation as soon as the circuit has loaded.
  final bool autoRun;

  /// Settings stored with a lesson window (see [LessonSimSettings]). When
  /// given, they replace the user's own speed / time-step / display settings
  /// for this screen, and nothing changed here is saved to the user's own
  /// settings.
  final Map<String, dynamic>? lessonSettings;

  /// Author mode: called with the new settings whenever they are changed, so
  /// the lesson step can keep them. Also switches the screen to lesson
  /// settings even when [lessonSettings] is still empty.
  final void Function(Map<String, dynamic> settings)? onLessonSettingsChanged;

  /// A circuit to load as soon as the screen opens (from the lab screen).
  final String? initialCircuitJson;

  /// If it came from the cloud: its id and name, so edits can be saved back.
  final String? initialCloudId;
  final String? initialCircuitName;

  final SimulatorMode mode;

  /// False while another simulator is showing: a running simulation is
  /// paused so it does not burn CPU in the background.
  final bool isActive;

  /// Called by the toolbar's analog/digital switch button.
  final VoidCallback? onSwitchSimulator;

  @override
  State<VoltSimScreen> createState() => _VoltSimScreenState();
}

class _VoltSimScreenState extends State<VoltSimScreen>
    with WidgetsBindingObserver {
  // Phosphor green, same as the VoltSim toolbar / drawers.
  static const _aiGreen = Color(0xFF46F0A0);

  late final SimView sim = widget.mode == SimulatorMode.digital
      ? DigitalSimController()
      : SimController();
  final board = CircuitBoard();

  final GlobalKey<CircuitCanvasState> _canvasKey =
      GlobalKey<CircuitCanvasState>();
  final GlobalKey<SimOutputPanelState> _outputKey =
      GlobalKey<SimOutputPanelState>();

  // Canvas picture capture for "Share to community".
  final GlobalKey _captureKey = GlobalKey(debugLabel: 'voltsim-capture');

  String? _selectedComponentId;

  // GNav selection
  int _selectedIndex = 1;

  // Drawer states
  bool _partsOpen = false;
  bool _settingsOpen = false;

  /// Pinned panels stay open while building: tapping the canvas, going back
  /// or opening the other panel does not close them (only the pin, or the
  /// panel's own tab, does).
  bool _partsLocked = false;
  bool _settingsLocked = false;

  /// A panel is open that is not pinned (so back / a canvas tap closes it).
  bool get _unpinnedOpen =>
      (_partsOpen && !_partsLocked) || (_settingsOpen && !_settingsLocked);

  // Settings
  // Grid and snapping are always on (no longer user options).
  final bool _gridType = true;
  final bool _snapToGrid = true;

  String get _simulatorId => widget.mode == SimulatorMode.digital
      ? kSimulatorDigital
      : kSimulatorAnalog;

  /// Free play in the lab (not a lesson window / task / editor): only these
  /// sessions keep an autosaved draft.
  bool get _keepsDraft =>
      widget.lessonTitle == null &&
      widget.onSaveToLesson == null &&
      widget.initialCircuit == null;

  VoidCallback? _stopSavingPrefs;

  /// Display switches private to a lesson window (null = the user's own).
  SimDisplayOptions? _lessonOptions;

  bool get _lessonScoped =>
      widget.onLessonSettingsChanged != null ||
      LessonSimSettings.has(widget.lessonSettings);
  DraftAutosaver? _drafts;
  bool _engineReady = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Spin up the engine isolate, then load whatever is on the board.
    SoundService.instance.ensureLoaded();
    _lastCount = board.components.length;
    board.addListener(_soundOnBoardChange);
    _loadInitialCircuit();
    // Speed / time-step settings stay as the user last set them.
    if (_lessonScoped) {
      final opts = _lessonOptions = SimDisplayOptions.scoped(
        widget.lessonSettings,
      );
      LessonSimSettings.apply(sim, opts, widget.lessonSettings);
      final changed = widget.onLessonSettingsChanged;
      if (changed != null) {
        _stopSavingPrefs = LessonSimSettings.track(sim, opts, changed);
      }
    } else {
      _stopSavingPrefs = VoltSimPrefs.attach(sim);
    }
    if (_keepsDraft) {
      _drafts = DraftAutosaver(
        board: board,
        simulator: _simulatorId,
        source: () => circuitSourceOf(board),
      );
      if (widget.initialCircuitJson == null) _restoreDraft();
    }
    if (widget.autoRun) sim.addListener(_autoStartWhenReady);
    sim.init().then((_) {
      _engineReady = true;
      if (mounted) sim.rebuild(board);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving the app (or it being killed from the background): save now.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _drafts?.flush();
    }
  }

  /// Brings back the circuit that was on the board when VoltSim was last
  /// closed, so closing it by mistake never loses work.
  Future<void> _restoreDraft() async {
    final draft = await VoltSimDrafts.load(_simulatorId);
    if (draft == null || !mounted || board.components.isNotEmpty) return;
    final digital = widget.mode == SimulatorMode.digital;
    final CircuitDocument doc;
    try {
      doc = decodeCircuit(
        draft.json,
        catalogue: digital ? kDigitalPalette : null,
        simulator: _simulatorId,
      );
    } catch (_) {
      return; // an unreadable draft is simply ignored
    }
    if (doc.components.isEmpty && (doc.notes?.isEmpty ?? true)) return;
    _drafts?.quietly(
      () => SoundService.instance.quietly(
        () => board.loadCircuit(
          newComponents: doc.components,
          newWires: doc.wires,
          nextId: doc.nextId,
          notes: doc.notes,
        ),
      ),
    );
    _lastCount = board.components.length;
    final id = draft.cloudId;
    if (id != null) rememberCircuitSource(board, id, draft.cloudName ?? '');
    if (_engineReady) sim.rebuild(board);
    setState(() {});
    final center = doc.center;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (center != null) _canvasKey.currentState?.centerOnGrid(center);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 10),
            content: Row(
              children: [
                const Expanded(child: Text('Restored your last circuit')),
                TextButton(
                  onPressed: () =>
                      ScaffoldMessenger.of(context).hideCurrentSnackBar(),
                  child: const Text('Continue'),
                ),
                TextButton(
                  onPressed: () {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    if (!mounted) return;
                    sim.stop();
                    board.clearAll();
                    _lastCount = 0;
                    _selectedComponentId = null;
                    sim.rebuild(board);
                    setState(() {});
                  },
                  child: const Text('Start fresh'),
                ),
              ],
            ),
          ),
        );
    });
  }

  int _lastCount = 0;

  bool _autoStarted = false;

  /// Lessons open VoltSim already running (analog engine only).
  void _autoStartWhenReady() {
    final s = sim;
    if (_autoStarted || s is! SimController) return;
    if (!s.circuitLoaded || s.running) return;
    _autoStarted = true;
    s.removeListener(_autoStartWhenReady);
    s.start();
  }

  /// Click when a part is placed, a different one when a part is removed.
  void _soundOnBoardChange() {
    final n = board.components.length;
    if (n > _lastCount) {
      SoundService.instance.play(Sfx.add);
    } else if (n < _lastCount) {
      SoundService.instance.play(Sfx.remove);
    }
    _lastCount = n;
  }

  void _loadInitialCircuit() {
    final text =
        widget.initialCircuitJson ??
        (widget.initialCircuit == null
            ? null
            : jsonEncode(widget.initialCircuit));
    if (text == null) return;
    final digital = widget.mode == SimulatorMode.digital;
    try {
      final doc = decodeCircuit(
        text,
        catalogue: digital ? kDigitalPalette : null,
        simulator: digital ? kSimulatorDigital : kSimulatorAnalog,
      );
      SoundService.instance.quietly(
        () => board.loadCircuit(
          newComponents: doc.components,
          newWires: doc.wires,
          nextId: doc.nextId,
          notes: doc.notes,
        ),
      );
      _lastCount = board.components.length;
      final id = widget.initialCloudId;
      if (id != null) {
        rememberCircuitSource(board, id, widget.initialCircuitName ?? '');
      }
      SoundService.instance.play(Sfx.load);
      final center = doc.center;
      if (center != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _canvasKey.currentState?.centerOnGrid(center);
        });
      }
    } catch (_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't open that circuit.")),
        );
      });
    }
  }

  @override
  void didUpdateWidget(covariant VoltSimScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive && !widget.isActive) sim.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopSavingPrefs?.call();
    _lessonOptions?.dispose();
    _drafts?.dispose();
    board.removeListener(_soundOnBoardChange);
    sim.dispose(); // kills the isolate
    super.dispose();
  }

  /// Closes the panels that are not pinned.
  void _closeDrawers() {
    setState(() {
      _partsOpen = _partsOpen && _partsLocked;
      _settingsOpen = _settingsOpen && _settingsLocked;
      _selectedIndex = 1; // Canvas
    });
  }

  /// Wraps a side panel with a lock button in its top-right corner.
  Widget _pinnable({
    required bool locked,
    required VoidCallback onToggle,
    required Widget child,
  }) {
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          top: MediaQuery.of(context).padding.top + 6,
          right: 6,
          child: Tooltip(
            message: locked ? 'Unlock panel' : 'Keep panel open',
            child: Material(
              color: locked ? const Color(0xFF46F0A0) : const Color(0xFF2A3342),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onToggle,
                child: SizedBox(
                  width: 34,
                  height: 34,
                  child: Icon(
                    locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                    size: 18,
                    color: locked ? const Color(0xFF06281A) : Colors.white70,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _onGNavTap(int index) {
    setState(() {
      switch (index) {
        case 0: // Parts
          if (_partsOpen) {
            _partsOpen = false;
            _partsLocked = false;
            _selectedIndex = 1;
          } else {
            _partsOpen = true;
            if (!_settingsLocked) _settingsOpen = false;
            _selectedIndex = 0;
          }
          break;

        case 1: // Canvas
          _partsOpen = _partsOpen && _partsLocked;
          _settingsOpen = _settingsOpen && _settingsLocked;
          _selectedIndex = 1;
          break;

        case 2: // Settings
          if (_settingsOpen) {
            _settingsOpen = false;
            _settingsLocked = false;
            _selectedIndex = 1;
          } else {
            _settingsOpen = true;
            if (!_partsLocked) _partsOpen = false;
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
    // The oscilloscope belongs to the analog simulator only.
    final s = sim;
    if (s is! SimController) return;
    final AddTraceResult result;
    if (componentId != null) {
      result = s.addComponentTrace(componentId);
    } else if (wireId != null) {
      result = s.addWireTrace(wireId);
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

  void _openAssistant() {
    showVoltSimAssistant(
      context,
      board: board,
      sim: sim,
      onApply: _applyAiCircuit,
      onUndo: _undo,
    );
  }

  /// Loads an AI-built circuit (already validated by [AiCircuitBuilder]) as
  /// ONE undo step and hands it to the engine. Returns the engine's complaint,
  /// or null when it accepted the circuit.
  Future<String?> _applyAiCircuit(AiBuildResult result) async {
    sim.stop();
    SoundService.instance.quietly(() => AiCircuitBuilder.apply(board, result));
    _lastCount = board.components.length;
    _selectedComponentId = null;
    SoundService.instance.play(Sfx.load);
    sim.rebuild(board);

    final center = result.document.center;
    if (center != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _canvasKey.currentState?.centerOnGrid(center);
      });
    }

    // The analog rebuild is debounced (50 ms); let it clear the previous
    // circuit's errors before asking the engine for its verdict.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final s = sim;
    return awaitEngineVerdict(
      sim,
      isReady: () => s is SimController ? s.circuitLoaded : true,
    );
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
    final s = sim;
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
          canPop: !_unpinnedOpen,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (_unpinnedOpen) _closeDrawers();
          },
          child: CanvasCaptureScope(
            boundaryKey: _captureKey,
            closeDrawers: () {
              if (_unpinnedOpen) _closeDrawers();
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
              onSwitchSimulator: widget.onSwitchSimulator,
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
                  child: RepaintBoundary(
                    key: _captureKey,
                    child: CircuitCanvas(
                    key: _canvasKey,
                    board: board,
                    sim: sim,
                    gridType: _gridType,
                    snapToGrid: _snapToGrid,
                    onSelectionChanged: _onComponentSelectionChanged,
                    onBackgroundTap: () {
                      if (_unpinnedOpen) _closeDrawers();
                    },
                    onTopologyChanged: () => sim.rebuild(board),
                    onInspect: _inspectOnScope,
                    displayOptions: _lessonOptions,
                  ),
                  ),
                ),
                if (s is SimController)
                  Positioned.fill(
                    child: FloatingSpeedSlider(sim: s, options: _lessonOptions),
                  ),
                // Analog: floating monitor. It positions itself (draggable)
                // inside the full-size area; empty space stays click-through.
                if (s is SimController)
                  Positioned.fill(child: SimOutputPanel(key: _outputKey, sim: s))
                // Digital: logic analyzer (timing diagram) in the top-left.
                else if (s is DigitalSimController)
                  Positioned(
                    left: 8,
                    top: 8,
                    // Leave the right-hand 72px free for the AI button so the
                    // analyzer never sits underneath it.
                    width: (MediaQuery.sizeOf(context).width - 8 - 72)
                        .clamp(200.0, 440.0)
                        .toDouble(),
                    child: LogicAnalyzerPanel(sim: s),
                  ),

                // Lesson context pill (when opened from a lesson window).
                if (widget.lessonTitle != null)
                  Positioned(
                    left: 12,
                    top: 10,
                    child: Material(
                      color: const Color(0xFF35D6B0),
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => Navigator.of(context).maybePop(),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 7, 14, 7),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.chevron_left_rounded,
                                size: 20,
                                color: Color(0xFF04201A),
                              ),
                              Text(
                                'Lesson · ${widget.lessonTitle}',
                                style: const TextStyle(
                                  color: Color(0xFF04201A),
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                // Author mode: save the board back into the lesson step.
                if (widget.onSaveToLesson != null)
                  Positioned(
                    right: 12,
                    top: 10,
                    child: FilledButton.icon(
                      onPressed: () {
                        widget.onSaveToLesson!(circuitToJson(board));
                        Navigator.of(context).maybePop();
                      },
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text(widget.saveToLessonLabel),
                    ),
                  ),

                // AI assistant: round floating button, top-right corner
                // (below the author's "Save to lesson" button when shown).
                Positioned(
                  right: 12,
                  top: widget.onSaveToLesson != null ? 64 : 10,
                  child: Tooltip(
                    message: 'AI assistant',
                    child: Material(
                      color: _aiGreen,
                      shape: const CircleBorder(),
                      elevation: 3,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _openAssistant,
                        child: const SizedBox(
                          width: 48,
                          height: 48,
                          child: Icon(
                            Icons.auto_awesome,
                            color: Color(0xFF06281A),
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                  ),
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
                    child: _pinnable(
                      locked: _partsLocked,
                      onToggle: () => setState(() => _partsLocked = !_partsLocked),
                      child: PartsDrawer(
                      categories: s is DigitalSimController
                          ? kDigitalCategories
                          : null,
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
                        if (def.isLabel) {
                          board.addNote(visibleCenter);
                          setState(() {});
                          return;
                        }
                        setState(() {
                          board.addComponentNear(def, visibleCenter);
                        });
                        sim.rebuild(board);
                      },
                    ),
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
                    child: _pinnable(
                      locked: _settingsLocked,
                      onToggle: () =>
                          setState(() => _settingsLocked = !_settingsLocked),
                      child: SettingsDrawer(
                      sim: s is SimController ? s : null,
                      digitalSection: s is DigitalSimController
                          ? DigitalSpeedSection(sim: s)
                          : null,
                      board: board,
                      displayOptions: _lessonOptions,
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
      ),
    );
  }
}
