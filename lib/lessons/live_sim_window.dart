import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'package:voltsim/voltSim/circuit_canvas.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/circuit_serializer.dart';
import 'package:voltsim/voltSim/voltSim_Engine/sim_controller.dart';
import 'package:voltsim/digitalSim/digital_sim_controller.dart';
import 'package:voltsim/voltSim/sim_view.dart';
import 'package:voltsim/voltSim/sim_display_options.dart';
import 'package:voltsim/voltSim/voltsim_prefs.dart' show LessonSimSettings;
import 'package:voltsim/voltSim/voltsim_screen.dart';
import 'lesson_circuit.dart';
import 'package:voltsim/voltSim/sim_output_panel.dart';
import 'lesson_scope_screen.dart';
import 'lesson_models.dart';
import 'lesson_ui.dart';
import 'unit_format.dart';

/// The "window" of a lesson step: the real VoltSim canvas, read-only (pan and
/// zoom only), running the step's prepared circuit.
///
///  * no title bar, oscilloscope or properties panel;
///  * the learner adjusts the values the author exposed ([WindowSpec.adjust]);
///    each change goes to the engine and the animation follows;
///  * tapping the window (or the expand icon) opens full VoltSim with the
///    same circuit and the current values.
class LiveSimWindow extends StatefulWidget {
  const LiveSimWindow({
    super.key,
    required this.spec,
    required this.lessonTitle,
    this.interactive = true,
  });

  final WindowSpec spec;
  final String lessonTitle;

  /// False renders the window without adjusters/expand (not used by the
  /// player; kept for previews).
  final bool interactive;

  @override
  State<LiveSimWindow> createState() => LiveSimWindowState();
}

class LiveSimWindowState extends State<LiveSimWindow> {
  late final SimView sim = widget.spec.isDigital
      ? DigitalSimController()
      : SimController();

  bool get _ready {
    final s = sim;
    return s is SimController
        ? s.circuitLoaded
        : s is DigitalSimController && s.hasCircuit;
  }
  final CircuitBoard board = CircuitBoard();
  final GlobalKey<CircuitCanvasState> _canvasKey =
      GlobalKey<CircuitCanvasState>();

  List<String> _missingTypes = const [];
  int _selected = 0;
  bool _autoStarted = false;

  /// This window's own display switches (null = the user's own). Set when
  /// the author saved settings with the window.
  SimDisplayOptions? _options;

  final GlobalKey<SimOutputPanelState> _scopeKey = GlobalKey<SimOutputPanelState>();
  bool _scopeSeeded = false;

  List<AdjustSpec> get _adjust => widget.spec.adjust;

  /// What the footer offers. A digital toggle switch is flipped with its own
  /// on-canvas button, so it gets no +/- stepper (or slider) here.
  List<AdjustSpec> get _shownAdjust => [
    for (final a in _adjust)
      if (!(widget.spec.isDigital &&
          _component(a.component)?.def.engineType == 'dgToggle'))
        a,
  ];

  @override
  void initState() {
    super.initState();
    if (LessonSimSettings.has(widget.spec.settings)) {
      final o = _options = SimDisplayOptions.scoped(widget.spec.settings);
      LessonSimSettings.apply(sim, o, widget.spec.settings);
    }
    _missingTypes = loadCircuitMap(
      board,
      widget.spec.circuit,
      digital: widget.spec.isDigital,
    );
    // Starting values, applied straight to the freshly loaded parts.
    for (final a in _adjust) {
      final c = _component(a.component);
      if (c != null && a.initial != null) {
        c.params[a.param] = a.initial;
      }
    }
    sim.addListener(_autoStart);
    sim.addListener(_seedInlineScope);
    sim.init().then((_) {
      if (mounted) sim.rebuild(board);
    });
  }

  @override
  void dispose() {
    sim.removeListener(_autoStart);
    sim.removeListener(_seedInlineScope);
    sim.dispose();
    _options?.dispose();
    board.dispose();
    super.dispose();
  }

