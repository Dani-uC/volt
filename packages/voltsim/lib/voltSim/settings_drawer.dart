import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'circuit_file_section.dart';
import 'circuit_model.dart';
import 'circuit_serializer.dart'
    show kSimulatorAnalog, kSimulatorDigital;
import 'sim_display_options.dart';
import 'sound_service.dart';
import '../digitalSim/digital_palette.dart' show kDigitalPalette;
import 'voltSim_Engine/scope_trace.dart';
import 'voltSim_Engine/sim_controller.dart';

/// Right-side drawer: simulation/display settings. Opened manually
/// (there's no automatic trailing icon for endDrawer) — wire the
/// third GNav icon to call Scaffold.of(context).openEndDrawer().
class SettingsDrawer extends StatelessWidget {
  const SettingsDrawer({
    super.key,
    this.sim,
    required this.board,
    required this.onCircuitLoaded,
    this.digitalSection,
    this.displayOptions,
    this.simulator = kSimulatorAnalog,
    this.showFileSection = true,
  }) : assert(
         sim != null || digitalSection != null,
         'Pass the analog sim, or a digitalSection for digital mode.',
       );

  /// The circuit being edited (saved to / loaded from JSON from here).
  final CircuitBoard board;

  /// Called after a circuit was loaded so the screen can rebuild the
  /// simulation and bring the circuit into view.
  final void Function(Offset? center) onCircuitLoaded;

  /// Source of the live timing settings (speed, time step) and readouts.
  /// Null in digital mode, where [digitalSection] replaces the analog
  /// timing controls.
  final SimController? sim;

  /// Digital mode only: speed control shown instead of the analog timing
  /// settings. Circuit files are analog-only, so that section is hidden.
  final Widget? digitalSection;

  /// Which circuit-file kind the Circuit file section reads and writes.
  final String simulator;

  /// The desktop workbench shows circuit files in its Files tab instead.
  final bool showFileSection;

  /// Display switches shown in the drawer. A lesson window passes its own,
  /// so changes are kept with the lesson, not with the user's settings.
  final SimDisplayOptions? displayOptions;

  /// Desktop-only hook for opening third-party licenses & KiCad attribution.
  static void Function(BuildContext context)? onOpenThirdPartyLicenses;

  static const _panel = Color(0xFF11151C);
  static const _border = Color(0xFF232A35);
  static const _text = Color(0xFFE7ECF2);
  static const _textDim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  /// Quick-pick speeds shown as chips.
  static const List<double> _speedPresets = <double>[
    1e-6,
    1e-5,
    1e-4,
    1e-3,
    0.01,
    0.1,
    1.0,
    10.0,
    100.0,
  ];

  // The slider works on log10(speed) so each step feels equally large.
  static double _toSlider(double speed) => math.log(speed) / math.ln10;
  static double _fromSlider(double v) => math.pow(10.0, v).toDouble();

