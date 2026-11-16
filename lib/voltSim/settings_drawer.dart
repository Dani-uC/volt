import 'package:material_ui/material_ui.dart';

/// Right-side drawer: simulation/display settings. Opened manually
/// (there's no automatic trailing icon for endDrawer) — wire the
/// third GNav icon to call Scaffold.of(context).openEndDrawer().
class SettingsDrawer extends StatelessWidget {
  const SettingsDrawer({
    super.key,
    required this.showGrid,
    required this.snapToGrid,
    required this.onShowGridChanged,
    required this.onSnapToGridChanged,
    required this.stepsPerFrame,
    required this.onStepsPerFrameChanged,
  });

  final bool showGrid;
  final bool snapToGrid;
  final ValueChanged<bool> onShowGridChanged;
  final ValueChanged<bool> onSnapToGridChanged;
  final int stepsPerFrame;
  final ValueChanged<double> onStepsPerFrameChanged;

  static const _panel = Color(0xFF11151C);
  static const _border = Color(0xFF232A35);
  static const _text = Color(0xFFE7ECF2);
  static const _textDim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: _panel,
      child: SafeArea(
        child: ListView(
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
            _SectionLabel('Canvas'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: _phosphor,
              title: const Text('Show grid', style: TextStyle(color: _text)),
              value: showGrid,
              onChanged: onShowGridChanged,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: _phosphor,
              title:
                  const Text('Snap to grid', style: TextStyle(color: _text)),
              value: snapToGrid,
              onChanged: onSnapToGridChanged,
            ),
            const SizedBox(height: 12),
            _SectionLabel('Simulation'),
            Text(
              'Steps per frame: $stepsPerFrame',
              style: const TextStyle(color: _textDim, fontSize: 13),
            ),
            Slider(
              activeColor: _phosphor,
              inactiveColor: _border,
              min: 1,
              max: 500,
              divisions: 499,
              value: stepsPerFrame.toDouble(),
              onChanged: onStepsPerFrameChanged,
            ),
            const Text(
              'Higher values keep fast RC/oscillator circuits accurate '
              'but cost more CPU per frame.',
              style: TextStyle(color: _textDim, fontSize: 12),
            ),
          ],
        ),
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
