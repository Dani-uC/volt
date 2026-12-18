import 'package:material_ui/material_ui.dart';

import 'voltsim_screen.dart';

/// Hosts the analog and digital simulators side by side and switches
/// between them with the button in the toolbar's top-right corner.
///
/// Both screens keep their own board and state while the other is showing
/// (an IndexedStack), so switching never loses a circuit. The digital
/// screen is only built the first time it is needed, and a running
/// simulation is paused when you switch away from it.
class SimulatorShell extends StatefulWidget {
  const SimulatorShell({
    super.key,
    this.initialMode = SimulatorMode.analog,
    this.initialCircuitJson,
    this.initialCloudId,
    this.initialCircuitName,
  });

  final SimulatorMode initialMode;

  /// Circuit to open straight away (in [initialMode]'s simulator).
  final String? initialCircuitJson;
  final String? initialCloudId;
  final String? initialCircuitName;

  @override
  State<SimulatorShell> createState() => _SimulatorShellState();
}

class _SimulatorShellState extends State<SimulatorShell> {
  late SimulatorMode _mode = widget.initialMode;
  final Set<SimulatorMode> _built = <SimulatorMode>{};

  @override
  void initState() {
    super.initState();
    _built.add(_mode);
  }

  void _switch() {
    final next = _mode == SimulatorMode.analog
        ? SimulatorMode.digital
        : SimulatorMode.analog;
    setState(() {
      _mode = next;
      _built.add(next);
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1400),
          content: Text(
            next == SimulatorMode.digital
                ? 'Digital simulator'
                : 'Analog simulator',
          ),
        ),
      );
  }

  Widget _screen(SimulatorMode mode) {
    if (!_built.contains(mode)) return const SizedBox.shrink();
    return VoltSimScreen(
      key: ValueKey(mode),
      mode: mode,
      isActive: _mode == mode,
      onSwitchSimulator: _switch,
      initialCircuitJson: mode == widget.initialMode
          ? widget.initialCircuitJson
          : null,
      initialCloudId: mode == widget.initialMode ? widget.initialCloudId : null,
      initialCircuitName: mode == widget.initialMode
          ? widget.initialCircuitName
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: _mode == SimulatorMode.analog ? 0 : 1,
      children: [_screen(SimulatorMode.analog), _screen(SimulatorMode.digital)],
    );
  }
}
