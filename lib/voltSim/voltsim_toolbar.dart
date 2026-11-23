import 'package:material_ui/material_ui.dart';

import 'circuit_model.dart';
import 'sim_view.dart';
import 'voltSim_Engine/sim_controller.dart';

/// Native mobile app bar for VoltSim, wired to the SimController.
///
/// Use it in Scaffold's `appBar:` slot:
///   appBar: VoltSimToolbar(sim: sim, board: board),
class VoltSimToolbar extends StatelessWidget implements PreferredSizeWidget {
  const VoltSimToolbar({
    super.key,
    required this.sim,
    required this.selectedComponentId,
    required this.onDuplicate,
    required this.onUndo,
    required this.onRedo,
    required this.board,
    this.onSwitchSimulator,
  });

  final SimView sim;
  final CircuitBoard board;
  final String? selectedComponentId;
  final VoidCallback onDuplicate;
  final VoidCallback onUndo;
  final VoidCallback onRedo;

  /// Switches between the analog and digital simulators. Null hides the
  /// switch button.
  final VoidCallback? onSwitchSimulator;

  static const _panel = Color(0xFF1A1F29);
  static const _text = Color(0xFFE7ECF2);
  static const _textDim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  String get _simTime {
    final s = sim;
    final t = s is SimController ? s.scopeTime : (s.snapshot?.simTime ?? 0.0);
    return '${t.toStringAsFixed(6)}s';
  }

  String get _stepInfo {
    final s = sim;
    if (s is! SimController) return s.statusLine;
    final speed = s.running && s.achievedSpeed > 0
        ? s.achievedSpeed
        : s.timeScale;
    return 'dt = ${(s.effectiveDt * 1e6).toStringAsFixed(0)}µs · '
        '${speed >= 10 ? speed.toStringAsFixed(0) : speed.toStringAsFixed(2)}× speed';
  }

  void _run(BuildContext context) {
    if (sim.errors.isNotEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(sim.errors.first)));
      return;
    }
    sim.start();
  }

  Future<void> _confirmClear(BuildContext context) async {
    if (board.components.isEmpty && board.wires.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _panel,
        title: const Text('Clear circuit?', style: TextStyle(color: _text)),
        content: const Text(
          'This removes all components and wires from the current circuit. '
          'You can undo this action afterward.',
          style: TextStyle(color: _textDim),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Clear all',
              style: TextStyle(color: Color(0xFFFF6B6B)),
            ),
          ),
        ],
      ),
    );

    if (!context.mounted || confirmed != true) return;

    sim.stop();
    board.clearAll();
    sim.reset(board);

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Circuit cleared')));
  }

  /// Compact icon button (40x40) so the editing and simulation actions
  /// remain usable on phone-sized screens.
  Widget _action({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback? onPressed,
  }) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon),
      iconSize: 22,
      color: color,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds on every snapshot so the clock, play/pause icon and
    // info sheet values stay live.
    return ListenableBuilder(
      listenable: Listenable.merge([sim, board]),
      builder: (context, _) {
        final isRunning = sim.running;
        final buttons = <Widget>[

            _action(
              tooltip: 'Undo',
              icon: Icons.undo,
              color: board.canUndo ? _text : _textDim.withOpacity(0.45),
              onPressed: board.canUndo ? onUndo : null,
            ),
            _action(
              tooltip: 'Redo',
              icon: Icons.redo,
              color: board.canRedo ? _text : _textDim.withOpacity(0.45),
              onPressed: board.canRedo ? onRedo : null,
            ),
            _action(
              tooltip: isRunning ? 'Pause' : 'Run',
              icon: isRunning ? Icons.pause : Icons.play_arrow,
              color: isRunning ? _phosphor : _text,
              onPressed: isRunning ? sim.stop : () => _run(context),
            ),
            _action(
              tooltip: 'Reset',
              icon: Icons.restart_alt,
              color: _text,
              onPressed: () => sim.reset(board),
            ),
            _action(
              tooltip: 'Duplicate component',
              icon: Icons.content_copy,
              color: _phosphor,
              onPressed: selectedComponentId == null ? null : onDuplicate,
            ),
            _action(
              tooltip: 'Clear circuit',
              icon: Icons.delete_sweep_outlined,
              color: const Color(0xFFFF6B6B),
              onPressed: () => _confirmClear(context),
            ),
            _action(
              tooltip: 'Sim info',
              icon: Icons.more_vert,
              color: _textDim,
              onPressed: () => _showInfoSheet(context),
            ),
            if (onSwitchSimulator != null)
              _action(
                tooltip: sim.isDigital
                    ? 'Switch to analog simulator'
                    : 'Switch to digital simulator',
                icon: sim.isDigital ? Icons.show_chart : Icons.developer_board,
                color: sim.isDigital ? _phosphor : const Color(0xFF4DD0E1),
                onPressed: onSwitchSimulator,
              ),
        ];
        // The buttons share the whole bar evenly (no title or clock).
        return AppBar(
          backgroundColor: _panel,
          elevation: 0,
          scrolledUnderElevation: 0,
          automaticallyImplyLeading: false,
          titleSpacing: 4,
          title: Row(
            children: [
              for (final button in buttons)
                Expanded(child: Center(child: button)),
            ],
          ),
        );
      },
    );
  }

  void _showInfoSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (context) {
        // Separate ListenableBuilder so the sheet updates while open
        return ListenableBuilder(
          listenable: sim,
          builder: (context, _) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Simulation',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: _text,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _stepInfo,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      color: _textDim,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    't = $_simTime',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      color: _phosphor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (sim.engineError != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      sim.engineError!,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFFFF6B6B),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
