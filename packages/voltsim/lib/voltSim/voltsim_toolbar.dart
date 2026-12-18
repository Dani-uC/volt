import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'circuit_model.dart';
import 'sim_view.dart';
import 'sound_service.dart';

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

  void _run(BuildContext context) {
    if (sim.errors.isNotEmpty) {
      SoundService.instance.play(Sfx.error);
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
    Widget? customIcon,
  }) {
    return IconButton(
      tooltip: tooltip,
      icon: customIcon ?? Icon(icon),
      iconSize: 28,
      color: color,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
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
              icon: Icons.undo_rounded,
              color: board.canUndo ? _text : _textDim.withOpacity(0.45),
              onPressed: board.canUndo ? onUndo : null,
            ),
            _action(
              tooltip: 'Redo',
              icon: Icons.redo_rounded,
              color: board.canRedo ? _text : _textDim.withOpacity(0.45),
              onPressed: board.canRedo ? onRedo : null,
            ),
            _action(
              tooltip: isRunning ? 'Pause' : 'Run',
              icon: isRunning ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: isRunning ? _phosphor : _text,
              onPressed: isRunning ? sim.stop : () => _run(context),
            ),
            _action(
              tooltip: 'Reset',
              icon: Icons.replay_rounded,
              color: _text,
              onPressed: () => sim.reset(board),
            ),
            _action(
              tooltip: 'Duplicate component',
              icon: Icons.content_copy_rounded,
              color: _phosphor,
              onPressed: selectedComponentId == null ? null : onDuplicate,
            ),
            _action(
              tooltip: 'Clear circuit',
              icon: Icons.delete_sweep_outlined,
              color: const Color(0xFFFF6B6B),
              onPressed: () => _confirmClear(context),
            ),
            if (onSwitchSimulator != null)
              _action(
                tooltip: sim.isDigital
                    ? 'Switch to analog simulator'
                    : 'Switch to digital simulator',
                icon: Icons.developer_board_rounded,
                customIcon: sim.isDigital
                    ? const _SineIcon(color: _phosphor)
                    : null,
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
}

/// A smooth sine-wave glyph, used on the button that switches back to the
/// analog simulator.
class _SineIcon extends StatelessWidget {
  const _SineIcon({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 28,
      child: CustomPaint(painter: _SinePainter(color)),
    );
  }
}

class _SinePainter extends CustomPainter {
  _SinePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    final w = size.width - 4;
    final mid = size.height / 2;
    final amp = size.height * 0.32;
    for (var i = 0; i <= 48; i++) {
      final t = i / 48;
      final x = 2 + w * t;
      final y = mid - amp * math.sin(t * 2 * math.pi);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SinePainter old) => old.color != color;
}