  static String formatSpeed(double s) {
    if (s >= 100) return '${s.toStringAsFixed(0)}×';
    if (s >= 10) return '${s.toStringAsFixed(1)}×';
    if (s >= 1) return '${s.toStringAsFixed(2)}×';
    if (s >= 0.1) return '${s.toStringAsFixed(2)}×';
    if (s >= 0.001) return '${s.toStringAsFixed(3)}×';
    return '${s.toStringAsExponential(1)}×';
  }

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: _panel,
      child: SafeArea(
        child: sim == null
            ? _buildDigitalBody(context)
            : ListenableBuilder(
                listenable: sim!,
                builder: (context, _) => _buildBody(context),
              ),
      ),
    );
  }

  Widget _buildDigitalBody(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      children: [
        const Text(
          'Settings',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 18,
            color: _text,
          ),
        ),
        const SizedBox(height: 20),
        const _SoundSwitch(),
        const SizedBox(height: 12),
        if (showFileSection) ...[
          _SectionLabel('Circuit file'),
          CircuitFileSection(
            board: board,
            onLoaded: onCircuitLoaded,
            simulator: kSimulatorDigital,
            catalogue: kDigitalPalette,
          ),
          const SizedBox(height: 20),
        ],
        _SectionLabel('Simulation'),
        if (digitalSection != null) digitalSection!,
        if (onOpenThirdPartyLicenses != null) ...[
          const SizedBox(height: 20),
          const Divider(color: _border),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.gavel_rounded, color: _phosphor),
            title: const Text(
              'Third-Party Licenses & EULA',
              style: TextStyle(color: _text, fontSize: 14),
            ),
            subtitle: const Text(
              'KiCad libraries (CC BY-SA 4.0) & legal notices',
              style: TextStyle(color: _textDim, fontSize: 11),
            ),
            onTap: () => onOpenThirdPartyLicenses!(context),
          ),
        ],
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    final sim = this.sim!;
    final speed = sim.timeScale;
    final achieved = sim.achievedSpeed;
    final dt = sim.effectiveDt;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      children: [
        const Text(
          'Settings',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 18,
            color: _text,
          ),
        ),
        const SizedBox(height: 20),
        const _SoundSwitch(),
        const SizedBox(height: 12),
        if (showFileSection) ...[
          _SectionLabel('Circuit file'),
          CircuitFileSection(
            board: board,
            onLoaded: onCircuitLoaded,
            simulator: simulator,
          ),
          const SizedBox(height: 20),
        ],
        _SectionLabel('Canvas display'),
        _DisplayOptionSwitches(displayOptions: displayOptions),
        const SizedBox(height: 20),
        _SectionLabel('Simulation speed'),
        Row(
          children: [
            Text(
              formatSpeed(speed),
              style: const TextStyle(
                color: _phosphor,
                fontSize: 20,
                fontWeight: FontWeight.w700,
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'simulated seconds per real second',
                style: const TextStyle(color: _textDim, fontSize: 11),
              ),
            ),
          ],
        ),
        Slider(
          activeColor: _phosphor,
          inactiveColor: _border,
          min: _toSlider(SimController.minTimeScale),
          max: _toSlider(SimController.maxTimeScale),
          value: _toSlider(speed)
              .clamp(
                _toSlider(SimController.minTimeScale),
                _toSlider(SimController.maxTimeScale),
              )
              .toDouble(),
          onChanged: (v) => sim.setTimeScale(_fromSlider(v)),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in _speedPresets)
              ChoiceChip(
                label: Text(
                  formatSpeed(preset),
                  style: const TextStyle(fontSize: 12),
                ),
                selected: (math.log(speed / preset)).abs() < 0.01,
                onSelected: (_) => sim.setTimeScale(preset),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _ReadoutLine(
          label: 'Achieved',
          value: sim.running && achieved > 0
              ? '${formatSpeed(achieved)}'
                    '${achieved < speed * 0.9 ? '  (CPU-limited)' : ''}'
              : '—',
        ),
        _ReadoutLine(
          label: 'Solver rate',
          value: sim.running && sim.stepsPerSecond > 0
              ? '${(sim.stepsPerSecond / 1000).toStringAsFixed(1)}k steps/s'
              : '—',
        ),
        const SizedBox(height: 4),
        const Text(
          'Speed is tied to the wall clock, so 1× runs the circuit in real '
          'time. If the solver cannot keep up, the achieved speed drops '
          'instead of the app freezing — lower the speed or use a larger '
          'time step.',
          style: TextStyle(color: _textDim, fontSize: 12),
        ),
        const SizedBox(height: 20),
        _SectionLabel('Time step'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          activeThumbColor: _phosphor,
          title: const Text('Automatic', style: TextStyle(color: _text)),
          subtitle: const Text(
            'Chooses a step that suits the speed',
            style: TextStyle(color: _textDim, fontSize: 11),
          ),
          value: sim.autoTimeStep,
          onChanged: sim.setAutoTimeStep,
        ),
        Text(
          'Step: ${formatSeconds(dt, digits: 2)}',
          style: const TextStyle(
            color: _textDim,
            fontSize: 13,
            fontFamily: 'monospace',
          ),
        ),
        if (!sim.autoTimeStep) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final step in SimController.timeStepLadder)
                ChoiceChip(
                  label: Text(
                    formatSeconds(step, digits: 1),
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: (math.log(sim.manualTimeStep / step)).abs() < 0.01,
                  onSelected: (_) => sim.setManualTimeStep(step),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        const Text(
          'Smaller steps are more accurate for fast edges but cost more CPU '
          'per simulated second. Changing the step keeps capacitor and '
          'inductor state.',
          style: TextStyle(color: _textDim, fontSize: 12),
        ),
        if (onOpenThirdPartyLicenses != null) ...[
          const SizedBox(height: 20),
          const Divider(color: _border),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.gavel_rounded, color: _phosphor),
            title: const Text(
              'Third-Party Licenses & EULA',
              style: TextStyle(color: _text, fontSize: 14),
            ),
            subtitle: const Text(
              'KiCad libraries (CC BY-SA 4.0) & legal notices',
              style: TextStyle(color: _textDim, fontSize: 11),
            ),
            onTap: () => onOpenThirdPartyLicenses!(context),
          ),
        ],
      ],
    );
  }
}

