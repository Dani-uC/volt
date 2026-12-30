import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:google_nav_bar/google_nav_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'canvas_info.dart';
import '../host/voltsim_host.dart';
import 'dart:async';
import 'dart:io' show File;
import 'desktop/workbench.dart';
import 'desktop/workspace.dart';
import '../mcu/mcu_code_panel.dart';
import '../ic/custom_ic.dart';
import 'desktop/ic_files.dart';
import 'desktop/pcb_export.dart';
import 'desktop/pcb_files.dart';
import 'desktop/rail_actions.dart';
import '../pcb/pcb_drc.dart';
import '../pcb/pcb_editor_screen.dart';
import '../pcb/external_board_loader.dart';
import '../pcb/gerber_viewer_screen.dart';
import '../pcb/kicad_library_browser.dart';
import '../pcb/pcb_gerber_files.dart';
import '../pcb/pcb_layout.dart';
import '../pcb/pcb_store.dart';
import '../pcb/viewer3d/pcb_3d_screen.dart';
import '../mcu/mcu_edit_request.dart';
import '../mcu/cpu_asm.dart' show assembleCpu;
import '../mcu/mcu_lang.dart' show compileSketch;
import 'desktop/side_panels.dart';
import 'circuit_file_io.dart' show kCircuitFileExtension, saveCircuitFileAs;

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
import '../digitalSim/digital_palette.dart'
    show kDigitalCategories, kLogicCategoriesForMixed;
import '../digitalSim/digital_sim_controller.dart';
import '../digitalSim/logic_analyzer_panel.dart';

/// Which simulator a [VoltSimScreen] runs.
/// [circuit] is the merged simulator: analog and logic parts on one board.
enum SimulatorMode { analog, digital, circuit }

