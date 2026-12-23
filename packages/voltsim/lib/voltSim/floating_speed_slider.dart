import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'sim_display_options.dart';
import 'voltSim_Engine/sim_controller.dart';

/// Draggable simulation-speed slider that floats over the canvas.
/// Drag it by the grip; the chevron folds it down to a small pill showing
/// just the current speed. It can be switched off in the settings drawer.
class FloatingSpeedSlider extends StatefulWidget {
  const FloatingSpeedSlider({super.key, required this.sim, this.options});

  final SimController sim;

  /// Display switches to follow; the user's own by default.
  final SimDisplayOptions? options;

  @override
  State<FloatingSpeedSlider> createState() => _FloatingSpeedSliderState();
}

class _FloatingSpeedSliderState extends State<FloatingSpeedSlider> {
  static const _panel = Color(0xF21A1F29);
  static const _text = Color(0xFFE7ECF2);
  static const _dim = Color(0xFF7C8798);
  static const _phosphor = Color(0xFF46F0A0);
  static const double _w = 230;
  static const double _margin = 8;

  bool _folded = false;
  Offset? _offset; // null until first layout (bottom-right default)

  SimDisplayOptions get _options => widget.options ?? SimDisplayOptions.instance;

  static double _toSlider(double s) => math.log(s) / math.ln10;
  static double _fromSlider(double v) => math.pow(10.0, v).toDouble();

  static String _fmt(double s) {
    if (s >= 100) return '${s.toStringAsFixed(0)}×';
    if (s >= 10) return '${s.toStringAsFixed(1)}×';
    if (s >= 0.01) return '${s.toStringAsFixed(2)}×';
    if (s >= 0.001) return '${s.toStringAsFixed(3)}×';
    return '${s.toStringAsExponential(1)}×';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.sim, _options]),
      builder: (context, _) {
        if (!_options.floatingSpeed) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, c) {
            final maxW = c.maxWidth.isFinite ? c.maxWidth : 800.0;
            final maxH = c.maxHeight.isFinite ? c.maxHeight : 600.0;
            final width = _folded ? 96.0 : math.min(_w, maxW - _margin * 2);
            final height = _folded ? 40.0 : 78.0;
            final base =
                _offset ?? Offset(maxW - width - _margin, maxH - height - 96);
            final left = base.dx.clamp(0.0, math.max(0.0, maxW - width));
            final top = base.dy.clamp(0.0, math.max(0.0, maxH - height));
            return Stack(
              children: [
                Positioned(
                  left: left.toDouble(),
                  top: top.toDouble(),
                  width: width,
                  child: _panelBody(Offset(left.toDouble(), top.toDouble())),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _panelBody(Offset current) {
    final sim = widget.sim;
    final speed = sim.timeScale;
    final lo = _toSlider(SimController.minTimeScale);
    final hi = _toSlider(SimController.maxTimeScale);

    final grip = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (d) => setState(() => _offset = current + d.delta),
      child: const Padding(
        padding: EdgeInsets.all(4),
        child: Icon(Icons.drag_indicator, size: 16, color: _dim),
      ),
    );

    return Material(
      color: _panel,
      elevation: 8,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                grip,
                Expanded(
                  child: Text(
                    _folded ? _fmt(speed) : 'Speed  ${_fmt(speed)}',
                    style: const TextStyle(
                      color: _phosphor,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => setState(() => _folded = !_folded),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      _folded ? Icons.expand_more : Icons.expand_less,
                      size: 18,
                      color: _text,
                    ),
                  ),
                ),
              ],
            ),
            if (!_folded)
              SizedBox(
                height: 32,
                child: Slider(
                  activeColor: _phosphor,
                  inactiveColor: const Color(0xFF2E3744),
                  min: lo,
                  max: hi,
                  value: _toSlider(speed).clamp(lo, hi).toDouble(),
                  onChanged: (v) => sim.setTimeScale(_fromSlider(v)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