class _ReadoutLine extends StatelessWidget {
  const _ReadoutLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: SettingsDrawer._textDim,
                fontSize: 12,
              ),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              color: SettingsDrawer._text,
              fontSize: 12,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: SettingsDrawer._textDim,
        ),
      ),
    );
  }
}

/// "Sound effects" on/off row.
class _SoundSwitch extends StatelessWidget {
  const _SoundSwitch();

  @override
  Widget build(BuildContext context) {
    final sound = SoundService.instance;
    sound.ensureLoaded();
    return ValueListenableBuilder<bool>(
      valueListenable: sound.enabled,
      builder: (context, on, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: const Text(
          'Sound effects',
          style: TextStyle(color: SettingsDrawer._text, fontSize: 14),
        ),
        secondary: Icon(
          on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
          color: SettingsDrawer._phosphor,
        ),
        value: on,
        onChanged: sound.setEnabled,
      ),
    );
  }
}

/// On/off rows for the optional canvas overlays and the floating slider.
class _DisplayOptionSwitches extends StatelessWidget {
  const _DisplayOptionSwitches({super.key, this.displayOptions});

  final SimDisplayOptions? displayOptions;

  Widget _row(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      activeThumbColor: SettingsDrawer._phosphor,
      title: Text(
        title,
        style: const TextStyle(color: SettingsDrawer._text, fontSize: 14),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(color: SettingsDrawer._textDim, fontSize: 11),
      ),
      value: value,
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = displayOptions ?? SimDisplayOptions.instance;
    return ListenableBuilder(
      listenable: o,
      builder: (context, _) => Column(
        children: [
          _row(
            'Current values on wires',
            'Number in the middle of each wire',
            o.wireCurrentValues,
            o.setWireCurrentValues,
          ),
          _row(
            'Current flow animation',
            'Moving dots along the wires',
            o.wireCurrentDots,
            o.setWireCurrentDots,
          ),
          _row(
            'Node voltages on canvas',
            'Voltage label at every node',
            o.nodeVoltages,
            o.setNodeVoltages,
          ),
          _row(
            'Floating speed slider',
            'Draggable speed control over the canvas',
            o.floatingSpeed,
            o.setFloatingSpeed,
          ),
          _row(
            'Component limits',
            'Parts burn out when over their ratings. Turn off to never destroy parts',
            o.partLimits,
            o.setPartLimits,
          ),
        ],
      ),
    );
  }
}
