import 'package:flutter/material.dart';

/// Native mobile app bar for VoltSim.
///
/// Use it in Scaffold's `appBar:` slot (not inside the body) so the
/// system status bar / notch safe area is handled automatically.
class VoltSimToolbar extends StatelessWidget implements PreferredSizeWidget {
  const VoltSimToolbar({
    super.key,
    required this.isRunning,
    required this.simTime,
    required this.stepInfo,
    required this.onRun,
    required this.onStop,
    required this.onReset,
  });

  final bool isRunning;
  final String simTime; // e.g. "0.003050s"
  final String stepInfo; // e.g. "dt = 1µs · 500 steps/frame"
  final VoidCallback onRun;
  final VoidCallback onStop;
  final VoidCallback onReset;

  static const _panel = Color(0xFF1A1F29);
  static const _text = Color(0xFFE7ECF2);
  static const _textDim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      backgroundColor: _panel,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 16,
      title: Row(
        children: [
          Text(
            'VoltSim',
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 17,
              color: _text,
            ),
          ),
          const SizedBox(width: 10),
          _LiveTimeChip(simTime: simTime),
        ],
      ),
      actions: [
        IconButton(
          tooltip: isRunning ? 'Pause' : 'Run',
          icon: Icon(isRunning ? Icons.pause : Icons.play_arrow),
          color: isRunning ? _phosphor : _text,
          onPressed: isRunning ? onStop : onRun,
        ),
        IconButton(
          tooltip: 'Reset',
          icon: const Icon(Icons.restart_alt),
          color: _text,
          onPressed: onReset,
        ),
        IconButton(
          tooltip: 'Sim info',
          icon: const Icon(Icons.more_vert),
          color: _textDim,
          onPressed: () => _showInfoSheet(context),
        ),
      ],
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
        return SafeArea(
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
                  stepInfo,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    color: _textDim,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  't = $simTime',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    color: _phosphor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LiveTimeChip extends StatefulWidget {
  const _LiveTimeChip({required this.simTime});
  final String simTime;

  @override
  State<_LiveTimeChip> createState() => _LiveTimeChipState();
}

class _LiveTimeChipState extends State<_LiveTimeChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FadeTransition(
          opacity: Tween(begin: 1.0, end: 0.35).animate(_controller),
          child: Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: VoltSimToolbar._phosphor,
              boxShadow: [
                BoxShadow(color: VoltSimToolbar._phosphor, blurRadius: 6),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          widget.simTime,
          style: const TextStyle(
            ///fontFamily: 'monospace',
            fontSize: 12,
            color: VoltSimToolbar._phosphor,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}