/// One screen for both simulators: the same canvas, parts drawer, toolbar
/// and properties panel, driven by a [SimView] backend. The analog mode is
/// unchanged; digital mode swaps in the logic engine, its parts catalogue,
/// a logic analyzer and a speed control.
class VoltSimScreen extends StatefulWidget {
  const VoltSimScreen({
    super.key,
    this.mode,
    this.isActive = true,
    this.onSwitchSimulator,
    this.onSelectMode,
    this.availableModes = const [],
    this.docs,
    this.docId,
    this.initialPath,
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
    this.lockParts = false,
    this.lockSettings = false,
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

  /// Set by a lesson author: the learner cannot open the Parts panel (so
  /// cannot add parts; the AI assistant is hidden too, since it builds
  /// circuits).
  final bool lockParts;

  /// Set by a lesson author: the learner cannot open the Settings panel.
  final bool lockSettings;

  /// A circuit to load as soon as the screen opens (from the lab screen).
  final String? initialCircuitJson;

  /// If it came from the cloud: its id and name, so edits can be saved back.
  final String? initialCloudId;
  final String? initialCircuitName;

  /// Which simulator to open. Null = follow the circuit being opened (a
  /// circuit saved from the digital simulator says so), else analog.
  final SimulatorMode? mode;

  /// False while another simulator is showing: a running simulation is
  /// paused so it does not burn CPU in the background.
  final bool isActive;

  /// Desktop: the open circuits (tabs). [docId] is this screen's entry.
  final DocsController? docs;
  final int? docId;

  /// Where the circuit was opened from (desktop), so Save writes back.
  final String? initialPath;

  /// Called by the toolbar's analog/digital switch button.
  final VoidCallback? onSwitchSimulator;

  /// Desktop editor tabs: pick a mode directly, and which modes exist.
  final ValueChanged<SimulatorMode>? onSelectMode;
  final List<SimulatorMode> availableModes;

  @override
  State<VoltSimScreen> createState() => _VoltSimScreenState();
}

class _VoltSimScreenState extends State<VoltSimScreen>
    with WidgetsBindingObserver {
  // Phosphor green, same as the VoltSim toolbar / drawers.
  static const _aiGreen = Color(0xFF46F0A0);

  late final SimulatorMode _mode = widget.mode ?? _modeOfCircuit();

  SimulatorMode _modeOfCircuit() {
    Object? sim = widget.initialCircuit?['simulator'];
    if (sim == null && widget.initialCircuitJson != null) {
      try {
        final d = jsonDecode(widget.initialCircuitJson!);
        if (d is Map) sim = d['simulator'];
      } catch (_) {}
    }
    return sim == kSimulatorDigital
        ? SimulatorMode.digital
        : (sim == kSimulatorMixed ? SimulatorMode.circuit : SimulatorMode.analog);
  }

  late final SimView sim = _mode == SimulatorMode.digital
      ? DigitalSimController()
      : (SimController()..mixed = _mode == SimulatorMode.circuit);
  final board = CircuitBoard();
  late final McuCodeSession _codeSession = McuCodeSession(board);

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

  /// Desktop / tablet layout: from this width the Parts and Settings panels
  /// are docked beside the canvas (like Figma's side panels) instead of
  /// sliding over it. One codebase serves phone, tablet and desktop.
  static const double _wideWidth = 900;
  static const double _dockWidth = 300;
  bool _dockChecked = false;

  bool _isWide(BuildContext c) => MediaQuery.sizeOf(c).width >= _wideWidth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // First time on a wide screen: open the Parts panel.
    if (!_dockChecked) {
      _dockChecked = true;
      if (_isWide(context) && !widget.lockParts) {
        _partsOpen = true;
        _selectedIndex = 0;
      }
    }
  }

  // Settings
  // Grid and snapping are always on (no longer user options).
  final bool _gridType = true;
  final bool _snapToGrid = true;

  String get _simulatorId => switch (_mode) {
    SimulatorMode.digital => kSimulatorDigital,
    SimulatorMode.circuit => kSimulatorMixed,
    SimulatorMode.analog => kSimulatorAnalog,
  };

  bool get _merged => _mode == SimulatorMode.circuit;

  /// Parts the drawer adds below the analog categories (merged tab only).
  List<MapEntry<String, List<ComponentDef>>> get _extraCategories =>
      _merged
      ? [
          MapEntry('Mixed: Custom ICs', [
            kIcPortDef,
            for (final ic in CustomIcLibrary.instance.all) ic.def,
          ]),
          ...kLogicCategoriesForMixed,
        ]
      : const [];

  /// The logic analyzer's data source: the digital simulator itself, or the
  /// analog engine's logic parts in the merged tab.
  LogicSource? get _logicSource {
    final s = sim;
    if (s is DigitalSimController) return s;
    if (_merged && s is SimController) return s;
    return null;
  }

  /// Free play in the lab (not a lesson window / task / editor): only these
  /// sessions keep an autosaved draft.
  bool get _keepsDraft =>
      widget.docs == null && // desktop documents track their own files
      widget.lessonTitle == null &&
      widget.onSaveToLesson == null &&
      widget.initialCircuit == null;

  VoidCallback? _stopSavingPrefs;

  // ---- desktop documents: name, file, unsaved-changes dot -------------
  late String _name = _initialName();
  String? _path;
  String? _savedText;
  Timer? _dirtyTimer;

  String _initialName() {
    final n = widget.initialCircuitName;
    if (n == null || n.trim().isEmpty) return 'Untitled circuit';
    return circuitNameOfPath(n);
  }

  String _snapshotText() =>
      encodeCircuit(board, pretty: false, simulator: _simulatorId);

  void _markSaved() {
    _savedText = _snapshotText();
    final id = widget.docId;
    if (id != null) widget.docs?.update(id, dirty: false);
  }

  void _onBoardEdited() {
    if (widget.docs == null || widget.docId == null) return;
    _dirtyTimer?.cancel();
    _dirtyTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      widget.docs?.update(
        widget.docId!,
        dirty: _codeSession.hasPending ||
            (_savedText != null && _snapshotText() != _savedText),
      );
    });
  }

  void _onEditRequest() {
    final r = kMcuEditRequests.value;
    if (r == null || !widget.isActive || !_merged) return;
    if (!board.components.containsKey(r.componentId)) return;
    _codeSession.select(r.componentId);
    WorkbenchLayout.instance.openCode();
  }

  /// Ctrl+U in the code editor: put the edited code on the MCUs and run.
  void _uploadCode() {
    final bad = _codeSession.mcus
        .where((c) {
          final code = _codeSession.codeOf(c);
          // The VS8 CPU runs assembly; the others run Arduino-style C++.
          return c.def.engineType == 'dgCpu'
              ? !assembleCpu(code).ok
              : !compileSketch(code).ok;
        })
        .toList();
    if (bad.isNotEmpty) {
      _codeSession.select(bad.first.id);
      _toast('${bad.first.label} has errors. See the Problems tab.');
      return;
    }
    final changed = _codeSession.commit();
    if (!changed) sim.reset(board); // same code: just restart the sketch
    if (!sim.running) _run();
  }

  void _rename(String value) {
    final clean = safeFileName(value);
    final old = _path;
    if (old != null) {
      // Keep the file in step with its name.
      final cut = old.lastIndexOf(RegExp(r'[/\\]'));
      final dir = cut >= 0 ? old.substring(0, cut + 1) : '';
      final ext = old.toLowerCase().endsWith('.json') ? 'json' : 'voltsim';
      final target = '$dir$clean.$ext';
      if (target != old) {
        try {
          if (!File(target).existsSync()) {
            File(old).renameSync(target);
            _path = target;
          } else {
            _toast('A file named "$clean.$ext" already exists there.');
            return;
          }
        } catch (_) {
          // Could not rename on disk; the tab still takes the new name.
        }
      }
    }
    setState(() => _name = clean);
    final id = widget.docId;
    if (id != null) widget.docs?.update(id, name: clean, path: _path);
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Ctrl+S. A circuit with a file is written back; a new one goes into the
  /// workspace folder under its name, without asking.
  Future<void> _save() async {
    _codeSession.commit();
    final text = encodeCircuit(board, simulator: _simulatorId);
    try {
      var path = _path;
      if (path == null) {
        await WorkspaceSettings.instance.load();
        path = await WorkspaceSettings.instance.freePathFor(_name);
      }
      await File(path).writeAsString(text, flush: true);
      _afterSave(path);
    } catch (e) {
      _toast('Could not save: $e');
    }
  }

  /// Ctrl+Shift+S: choose a file name and folder.
  Future<void> _saveAs() async {
    _codeSession.commit();
    final text = encodeCircuit(board, simulator: _simulatorId);
    try {
      final path = await saveCircuitFileAs(
        text,
        fileName: '${safeFileName(_name)}.$kCircuitFileExtension',
      );
      if (path == null) return;
      _afterSave(path, rename: true);
    } catch (e) {
      _toast('Could not save: $e');
    }
  }

  void _afterSave(String path, {bool rename = false}) {
    _path = path;
    if (rename) _name = circuitNameOfPath(path);
    _markSaved();
    final id = widget.docId;
    if (id != null) widget.docs?.update(id, path: path, name: _name);
    if (mounted) setState(() {});
    SoundService.instance.play(Sfx.save);
    _toast('Saved to $path');
  }

  /// Display switches private to a lesson window (null = the user's own).
  SimDisplayOptions? _lessonOptions;
  final CanvasInfo _canvasInfo = CanvasInfo();

  bool get _lessonScoped =>
      widget.onLessonSettingsChanged != null ||
      LessonSimSettings.has(widget.lessonSettings);
  DraftAutosaver? _drafts;
  bool _engineReady = false;

  @override
  void initState() {
    super.initState();
    // Keys are caught for the whole window, not just while one widget has
    // focus: clicking a button, a menu or the canvas moves focus around,
    // which used to silently turn the shortcuts off.
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    WidgetsBinding.instance.addObserver(this);
    // Spin up the engine isolate, then load whatever is on the board.
    SoundService.instance.ensureLoaded();
    _lastCount = board.components.length;
    board.addListener(_soundOnBoardChange);
    board.addListener(_onBoardEdited);
    _codeSession.onPendingChanged = _onBoardEdited;
    kMcuEditRequests.addListener(_onEditRequest);
    CustomIcLibrary.instance.addListener(_onIcLibrary);
    _path = widget.initialPath;
    _loadInitialCircuit();
    // The circuit as it was opened counts as saved.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _markSaved();
    });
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
    var draft = await VoltSimDrafts.load(_simulatorId);
    if (draft == null && _merged) {
      // First time in the merged tab: pick up the last analog or digital
      // circuit left in the old tabs.
      draft = await VoltSimDrafts.load(kSimulatorAnalog) ??
          await VoltSimDrafts.load(kSimulatorDigital);
    }
    if (draft == null || !mounted || board.components.isNotEmpty) return;
    final digital = _mode == SimulatorMode.digital;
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

  /// Lessons open VoltSim already running.
  void _autoStartWhenReady() {
    final s = sim;
    if (_autoStarted || s.running) return;
    final ready = s is SimController
        ? s.circuitLoaded
        : s is DigitalSimController && s.hasCircuit;
    if (!ready) return;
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
    final digital = _mode == SimulatorMode.digital;
    try {
      final doc = decodeCircuit(
        text,
        catalogue: digital ? kDigitalPalette : null,
        simulator: _simulatorId,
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
    RailActions.instance.clearFor(this);
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    WidgetsBinding.instance.removeObserver(this);
    _stopSavingPrefs?.call();
    _lessonOptions?.dispose();
    _canvasInfo.dispose();
    _drafts?.dispose();
    board.removeListener(_soundOnBoardChange);
    board.removeListener(_onBoardEdited);
    kMcuEditRequests.removeListener(_onEditRequest);
    CustomIcLibrary.instance.removeListener(_onIcLibrary);
    _codeSession.dispose();
    _dirtyTimer?.cancel();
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

  int _navNonce = 0;

  /// A locked tab only explains itself; the panel stays shut and the bar
  /// goes back to the Simulate tab.
  void _lockedTabTapped(String what) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('The $what panel is locked by the lesson author.'),
          duration: const Duration(seconds: 2),
        ),
      );
    setState(() {
      _selectedIndex = 1;
      _navNonce++; // rebuild the bar so the locked tab does not stay selected
    });
  }

  void _onGNavTap(int index) {
    if (index == 0 && widget.lockParts) return _lockedTabTapped('Parts');
    if (index == 2 && widget.lockSettings) return _lockedTabTapped('Settings');
    setState(() {
      switch (index) {
        case 0: // Parts
          if (_partsOpen) {
            _partsOpen = false;
            _selectedIndex = 1;
          } else {
            _partsOpen = true;
            if (!_isWide(context)) _settingsOpen = false;
            _selectedIndex = 0;
          }
          break;

        case 1: // Canvas
          if (!_isWide(context)) {
            _partsOpen = false;
            _settingsOpen = false;
          }
          _selectedIndex = 1;
          break;

        case 2: // Settings
          if (_settingsOpen) {
            _settingsOpen = false;
            _selectedIndex = 1;
          } else {
            _settingsOpen = true;
            if (!_isWide(context)) _partsOpen = false;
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
      if (_workbenchOn(context)) {
        WorkbenchLayout.instance.showBottom(WbBottom.scope);
      } else {
        _outputKey.currentState?.revealScope();
      }
    }
  }

  // ================================================================
  // DESKTOP WORKBENCH (VS Code style window). Same screen, same state,
  // same canvas as the phone layout: only the frame around it differs.
  // ================================================================

  static bool get _desktopPlatform =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;

  /// Free play on a desktop-sized window. Lesson windows, tasks and the
  /// lesson editor keep the compact layout.
  bool _workbenchOn(BuildContext c) =>
      _desktopPlatform &&
      // The desktop app always uses the workbench, however narrow the window.
      (_isWide(c) ||
          (VoltSimHost.isInstalled &&
              VoltSimHost.instance.features.workbenchChrome)) &&
      widget.lessonTitle == null &&
      widget.onSaveToLesson == null &&
      !widget.lockParts &&
      !widget.lockSettings;

  void _run() {
    if (sim.errors.isNotEmpty) {
      SoundService.instance.play(Sfx.error);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(sim.errors.first)));
      return;
    }
    sim.start();
  }

  void _onIcLibrary() {
    if (mounted) setState(() {});
  }

  Future<CustomIc?> _pickIc(String title) async {
    final list = CustomIcLibrary.instance.all;
    if (list.isEmpty) {
      _toast('You have no custom ICs yet. Use File > Save as IC.');
      return null;
    }
    return showDialog<CustomIc>(
      context: context,
      builder: (d) => SimpleDialog(
        title: Text(title),
        children: [
          for (final ic in list)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, ic),
              child: Text(
                '${ic.name}  (${ic.pinNames.length} pins)',
              ),
            ),
        ],
      ),
    );
  }

  /// File > Save as IC: turns this circuit into one reusable part.
  Future<void> _saveAsIc() async {
    final name = TextEditingController(text: _name);
    final desc = TextEditingController();
    String? error;
    final ic = await showDialog<CustomIc>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: const Text('Save circuit as an IC'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Place "IC pin" parts where the IC should connect to the '
                  'outside and name each one (its label). They become the '
                  "IC's pins.",
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'IC name'),
                ),
                TextField(
                  controller: desc,
                  decoration: const InputDecoration(
                    labelText: 'Description (optional)',
                  ),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error!,
                      style: const TextStyle(color: Color(0xFFFF6B6B)),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                try {
                  _codeSession.commit();
                  Navigator.pop(
                    d,
                    CustomIc.fromBoard(name.text, desc.text, board),
                  );
                } on CustomIcException catch (e) {
                  setLocal(() => error = e.message);
                }
              },
              child: const Text('Save IC'),
            ),
          ],
        ),
      ),
    );
    if (ic == null || !mounted) return;
    try {
      await IcStore.save(ic);
      _toast('IC "${ic.name}" saved. Find it under Custom ICs in the parts.');
    } catch (e) {
      _toast('Could not save the IC: $e');
    }
  }

  Future<void> _importIc() async {
    try {
      final ic = await IcStore.importFile();
      if (ic != null) _toast('IC "${ic.name}" added.');
    } on CustomIcException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('Could not import the IC: $e');
    }
  }

  /// Opens the board editor: parts with real footprints, placed on a board.
  void _openPcbEditor() {
    if (board.components.isEmpty) {
      _toast('Add some parts first.');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => PcbEditorScreen(board: board, name: _name),
      ),
    );
  }

  /// Writes a KiCad netlist, a JLCPCB-style BOM and a SPICE netlist into a
  /// folder the user chooses, so the circuit can be laid out as a PCB.
  Future<void> _exportPcb() async {
    if (board.components.isEmpty) {
      _toast('Add some parts first.');
      return;
    }
    try {
      final result = await PcbFiles.exportAll(board, _name);
      if (result != null) {
        _toast('PCB files saved: $result');
      }
    } catch (e) {
      _toast('Could not export: $e');
    }
  }

  /// Opens the photo-like 3D view of the board saved by the PCB editor.
  Future<void> _open3d() async {
    if (board.components.isEmpty) {
      _toast('Add some parts first.');
      return;
    }
    try {
      final saved = await PcbStore.load(_name);
      if (saved == null) {
        _toast('Open "PCB board" first: place the parts, route the tracks and save.');
        return;
      }
      final layout = PcbLayout.fromDesign(PcbExport.build(board), saved: saved);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => Pcb3dScreen(layout: layout, name: _name),
        ),
      );
    } catch (e) {
      _toast('Could not open the 3D view: $e');
    }
  }

  /// Writes Gerber and drill files from the board saved by the PCB editor.
  Future<void> _exportGerber() async {
    if (board.components.isEmpty) {
      _toast('Add some parts first.');
      return;
    }
    try {
      final saved = await PcbStore.load(_name);
      if (saved == null) {
        _toast('Open "PCB board" first: place the parts, route the tracks and save.');
        return;
      }
      final layout = PcbLayout.fromDesign(PcbExport.build(board), saved: saved);
      if (layout.tracks.isEmpty) {
        _toast('The board has no tracks yet. Route it in "PCB board" first.');
        return;
      }
      final problems = PcbDrc.run(layout).length;
      final result = await PcbGerberFiles.export(layout, _name);
      if (result != null) {
        _toast(
          problems == 0
              ? 'Gerber files saved: $result'
              : 'Gerber files saved ($problems rule problems still open - '
                    'check them in "PCB board"): $result',
        );
      }
    } catch (e) {
      _toast('Could not export Gerber files: $e');
    }
  }

  Future<void> _exportIc() async {
    final ic = await _pickIc('Export which IC?');
    if (ic == null) return;
    try {
      final path = await IcStore.export(ic);
      if (path != null) _toast('Exported to $path');
    } catch (e) {
      _toast('Could not export the IC: $e');
    }
  }

  Future<void> _editIc() async {
    final ic = await _pickIc('Edit which IC?');
    if (ic == null) return;
    try {
      final path = await IcStore.writeSource(ic);
      widget.docs?.onOpenPath?.call(path);
      _toast('Edit it, then File > Save as IC with the same name.');
    } catch (e) {
      _toast('Could not open the IC: $e');
    }
  }

  Future<void> _deleteIc() async {
    final ic = await _pickIc('Delete which IC?');
    if (ic == null) return;
    try {
      await IcStore.delete(ic);
      _toast('IC "${ic.name}" deleted.');
    } catch (e) {
      _toast('Could not delete the IC: $e');
    }
  }

  Future<void> _confirmClear() async {
    if (board.components.isEmpty && board.wires.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Clear circuit?'),
        content: const Text(
          'This removes all parts and wires. You can undo it afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    sim.stop();
    board.clearAll();
    sim.reset(board);
  }

  void _showShortcuts() {
    final mod = defaultTargetPlatform == TargetPlatform.macOS ? 'Cmd' : 'Ctrl';
    final rows = <(String, String)>[
      ('Run / pause', '$mod+Enter'),
      ('Undo / redo', '$mod+Z, $mod+Shift+Z'),
      ('Select all', '$mod+A'),
      ('Copy / cut / paste', '$mod+C, $mod+X, $mod+V'),
      ('Duplicate', '$mod+D'),
      ('Delete', 'Delete or Backspace'),
      ('Rotate / flip', 'R, H'),
      ('Nudge selection', 'Arrow keys (Shift = 5 cells)'),
      ('Clear selection', 'Esc'),
      ('Select several parts', 'Drag a box on empty canvas'),
      ('Pan', 'Mouse wheel, middle button, or Space + drag'),
      ('Zoom', '$mod + wheel, $mod+Plus, $mod+Minus'),
      ('Fit circuit', '$mod+0'),
      ('Side bar', '$mod+B'),
      ('Oscilloscope panel', '$mod+J'),
      ('AI chat', '$mod+Alt+B'),
      ('Right-click', 'Menu for the part, wire or canvas'),
    ];
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Keyboard shortcuts'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final r in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 2, child: Text(r.$1)),
                        Expanded(
                          flex: 3,
                          child: Text(
                            r.$2,
                            style: const TextStyle(color: Color(0xFF7C8798)),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  List<WbMenu> _wbMenus() {
    final layout = WorkbenchLayout.instance;
    final mod = defaultTargetPlatform == TargetPlatform.macOS ? 'Cmd+' : 'Ctrl+';
    final digital = sim is DigitalSimController;
    return [
      WbMenu('File', [
        WbMenuItem(
          'New circuit',
          shortcut: '${mod}N',
          onTap: () => widget.docs?.onNew?.call(_mode),
        ),
        WbMenuItem(
          'Open file...',
          shortcut: '${mod}O',
          onTap: () => widget.docs?.onOpenDialog?.call(),
        ),
        WbMenuItem(
          'Open recent / workspace',
          onTap: () => layout.openSide(WbSide.files),
        ),
        const WbMenuItem.divider(),
        WbMenuItem('Save', shortcut: '${mod}S', onTap: _save),
        WbMenuItem('Save as...', shortcut: '${mod}Shift+S', onTap: _saveAs),
        WbMenuItem('PCB board...', onTap: _openPcbEditor),
        WbMenuItem('3D view of the board...', onTap: _open3d),
        WbMenuItem('Gerber files for fabrication...', onTap: _exportGerber),
        WbMenuItem('Export for PCB (KiCad, JLCPCB)...', onTap: _exportPcb),
        if (_merged) ...[
          const WbMenuItem.divider(),
          WbMenuItem('Save as IC...', onTap: _saveAsIc),
          WbMenuItem('Edit IC...', onTap: _editIc),
          WbMenuItem('Import IC...', onTap: _importIc),
          WbMenuItem('Export IC...', onTap: _exportIc),
          WbMenuItem('Delete IC...', onTap: _deleteIc),
        ],
        const WbMenuItem.divider(),
        WbMenuItem(
          'Close circuit',
          shortcut: '${mod}W',
          onTap: () {
            final id = widget.docId;
            if (id != null) widget.docs?.onClose?.call(id);
          },
        ),
        WbMenuItem('Clear canvas', onTap: _confirmClear),
        if (VoltSimHost.isInstalled &&
            VoltSimHost.instance.onAccount != null) ...[
          const WbMenuItem.divider(),
          WbMenuItem(
            'Account (${VoltSimHost.instance.accountLabel?.call() ?? 'signed in'})...',
            onTap: () => layout.openSide(WbSide.account),
          ),
        ],
      ]),
      WbMenu('Edit', [
        WbMenuItem('Undo', shortcut: '${mod}Z', onTap: _undo),
        WbMenuItem('Redo', shortcut: '${mod}Y', onTap: _redo),
        const WbMenuItem.divider(),
        WbMenuItem('Cut', shortcut: '${mod}X', onTap: () => _canvasKey.currentState?.cutSelection()),
        WbMenuItem('Copy', shortcut: '${mod}C', onTap: () => _canvasKey.currentState?.copySelection()),
        WbMenuItem('Paste', shortcut: '${mod}V', onTap: () => _canvasKey.currentState?.paste()),
        WbMenuItem(
          'Duplicate',
          shortcut: '${mod}D',
          onTap: () => _canvasKey.currentState?.duplicateSelection(),
        ),
        const WbMenuItem.divider(),
        WbMenuItem('Select all', shortcut: '${mod}A', onTap: () => _canvasKey.currentState?.selectAll()),
        WbMenuItem('Delete', shortcut: 'Del', onTap: () => _canvasKey.currentState?.deleteSelection()),
      ]),
      WbMenu('View', [
        WbMenuItem(
          'Parts',
          checked: layout.sidebarOpen && layout.side == WbSide.parts,
          onTap: () => layout.openSide(WbSide.parts),
        ),
        WbMenuItem(
          'Files',
          checked: layout.sidebarOpen && layout.side == WbSide.files,
          onTap: () => layout.openSide(WbSide.files),
        ),
        WbMenuItem(
          'Settings',
          checked: layout.sidebarOpen && layout.side == WbSide.settings,
          onTap: () => layout.openSide(WbSide.settings),
        ),
        if (_merged)
          WbMenuItem(
            'Code editor',
            shortcut: '${mod}E',
            checked: layout.codeOpen,
            onTap: layout.toggleCode,
          ),
        WbMenuItem(
          'Side bar',
          shortcut: '${mod}B',
          checked: layout.sidebarOpen,
          onTap: layout.toggleSidebar,
        ),
        WbMenuItem(
          digital ? 'Logic analyzer' : 'Oscilloscope',
          shortcut: '${mod}J',
          checked: layout.bottomOpen,
          onTap: layout.toggleBottom,
        ),
        WbMenuItem(
          'AI chat',
          shortcut: '${mod}Alt+B',
          checked: layout.chatOpen,
          onTap: layout.toggleChat,
        ),
        const WbMenuItem.divider(),
        WbMenuItem('Zoom in', shortcut: '$mod+', onTap: () => _canvasKey.currentState?.zoomBy(1.25)),
        WbMenuItem('Zoom out', shortcut: '$mod-', onTap: () => _canvasKey.currentState?.zoomBy(0.8)),
        WbMenuItem(
          'Fit circuit',
          shortcut: '${mod}0',
          onTap: () => _canvasKey.currentState?.fitToContent(maxScale: 1.5),
        ),
      ]),
      WbMenu('Simulate', [
        WbMenuItem(
          sim.running ? 'Pause' : 'Run',
          shortcut: '${mod}Enter',
          onTap: sim.running ? sim.stop : _run,
        ),
        WbMenuItem('Reset', onTap: () => sim.reset(board)),
        if (sim.supportsStepping) WbMenuItem('Step', onTap: sim.stepOnce),
      ]),
      WbMenu('Help', [
        WbMenuItem('Keyboard shortcuts', onTap: _showShortcuts),
      ]),
    ];
  }

  Widget _wbParts() {
    final s = sim;
    return PartsDrawer(
      categories: s is DigitalSimController ? kDigitalCategories : null,
      extraCategories: _extraCategories,
      onSelect: (def) {
        final center =
            _canvasKey.currentState?.visibleCanvasCenterGrid() ??
            Offset(CircuitBoard.gridExtent / 2, CircuitBoard.gridExtent / 2);
        if (def.isLabel) {
          board.addNote(center);
          setState(() {});
          return;
        }
        setState(() {
          board.addComponentNear(def, center);
        });
        sim.rebuild(board);
      },
    );
  }

  String _modeLabelOf(OpenDoc d) => switch (d.mode) {
    SimulatorMode.analog => 'Analog',
    SimulatorMode.digital => 'Digital',
    SimulatorMode.circuit => 'Mixed',
  };

  Widget _wbFiles() {
    final docs = widget.docs;
    if (docs == null) return const SizedBox.shrink();
    return FilesPanel(
      docs: docs,
      board: board,
      simulator: _simulatorId,
      modeLabel: _modeLabelOf,
      onCircuitLoaded: (center) {
        sim.rebuild(board);
        if (center != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _canvasKey.currentState?.centerOnGrid(center);
          });
        }
      },
    );
  }

  Widget _wbSettings() {
    return Column(
      children: [
        const WorkspaceSection(),
        Expanded(child: _wbSettingsBody()),
      ],
    );
  }

  Widget _wbSettingsBody() {
    final s = sim;
    return SettingsDrawer(
      showFileSection: false,
      sim: s is SimController ? s : null,
      digitalSection: s is DigitalSimController
          ? DigitalSpeedSection(sim: s)
          : null,
      simulator: _simulatorId,
      board: board,
      displayOptions: _lessonOptions,
      onCircuitLoaded: (center) {
        sim.rebuild(board);
        if (center != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _canvasKey.currentState?.centerOnGrid(center);
          });
        }
      },
    );
  }

  Widget _buildWorkbench(BuildContext context) {
    final s = sim;
    final name = _name;
    final kind = _merged
        ? 'Mixed'
        : (s is DigitalSimController ? 'Digital' : 'Analog');
    RailActions.instance.setFor(this, [
      RailAction(
        Icons.developer_board_outlined,
        'PCB board: place parts and route tracks',
        _openPcbEditor,
      ),
      RailAction(
        Icons.view_in_ar_outlined,
        '3D view of the board',
        _open3d,
      ),
      RailAction(
        Icons.folder_zip_outlined,
        'Gerber and drill files for a PCB maker (JLCPCB)',
        _exportGerber,
      ),
      RailAction(
        Icons.layers_outlined,
        'Open Gerber / Drill viewer',
        () => GerberViewerScreen.open(context),
      ),
      RailAction(
        Icons.folder_open_outlined,
        'Open external PCB (.kicad_pcb / .voltpcb / Gerber .zip) in router',
        () async {
          try {
            final loaded = await ExternalBoardLoader.pickAndLoad();
            if (loaded == null || !context.mounted) return;
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => PcbEditorScreen(
                  initialLayout: loaded.layout,
                  name: loaded.name,
                ),
              ),
            );
          } catch (e) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Could not open PCB: $e')),
            );
          }
        },
      ),
      RailAction(
        Icons.memory_outlined,
        'Browse KiCad schematic symbols & PCB footprints',
        () => KicadLibraryBrowserScreen.open(context),
      ),
      RailAction(
        Icons.ios_share,
        'Export for KiCad / JLCPCB (netlist, BOM, SPICE)',
        _exportPcb,
      ),
    ]);
    return Scaffold(
      backgroundColor: kWbBg,
      body: Workbench(
        sim: s,
        board: board,
        info: _canvasInfo,
        title: '${name == null || name.isEmpty ? 'Untitled circuit' : name}'
            ' - VoltSim ($kind)',
        menus: _wbMenus,
        onSwitchSimulator: widget.onSwitchSimulator,
        mode: _mode,
        modes: widget.availableModes,
        onSelectMode: widget.onSelectMode,
        onRun: () => s.running ? s.stop() : _run(),
        onReset: () => s.reset(board),
        onStep: s.supportsStepping ? s.stepOnce : null,
        onUndo: _undo,
        onRedo: _redo,
        onDuplicate: () => _canvasKey.currentState?.duplicateSelection(),
        onClear: _confirmClear,
        onZoomIn: () => _canvasKey.currentState?.zoomBy(1.25),
        onZoomOut: () => _canvasKey.currentState?.zoomBy(0.8),
        onFit: () => _canvasKey.currentState?.fitToContent(maxScale: 1.5),
        partsView: _wbParts(),
        settingsView: _wbSettings(),
        filesView: _wbFiles(),
        accountView: const AccountPanel(),
        docs: widget.docs,
        circuitName: _name,
        onRename: _rename,
        codeView: _merged
            ? McuCodePanel(
                session: _codeSession,
                sim: s,
                onUpload: _uploadCode,
                onToggleRun: () => sim.running ? sim.stop() : _run(),
                onClose: WorkbenchLayout.instance.toggleCode,
              )
            : null,
        chatBuilder: () => VoltSimAssistantSheet(
          board: board,
          sim: sim,
          onApply: _applyAiCircuit,
          onUndo: _undo,
          docked: true,
          onClose: WorkbenchLayout.instance.toggleChat,
        ),
        scopeView: s is SimController
            ? SimOutputPanel(key: _outputKey, sim: s, docked: true)
            : null,
        readoutsView: s is SimController
            ? SimOutputPanel(sim: s, docked: true, readoutsOnly: true)
            : null,
        logicView: _logicSource == null
            ? null
            : LogicAnalyzerPanel(sim: _logicSource!, docked: true),
        editor: Stack(
          children: [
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
                  onTopologyChanged: () => sim.rebuild(board),
                  onInspect: _inspectOnScope,
                  displayOptions: _lessonOptions,
                  dockedPanel: true,
                  dockedPanelTop: 0,
                  info: _canvasInfo,
                ),
              ),
            ),
            if (s is SimController)
              Positioned.fill(
                child: FloatingSpeedSlider(sim: s, options: _lessonOptions),
              ),
          ],
        ),
      ),
    );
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

  /// True while the user is typing in a text field (keys belong to it).
  bool _typingInField() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// Desktop keys. Ctrl on Windows/Linux, Cmd on macOS.
  ///   Ctrl+Z / Ctrl+Shift+Z / Ctrl+Y  undo, redo
  ///   Ctrl+A / C / X / V / D          select all, copy, cut, paste, duplicate
  ///   Delete / Backspace              delete selection
  ///   R, H                            rotate, flip (transistors)
  ///   Arrow keys (Shift = 5 cells)    nudge selection
  ///   Esc                             clear selection
  ///   Ctrl + / Ctrl - / Ctrl 0        zoom in, out, fit circuit
  bool _handleKeyEvent(KeyEvent e) {
    if (!mounted) return false;
    // Not while a dialog or another screen is on top.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (_keypadKey(e)) return true;
    return _onKey(e) == KeyEventResult.handled;
  }

  // Keys currently held on the computer keyboard -> keypad key they press.
  final Map<LogicalKeyboardKey, String> _padDown = {};

  /// The computer keyboard presses the keypad part while the simulation
  /// runs: 0-9, A-D, * and # (also the number pad).
  bool _keypadKey(KeyEvent e) {
    if (!_merged || !widget.isActive) return false;
    final k = e.logicalKey;
    if (e is KeyUpEvent) {
      final key = _padDown.remove(k);
      if (key == null) return false;
      sim.handleKeypadKey(key, false);
      return true;
    }
    if (!sim.running || _typingInField()) return false;
    final hk = HardwareKeyboard.instance;
    if (hk.isControlPressed || hk.isMetaPressed || hk.isAltPressed) {
      return false;
    }
    if (e is KeyRepeatEvent) return _padDown.containsKey(k);
    final key = _keypadCharFor(k, hk.isShiftPressed);
    if (key == null) return false;
    if (!sim.handleKeypadKey(key, true)) return false;
    _padDown[k] = key;
    return true;
  }

  static String? _keypadCharFor(LogicalKeyboardKey k, bool shift) {
    const digits = [
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
    ];
    const pad = [
      LogicalKeyboardKey.numpad0,
      LogicalKeyboardKey.numpad1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
      LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8,
      LogicalKeyboardKey.numpad9,
    ];
    if (shift && k == LogicalKeyboardKey.digit8) return '*';
    if (shift && k == LogicalKeyboardKey.digit3) return '#';
    final d = digits.indexOf(k);
    if (d >= 0) return '$d';
    final n = pad.indexOf(k);
    if (n >= 0) return '$n';
    if (k == LogicalKeyboardKey.numpadMultiply ||
        k == LogicalKeyboardKey.asterisk) {
      return '*';
    }
    if (k == LogicalKeyboardKey.numberSign ||
        k == LogicalKeyboardKey.numpadDivide) {
      return '#';
    }
    if (k == LogicalKeyboardKey.keyA) return 'A';
    if (k == LogicalKeyboardKey.keyB) return 'B';
    if (k == LogicalKeyboardKey.keyC) return 'C';
    if (k == LogicalKeyboardKey.keyD) return 'D';
    return null;
  }

  KeyEventResult _onKey(KeyEvent e) {
    if (e is KeyUpEvent || !widget.isActive || _typingInField()) {
      return KeyEventResult.ignored;
    }
    final hk = HardwareKeyboard.instance;
    final ctrl = hk.isControlPressed || hk.isMetaPressed;
    final shift = hk.isShiftPressed;
    final k = e.logicalKey;
    final canvas = _canvasKey.currentState;

    if (_workbenchOn(context)) {
      final layout = WorkbenchLayout.instance;
      if (ctrl && hk.isAltPressed && k == LogicalKeyboardKey.keyB) {
        layout.toggleChat();
        return KeyEventResult.handled;
      }
      if (ctrl && k == LogicalKeyboardKey.keyB) {
        layout.toggleSidebar();
        return KeyEventResult.handled;
      }
      if (ctrl && k == LogicalKeyboardKey.keyJ) {
        layout.toggleBottom();
        return KeyEventResult.handled;
      }
      if (ctrl && k == LogicalKeyboardKey.keyE && _merged) {
        layout.toggleCode();
        return KeyEventResult.handled;
      }
      if (e is KeyDownEvent &&
          ctrl &&
          !shift &&
          (k == LogicalKeyboardKey.enter ||
              k == LogicalKeyboardKey.numpadEnter)) {
        sim.running ? sim.stop() : _run();
        return KeyEventResult.handled;
      }
    }

    if (ctrl) {
      if (k == LogicalKeyboardKey.keyZ) {
        shift ? _redo() : _undo();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyY) {
        _redo();
        return KeyEventResult.handled;
      }
      if (_workbenchOn(context) && widget.docs != null) {
        if (k == LogicalKeyboardKey.keyS) {
          shift ? _saveAs() : _save();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyO) {
          widget.docs!.onOpenDialog?.call();
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.keyW) {
          final id = widget.docId;
          if (id != null) widget.docs!.onClose?.call(id);
          return KeyEventResult.handled;
        }
      }
      if (k == LogicalKeyboardKey.keyN && _workbenchOn(context)) {
        if (widget.docs != null) {
          widget.docs!.onNew?.call(_mode);
        } else {
          _confirmClear();
        }
        return KeyEventResult.handled;
      }
      if (canvas == null) return KeyEventResult.ignored;
      if (k == LogicalKeyboardKey.keyA) {
        canvas.selectAll();
      } else if (k == LogicalKeyboardKey.keyC) {
        canvas.copySelection();
      } else if (k == LogicalKeyboardKey.keyX) {
        canvas.cutSelection();
      } else if (k == LogicalKeyboardKey.keyV) {
        canvas.paste();
      } else if (k == LogicalKeyboardKey.keyD) {
        canvas.duplicateSelection();
      } else if (k == LogicalKeyboardKey.equal ||
          k == LogicalKeyboardKey.add ||
          k == LogicalKeyboardKey.numpadAdd) {
        canvas.zoomBy(1.25);
      } else if (k == LogicalKeyboardKey.minus ||
          k == LogicalKeyboardKey.numpadSubtract) {
        canvas.zoomBy(1 / 1.25);
      } else if (k == LogicalKeyboardKey.digit0 ||
          k == LogicalKeyboardKey.numpad0) {
        canvas.fitToContent(maxScale: 1.5);
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }

    if (canvas == null) return KeyEventResult.ignored;
    final step = shift ? 5 : 1;
    if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
      if (!canvas.hasSelection) return KeyEventResult.ignored;
      canvas.deleteSelection();
    } else if (k == LogicalKeyboardKey.keyR) {
      canvas.rotateSelection();
    } else if (k == LogicalKeyboardKey.keyH) {
      canvas.mirrorSelection();
    } else if (k == LogicalKeyboardKey.escape) {
      if (!canvas.hasSelection) return KeyEventResult.ignored;
      canvas.clearSelection();
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      canvas.nudge(-step, 0);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      canvas.nudge(step, 0);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      canvas.nudge(0, -step);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      canvas.nudge(0, step);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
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
    final wide = _isWide(context);
    // Docked panels push the canvas (and everything floating over it) aside.
    final dockL = wide && _partsOpen ? _dockWidth : 0.0;
    final dockR = wide && _settingsOpen ? _dockWidth : 0.0;
    return CallbackShortcuts(
      // Keys are handled by _handleKeyEvent (it leaves text fields alone).
      bindings: const <ShortcutActivator, VoidCallback>{},
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: wide || (!_partsOpen && !_settingsOpen),
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (!wide && (_partsOpen || _settingsOpen)) {
              _closeDrawers();
            }
          },
          child: CanvasCaptureScope(
            boundaryKey: _captureKey,
            closeDrawers: () {
              if (!wide && (_partsOpen || _settingsOpen)) _closeDrawers();
            },
            child: _workbenchOn(context) ? _buildWorkbench(context) : Scaffold(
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
                Positioned(
                  left: dockL,
                  right: dockR,
                  top: 0,
                  bottom: 0,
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
                      if (!wide && (_partsOpen || _settingsOpen)) {
                        _closeDrawers();
                      }
                    },
                    onTopologyChanged: () => sim.rebuild(board),
                    onInspect: _inspectOnScope,
                    displayOptions: _lessonOptions,
                    dockedPanel: wide,
                  ),
                  ),
                ),
                if (s is SimController)
                  Positioned(
                    left: dockL,
                    right: dockR,
                    top: 0,
                    bottom: 0,
                    child: FloatingSpeedSlider(sim: s, options: _lessonOptions),
                  ),
                // Analog: floating monitor. It positions itself (draggable)
                // inside the full-size area; empty space stays click-through.
                if (s is SimController)
                  Positioned(
                    left: dockL,
                    right: dockR,
                    top: 0,
                    bottom: 0,
                    child: SimOutputPanel(key: _outputKey, sim: s),
                  )
                // Digital: floating logic analyzer (drag it by its title bar),
                // the counterpart of the analog monitor.
                else if (s is DigitalSimController)
                  Positioned(
                    left: dockL,
                    right: dockR,
                    top: 0,
                    bottom: 0,
                    child: LogicAnalyzerPanel(sim: s),
                  ),
                // Merged tab: the logic analyzer joins the scope once the
                // board has logic parts.
                if (_merged && _logicSource != null && s.showsLogic)
                  Positioned(
                    left: dockL,
                    right: dockR,
                    top: 0,
                    bottom: 0,
                    child: LogicAnalyzerPanel(sim: _logicSource!),
                  ),

                // Back to the lesson: a small round button (icon only, so it
                // never covers the canvas).
                if (widget.lessonTitle != null)
                  Positioned(
                    left: 10 + dockL,
                    top: 10,
                    child: Tooltip(
                      message: 'Back to lesson · ${widget.lessonTitle}',
                      child: Material(
                        color: const Color(0xFF35D6B0),
                        shape: const CircleBorder(),
                        elevation: 3,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.of(context).maybePop(),
                          child: const SizedBox(
                            width: 40,
                            height: 40,
                            child: Icon(
                              Icons.arrow_back_rounded,
                              size: 22,
                              color: Color(0xFF04201A),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // Author mode / learner submit: save the board back into the
                // lesson step. Icon only; the label is the tooltip.
                if (widget.onSaveToLesson != null)
                  Positioned(
                    right: 10 + dockR,
                    top: 10,
                    child: Tooltip(
                      message: widget.saveToLessonLabel,
                      child: Material(
                        color: const Color(0xFF46F0A0),
                        shape: const CircleBorder(),
                        elevation: 3,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () {
                            widget.onSaveToLesson!(
                              circuitToJson(board, simulator: _simulatorId),
                            );
                            Navigator.of(context).maybePop();
                          },
                          child: const SizedBox(
                            width: 40,
                            height: 40,
                            child: Icon(
                              Icons.check_rounded,
                              size: 24,
                              color: Color(0xFF06281A),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // AI assistant: round floating button, top-right corner
                // (below the author's "Save to lesson" button when shown).
                if (!widget.lockParts)
                Positioned(
                  right: 12 + dockR,
                  top: widget.onSaveToLesson != null ? 58 : 10,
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
                    child: PartsDrawer(
                      categories: s is DigitalSimController
                          ? kDigitalCategories
                          : null,
                      extraCategories: _extraCategories,
                      onSelect: (def) {
                        // Place immediately and leave the drawer open so
                        // the user can keep tapping parts in.
                        final visibleCenter =
                            _canvasKey.currentState?.visibleCanvasCenterGrid(
                              obscuredLeft: wide ? 0 : 300,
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
                      sim: s is SimController ? s : null,
                      digitalSection: s is DigitalSimController
                          ? DigitalSpeedSection(sim: s)
                          : null,
                      simulator: _simulatorId,
                      board: board,
                      displayOptions: _lessonOptions,
                      onCircuitLoaded: (center) {
                        sim.rebuild(board);
                        if (!wide) _closeDrawers();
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
                  key: ValueKey(_navNonce),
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
                  tabs: [
                    GButton(
                      icon: widget.lockParts ? Icons.lock_outline : Icons.add,
                      text: 'Parts',
                    ),
                    const GButton(icon: Icons.memory, text: 'Simulate'),
                    GButton(
                      icon: widget.lockSettings
                          ? Icons.lock_outline
                          : Icons.settings,
                      text: 'Settings',
                    ),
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