  /// Once the circuit is loaded, put the step's readouts on the inline scope.
  void _seedInlineScope() {
    final s = sim;
    if (_scopeSeeded || !widget.spec.showScope || s is! SimController) return;
    if (!s.circuitLoaded) return;
    _scopeSeeded = true;
    seedScopeChannels(s, board, widget.spec.readouts);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scopeKey.currentState?.revealScope();
    });
  }

  Widget _inlineScope() {
    return Container(
      height: widget.spec.scopeHeight,
      color: LessonColors.canvas,
      child: Stack(
        children: [
          Positioned.fill(
            child: SimOutputPanel(key: _scopeKey, sim: sim as SimController),
          ),
        ],
      ),
    );
  }

  void _autoStart() {
    if (_autoStarted || !_ready || sim.running) return;
    _autoStarted = true;
    sim.start();
  }

  PlacedComponent? _component(String label) {
    for (final c in board.components.values) {
      if (c.label == label) return c;
    }
    return null;
  }

  double _valueOf(AdjustSpec a) {
    final raw = _component(a.component)?.params[a.param];
    return raw is num ? raw.toDouble() : (a.initial ?? a.min);
  }

  void _setValue(AdjustSpec a, double v) {
    final c = _component(a.component);
    if (c == null) return;
    // Snap to the step grid so repeated +/- never drifts.
    final steps = ((v - a.min) / a.step).round();
    final snapped = (a.min + steps * a.step).clamp(a.min, a.max).toDouble();
    board.setComponentParam(c.id, a.param, snapped);
    setState(() {});
  }

  /// Current values of every adjustable, keyed "component.param" — lets the
  /// player's question logic or "Replay" use what the learner set.
  Map<String, double> get currentValues => {
    for (final a in _adjust) '${a.component}.${a.param}': _valueOf(a),
  };

  /// A separate full-screen oscilloscope on this same running circuit.
  Future<void> _openScope() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LessonScopeScreen(
          sim: sim as SimController,
          board: board,
          lessonTitle: widget.lessonTitle,
          readouts: widget.spec.readouts,
          controls: _footer(),
        ),
      ),
    );
  }

  Future<void> _openFull() async {
    sim.stop();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoltSimScreen(
          initialCircuit: circuitToJson(
            board,
            simulator: widget.spec.isDigital
                ? kSimulatorDigital
                : kSimulatorAnalog,
          ),
          lessonTitle: widget.lessonTitle,
          autoRun: true,
          lessonSettings: widget.spec.settings,
          lockParts: widget.spec.lockParts,
          lockSettings: widget.spec.lockSettings,
          mode: widget.spec.isDigital
              ? SimulatorMode.digital
              : SimulatorMode.analog,
        ),
      ),
    );
    if (!mounted) return;
    sim.start();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      // No outline: the circuit fills the window right up to its edge.
      decoration: BoxDecoration(
        color: LessonColors.canvas,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _header(),
          SizedBox(
            height: widget.spec.height,
            child: Stack(
              children: [
                // A tap on the window opens full VoltSim; dragging pans and
                // pinching zooms (handled inside the canvas).
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: widget.interactive ? _openFull : null,
                  child: CircuitCanvas(
                    key: _canvasKey,
                    board: board,
                    sim: sim,
                    readOnly: true,
                    fitOnLoad: true,
                    fitPadding: 8,
                    fitMaxScale: 4,
                    displayOptions: _options,
                  ),
                ),
                if (_missingTypes.isNotEmpty)
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 8,
                    child: Text(
                      'Circuit problem: ${_missingTypes.join(', ')}',
                      style: const TextStyle(
                        color: AppColors.amber,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          _footer(),
          if (widget.spec.showScope && !widget.spec.isDigital) _inlineScope(),
        ],
      ),
    );
  }

  Widget _header() {
    return Container(
      height: 32,
      color: LessonColors.panel,
      padding: const EdgeInsets.fromLTRB(12, 0, 6, 0),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: LessonColors.live,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            'LIVE',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: LessonColors.live,
              letterSpacing: 0.8,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.accent, width: 1.5),
            ),
            child: const Text(
              'VoltSim',
              style: TextStyle(
                color: AppColors.accent,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (widget.interactive && !widget.spec.isDigital)
            IconButton(
              tooltip: 'Oscilloscope',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 30),
              icon: const Icon(
                Icons.show_chart_rounded,
                size: 19,
                color: AppColors.textSecondary,
              ),
              onPressed: _openScope,
            ),
          if (widget.interactive)
            IconButton(
              tooltip: 'Open in VoltSim',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 30),
              icon: const Icon(
                Icons.open_in_full_rounded,
                size: 17,
                color: AppColors.textSecondary,
              ),
              onPressed: _openFull,
            ),
        ],
      ),
    );
  }

  Widget _footer() {
    return AnimatedBuilder(
      animation: sim,
      builder: (context, _) {
        final children = <Widget>[];

        if (sim.errors.isNotEmpty) {
          children.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Text(
                sim.errors.first,
                style: const TextStyle(color: AppColors.amber, fontSize: 12.5),
              ),
            ),
          );
          return Container(
            color: LessonColors.panel,
            width: double.infinity,
            child: Column(children: children),
          );
        }

        if (widget.interactive && _shownAdjust.length > 1) {
          children.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < _shownAdjust.length; i++)
                    _chip(i, _shownAdjust[i]),
                ],
              ),
            ),
          );
        }

        children.add(
          Container(
            constraints: const BoxConstraints(minHeight: 42),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                if (widget.interactive && _shownAdjust.isNotEmpty) ...[
                  ..._stepper(_shownAdjust[_selected.clamp(0, _shownAdjust.length - 1)]),
                  const SizedBox(width: 12),
                ],
                const Spacer(),
                Flexible(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 12,
                    children: [
                      for (var i = 0; i < widget.spec.readouts.length; i++)
                        _readout(widget.spec.readouts[i], first: i == 0),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

        return Container(
          color: LessonColors.panel,
          width: double.infinity,
          child: Column(children: children),
        );
      },
    );
  }

  Widget _chip(int i, AdjustSpec a) {
    final selected = i == _selected;
    return GestureDetector(
      onTap: () => setState(() => _selected = i),
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: LessonColors.card,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: selected ? AppColors.accent : LessonColors.chipLine,
            width: 1.5,
          ),
        ),
        child: Text(
          '${a.label} ${formatEng(_valueOf(a), a.unit, trim: true)}',
          style: const TextStyle(
            fontFamily: kMono,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  List<Widget> _stepper(AdjustSpec a) {
    final v = _valueOf(a);
    return [
      Text(
        a.label,
        style: const TextStyle(
          fontFamily: kMono,
          color: Colors.white,
          fontWeight: FontWeight.w700,
          fontSize: 13,
        ),
      ),
      const SizedBox(width: 10),
      _stepButton('−', 'Decrease ${a.label}', v > a.min ? () => _setValue(a, v - a.step) : null),
      Container(
        constraints: const BoxConstraints(minWidth: 58),
        alignment: Alignment.center,
        child: Text(
          formatEng(v, a.unit, trim: true),
          style: const TextStyle(
            fontFamily: kMono,
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
        ),
      ),
      _stepButton('+', 'Increase ${a.label}', v < a.max ? () => _setValue(a, v + a.step) : null),
    ];
  }

  Widget _stepButton(String glyph, String label, VoidCallback? onTap) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: enabled ? AppColors.accent : LessonColors.line,
              width: 1.5,
            ),
          ),
          child: Text(
            glyph,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              height: 1.0,
              color: enabled ? AppColors.accent : LessonColors.line,
            ),
          ),
        ),
      ),
    );
  }

  Widget _readout(ReadoutSpec r, {required bool first}) {
    final c = _component(r.component);
    double? v;
    if (c != null) {
      v = r.kind == ReadoutKind.current
          ? sim.currentThroughComponent(c)
          : sim.voltageAcrossComponent(c);
    }
    final unit = r.kind == ReadoutKind.current ? 'A' : 'V';
    final text = v == null ? '${r.label} …' : '${r.label} ${formatEng(v.abs(), unit)}';
    return Text(
      text,
      style: TextStyle(
        fontFamily: kMono,
        fontSize: 13,
        fontWeight: first ? FontWeight.w700 : FontWeight.w400,
        color: first ? AppColors.accent : AppColors.textSecondary,
      ),
    );
  }
}
