import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/sim_output_panel.dart';
import 'package:voltsim/voltSim/voltSim_Engine/scope_trace.dart';
import 'package:voltsim/voltSim/voltSim_Engine/sim_controller.dart';
import 'lesson_models.dart';
import 'lesson_ui.dart';

/// A separate full-screen oscilloscope for a lesson's live circuit.
///
/// It shows the same running simulation as the lesson window, so the learner
/// can change the adjustable values (the [controls] at the bottom) and watch
/// the waveforms respond. Channels start from the step's readouts; more can
/// be added from the list of parts.
/// Placeable parts (no grounds), sorted by label.
List<PlacedComponent> scopeParts(CircuitBoard board) {
  final list = [
    for (final c in board.components.values)
      if (!c.def.isGround) c,
  ]..sort((a, b) => a.label.compareTo(b.label));
  return list;
}

/// Puts the first channels on [sim]'s scope when it has none: the step's
/// readouts, or else the first couple of parts that are not sources.
void seedScopeChannels(
  SimController sim,
  CircuitBoard board,
  List<ReadoutSpec> readouts,
) {
  if (sim.traces.isNotEmpty) return;
  PlacedComponent? byLabel(String label) {
    for (final c in board.components.values) {
      if (c.label == label) return c;
    }
    return null;
  }

  for (final r in readouts) {
    final c = byLabel(r.component);
    if (c == null) continue;
    if (sim.addComponentTrace(c.id) != AddTraceResult.added) continue;
    if (r.kind == ReadoutKind.current) {
      sim.setTraceQuantity(sim.traces.last.id, ScopeQuantity.current);
    }
  }
  if (sim.traces.isNotEmpty) return;
  var added = 0;
  for (final c in scopeParts(board)) {
    if (c.label.startsWith('V') || c.label.startsWith('I')) continue;
    if (sim.addComponentTrace(c.id) == AddTraceResult.added) added++;
    if (added == 2) break;
  }
}

class LessonScopeScreen extends StatefulWidget {
  const LessonScopeScreen({
    super.key,
    required this.sim,
    required this.board,
    required this.lessonTitle,
    this.readouts = const [],
    this.controls,
  });

  final SimController sim;
  final CircuitBoard board;
  final String lessonTitle;

  /// The step's readouts: they become the first scope channels.
  final List<ReadoutSpec> readouts;

  /// The window's value adjusters, shown under the scope.
  final Widget? controls;

  @override
  State<LessonScopeScreen> createState() => _LessonScopeScreenState();
}

class _LessonScopeScreenState extends State<LessonScopeScreen> {
  final GlobalKey<SimOutputPanelState> _panel = GlobalKey<SimOutputPanelState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      seedScopeChannels(widget.sim, widget.board, widget.readouts);
      _panel.currentState?.revealScope();
      if (widget.sim.circuitLoaded && !widget.sim.running) widget.sim.start();
    });
  }

  List<PlacedComponent> _parts() => scopeParts(widget.board);

  Future<void> _addChannel() async {
    final parts = _parts();
    final picked = await showModalBottomSheet<PlacedComponent>(
      context: context,
      backgroundColor: LessonColors.panel,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.6,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(
                  'Plot which part?',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (final c in parts)
                ListTile(
                  title: Text(c.label.isEmpty ? c.def.type : c.label),
                  subtitle: Text(c.def.type),
                  onTap: () => Navigator.pop(ctx, c),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final result = widget.sim.addComponentTrace(picked.id);
    if (result == AddTraceResult.full) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('The scope is full (5 channels). Remove one first.'),
          ),
        );
    }
    _panel.currentState?.revealScope();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LessonColors.canvas,
      appBar: AppBar(
        backgroundColor: LessonColors.panel,
        title: const Text('Oscilloscope'),
        actions: [
          TextButton.icon(
            onPressed: _addChannel,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Channel'),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: SimOutputPanel(key: _panel, sim: widget.sim),
                ),
              ],
            ),
          ),
          if (widget.controls != null)
            SafeArea(top: false, child: widget.controls!),
        ],
      ),
    );
  }
}
