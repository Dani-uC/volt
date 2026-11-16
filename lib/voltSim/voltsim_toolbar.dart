import 'dart:ui' show FontFeature;
import 'package:material_ui/material_ui.dart';

import 'circuit_model.dart';
import 'voltSim_Engine/sim_controller.dart';

/// Native mobile app bar for VoltSim, wired to the SimController.
///
/// Use it in Scaffold's `appBar:` slot:
///   appBar: VoltSimToolbar(sim: sim, board: board),
class VoltSimToolbar extends StatelessWidget implements PreferredSizeWidget {
  const VoltSimToolbar({
    super.key,
    required this.sim,
    required this.board,
  });

  final SimController sim;
  final CircuitBoard board;

  static const _panel = Color(0xFF1A1F29);
  static const _text = Color(0xFFE7ECF2);
  static const _textDim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  String get _simTime =>
      '${(sim.snapshot?.simTime ?? 0).toStringAsFixed(6)}s';

  String get _stepInfo =>
      'dt = ${(sim.dt * 1e6).toStringAsFixed(0)}µs · '
      '${sim.stepsPerFrame} steps/frame';

  void _run(BuildContext context) {
    if (sim.errors.isNotEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(sim.errors.first)));
      return;
    }
    sim.start();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds on every snapshot so the clock, play/pause icon and
    // info sheet values stay live.
    return ListenableBuilder(
      listenable: sim,
      builder: (context, _) {
        final isRunning = sim.running;
        return AppBar(
          backgroundColor: _panel,
          elevation: 0,
          scrolledUnderElevation: 0,
          titleSpacing: 16,
          title: Row(
            children: [
              const Text(
                'VoltSim',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                  color: _text,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: _LiveTimeChip(simTime: _simTime, isRunning: isRunning),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: isRunning ? 'Pause' : 'Run',
              icon: Icon(isRunning ? Icons.pause : Icons.play_arrow),
              color: isRunning ? _phosphor : _text,
              onPressed: isRunning ? sim.stop : () => _run(context),
            ),
            IconButton(
              tooltip: 'Reset',
              icon: const Icon(Icons.restart_alt),
              color: _text,
              onPressed: () => sim.reset(board),
            ),
            IconButton(
              tooltip: 'Sim info',
              icon: const Icon(Icons.more_vert),
              color: _textDim,
              onPressed: () => _showInfoSheet(context),
            ),
          ],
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

class _LiveTimeChip extends StatefulWidget {
  const _LiveTimeChip({required this.simTime, required this.isRunning});
  final String simTime;
  final bool isRunning;

  @override
  State<_LiveTimeChip> createState() => _LiveTimeChipState();
}

class _LiveTimeChipState extends State<_LiveTimeChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void initState() {
    super.initState();
    if (widget.isRunning) _controller.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _LiveTimeChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRunning == oldWidget.isRunning) return;
    if (widget.isRunning) {
      _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dotColor =
        widget.isRunning ? VoltSimToolbar._phosphor : VoltSimToolbar._textDim;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FadeTransition(
          opacity: Tween(begin: 1.0, end: 0.35).animate(_controller),
          child: Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
              boxShadow: widget.isRunning
                  ? [BoxShadow(color: dotColor, blurRadius: 6)]
                  : null,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            widget.simTime,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: dotColor,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}